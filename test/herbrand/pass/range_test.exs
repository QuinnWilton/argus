defmodule Herbrand.Pass.RangeTest do
  @moduledoc """
  What `Herbrand.Pass.Range` writes for each shape of range: the
  numbers as facts, ends an atom holds, ends that are computed, and a
  value that is only tested; and that what asks for a range is the
  part of the rule joined to its ends, with the same rows on both
  engines.
  """

  use ExUnit.Case, async: true

  alias Herbrand.FlowLog.Emit
  alias Herbrand.Pass.Range
  alias Herbrand.Test.Engines

  @inputs """
  .decl n(x: number, y: number) mutable
  .input n
  .decl s(t: symbol) mutable
  .input s
  """

  defp lowered(text) do
    {lowered, nil} = Range.lower(Engines.parse(@inputs <> text))
    refute Range.used?(lowered)
    Emit.emit(lowered)
  end

  test "a range of two constants is its numbers, as facts" do
    text =
      lowered("""
      .decl o(v: number)
      .output o
      o(v) :- n(v, _), v = range(2, -1).
      """)

    assert text =~ """
           .decl herbrand__range0(value: number)
           herbrand__range0(2).
           herbrand__range0(1).
           herbrand__range0(0).
           """

    assert text =~ """
           o(v) :-
             n(v, _),
             herbrand__range0(v).
           """

    refute text =~ "herbrand__pow2"
  end

  test "ends an atom holds are asked for by the part of the rule joined to them" do
    text =
      lowered("""
      .decl o(x: number, v: number)
      .output o
      o(x, v) :- n(x, y), s(t), v = range(x, y), x < y, strlen(t) > v.
      """)

    # The demand reads the atom that binds the ends and the test of what
    # it binds, and neither the other atom, which shares no variable
    # with it, nor the test of the number.
    assert text =~ """
           herbrand__range0__demand(x, y) :-
             n(x, y),
             x < y.
           """

    assert text =~ """
           o(x, v) :-
             n(x, y),
             s(t),
             herbrand__range0(x, y, v),
             x < y,
             strlen(t) > v.
           """

    assert text =~ """
           herbrand__range0(l, u, x + p) :-
             herbrand__range0(l, u, x),
             herbrand__pow2__int32(p),
             l < u,
             x - l < p,
             x + p < u.
           """

    assert text =~ "herbrand__pow2__int32(1073741824)."
    refute text =~ "herbrand__pow2__int32(2147483648)."
  end

  test "computed ends are derived beside every variable they are computed from" do
    text =
      lowered("""
      .decl o(t: symbol, v: number)
      .output o
      o(t, v) :- s(t), n(x, y), v = range(min(x, 1), strlen(t) - y).
      """)

    assert text =~
             ".decl herbrand__range0__site(x: number, t: symbol, y: number, low: number, high: number)"

    assert text =~ """
           herbrand__range0__site(x, t, y, min(x, 1), strlen(t) - y) :-
             s(t),
             n(x, y).
           """

    assert text =~ """
           herbrand__range0__demand(low, high) :-
             herbrand__range0__site(_, _, _, low, high).
           """

    assert text =~ """
           o(t, v) :-
             s(t),
             n(x, y),
             herbrand__range0__site(x, t, y, low, high),
             herbrand__range0(low, high, v).
           """
  end

  test "a value that is no variable is held equal to the range's number" do
    text =
      lowered("""
      .decl o(x: number)
      .output o
      o(x) :- n(x, y), y + 1 = range(0, x).
      """)

    assert text =~ """
           o(x) :-
             n(x, y),
             herbrand__range0(0, x, number),
             number = y + 1.
           """
  end

  test "an int64 range has the powers of its own type" do
    text =
      lowered("""
      .decl wide(a: int64, b: int64) mutable
      .input wide
      .decl o(v: int64)
      .output o
      o(v) :- wide(a, b), v = range(a, b).
      """)

    assert text =~ ".decl herbrand__range0(low: int64, high: int64, value: int64)"
    assert text =~ "herbrand__pow2__int64(4611686018427387904)."
  end

  describe "what asks for a range" do
    @operands """
    .decl instr(id: number, op: symbol) mutable
    .input instr
    .decl u(id: number, pos: number, n: number) mutable
    .input u
    .decl skip(op: symbol) mutable
    .input skip
    """

    @trims @operands <>
             """
             .decl uses(id: number, k: number)
             .output uses
             uses(i, k + n) :- instr(i, "trim"), u(i, 0, n), u(i, 1, r), k = range(0, r).
             """

    @kept @operands <>
            """
            .decl uses(id: number, k: number)
            .output uses
            uses(i, k) :- u(i, 1, r), k = range(0, r), instr(i, op), !skip(op), s(t), r < 2000.
            """

    @recursive """
    .decl reach(x: number, k: number)
    .output reach
    .decl far(x: number, k: number)
    .output far
    reach(x, y) :- n(x, y).
    reach(x, k) :- reach(x, _), n(x, r), k = range(0, r).
    far(x, k) :- n(x, _), far(x, r), k = range(r, r + 2), k < 6.
    far(x, y) :- reach(x, y), y = 0.
    """

    # Both engines' rows for the program as written and, for the lowered
    # program, of every relation the pass makes: what asked for a range
    # and the numbers it was given.
    defp answers(text, inputs, dir) do
      program = Engines.parse(@inputs <> text)
      {:ok, lowered, nil} = Engines.lowered(program)
      probed = Engines.probed(lowered)
      path = Path.join(dir, "probed.dl")
      File.mkdir_p!(dir)
      File.write!(path, Emit.emit(probed))

      %{
        reference: Engines.reference(program, inputs),
        flowlog: Engines.flowlog(program, inputs, Path.join(dir, "written")),
        lowered: Engines.reference(probed, inputs),
        lowered_flowlog: Engines.flowlog_file(path, probed, inputs, Path.join(dir, "probed"))
      }
    end

    test "is every atom joined to the ends, and every test of what they bind" do
      text = lowered(@trims)

      assert text =~ """
             herbrand__range0__demand(0, r) :-
               instr(i, "trim"),
               u(i, 0, n),
               u(i, 1, r).
             """

      # An atom that shares no variable with the ends is not joined to
      # them, and a negation of what a joined atom binds is a test.
      text = lowered(@kept)

      assert text =~ """
             herbrand__range0__demand(0, r) :-
               u(i, 1, r),
               instr(i, op),
               !skip(op),
               r < 2000.
             """
    end

    test "leaves out an atom derived from the rule's own head unless it binds an end" do
      text = lowered(@recursive)

      # `reach` only narrows here, and the rule derives it.
      assert text =~ """
             herbrand__range0__demand(0, r) :-
               n(x, r).
             """

      # `far` binds the end, and `n` is derived apart from `far`.
      assert text =~ """
             herbrand__range1__site(r, r, r + 2) :-
               n(x, _),
               far(x, r).
             """
    end

    @tag :flowlog
    @tag :tmp_dir
    test "asks for no range of a row another atom of the rule excludes", %{tmp_dir: dir} do
      inputs = %{
        "instr" => [[1, "trim"], [2, "move"], [3, "trim"]],
        "u" => [[1, 0, 5], [1, 1, 3], [2, 0, 7], [2, 1, 1000], [3, 0, 1], [4, 1, 900]]
      }

      answers = answers(@trims, inputs, dir)
      assert answers.reference == {:ok, %{"uses" => [[1, 5], [1, 6], [1, 7]]}}
      assert answers.flowlog == answers.reference

      # Neither the `move` instruction's operand nor the operand of no
      # instruction asks for its thousand numbers.
      assert {:ok, %{"herbrand__range0__demand" => [[0, 3]]} = rows} = answers.lowered
      assert rows["herbrand__range0"] == [[0, 3, 0], [0, 3, 1], [0, 3, 2]]
      assert rows["uses"] == [[1, 5], [1, 6], [1, 7]]
      assert answers.lowered_flowlog == answers.lowered
    end

    @tag :flowlog
    @tag :tmp_dir
    test "asks by a negation of what a joined atom binds", %{tmp_dir: dir} do
      inputs = %{
        "instr" => [[1, "trim"], [2, "move"], [3, "call"]],
        "u" => [[1, 1, 2], [2, 1, 1500], [3, 1, 3000], [5, 1, 40]],
        "skip" => [["move"]],
        "s" => [["a"]]
      }

      answers = answers(@kept, inputs, dir)
      assert answers.reference == {:ok, %{"uses" => [[1, 0], [1, 1]]}}
      assert answers.flowlog == answers.reference

      assert {:ok, %{"herbrand__range0__demand" => [[0, 2]]}} = answers.lowered
      assert answers.lowered_flowlog == answers.lowered
    end

    @tag :flowlog
    @tag :tmp_dir
    test "a recursive rule's ranges have the same rows on both engines", %{tmp_dir: dir} do
      inputs = %{"n" => [[1, 3], [2, 0], [4, -2]]}

      answers = answers(@recursive, inputs, dir)

      assert answers.reference ==
               {:ok,
                %{
                  "reach" => [[1, 0], [1, 1], [1, 2], [1, 3], [2, 0], [4, -2], [4, -1], [4, 0]],
                  "far" => for(x <- [1, 2, 4], k <- 0..5, do: [x, k])
                }}

      assert answers.flowlog == answers.reference
      assert {:ok, _rows} = answers.lowered
      assert answers.lowered_flowlog == answers.lowered
    end
  end
end
