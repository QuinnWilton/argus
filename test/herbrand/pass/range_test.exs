defmodule Herbrand.Pass.RangeTest do
  @moduledoc """
  What `Herbrand.Pass.Range` makes for each shape of range: the numbers
  as facts, ends an atom holds, ends that are computed, and a value that
  is only tested; and that what asks for a range is the part of the
  rule joined to its ends, with the rows the definition gives.

  Nothing here reads the lowered program's text. That a lowered program
  answers as the written one is a property of every generated program
  (`Herbrand.InvariantsPropertyTest`), and is held here too, over
  generated rows. What these tests add is what no answer shows: which
  relations the pass makes, which rows it asks for, and what a rule it
  makes reads. Those are the cost of a range, and are said as rows and
  as reads.
  """

  use ExUnit.Case, async: true

  alias Herbrand.IR
  alias Herbrand.Pass.Range
  alias Herbrand.Test.Answers
  alias Herbrand.Test.Invariants
  alias Herbrand.Test.RangeCases

  @inputs RangeCases.declarations()

  # The lowered program, held to give the rows the written one gives,
  # over generated rows that derive some.
  defp lowered(text, agreement \\ :ok) do
    program = Answers.parse(@inputs <> text)
    {lowered, sources} = Range.lower(program)
    assert length(sources) == length(lowered.statements)
    refute Range.used?(lowered)
    assert Invariants.rows_agree!(program, lowered) == agreement
    lowered
  end

  # Every relation's rows, the pass's own among them.
  defp rows(lowered, inputs) do
    assert {:ok, rows} = Answers.reference(lowered, inputs, check: false, relations: :all)
    rows
  end

  # The relations the rules of `name` read, and the relations of the
  # program named with `prefix`.
  defp reads(%IR.Program{statements: statements}, name) do
    Enum.sort(
      for %IR.Rule{heads: [%IR.Atom{relation: ^name}], body: body} <- statements,
          {_how, read} <- IR.body_references(body),
          uniq: true,
          do: read
    )
  end

  defp made(%IR.Program{statements: statements}, prefix) do
    for %IR.Relation{name: name} <- statements, String.starts_with?(name, prefix), do: name
  end

  test "a range of two constants is its numbers, as facts" do
    lowered =
      lowered("""
      .decl o(v: number)
      .output o
      o(v) :- n(v, _), v = range(2, -1).
      """)

    # Stated, not derived: no rule, no demand, no power of two.
    assert made(lowered, "herbrand__") == ["herbrand__range0"]
    assert reads(lowered, "herbrand__range0") == []
    assert rows(lowered, %{"n" => []})["herbrand__range0"] == [[0], [1], [2]]
  end

  test "ends an atom holds are asked for by the part of the rule joined to them" do
    lowered =
      lowered("""
      .decl o(x: number, v: number)
      .output o
      o(x, v) :- n(x, y), s(t), v = range(x, y), x < y, strlen(t) > v.
      """)

    # The demand reads the atom that binds the ends and the test of what
    # it binds, and neither the other atom, which shares no variable
    # with it, nor the test of the number.
    assert reads(lowered, "herbrand__range0__demand") == ["n"]

    rows = rows(lowered, %{"n" => [[0, 3], [2, 1], [5, 5]], "s" => []})
    assert rows["herbrand__range0__demand"] == [[0, 3]]
    assert rows["herbrand__range0"] == [[0, 3, 0], [0, 3, 1], [0, 3, 2]]

    # The powers a range doubles by are those its type holds: FlowLog
    # has no `int32` past the last of them.
    assert List.last(rows["herbrand__pow2__int32"]) == [Integer.pow(2, 30)]
  end

  test "computed ends are derived beside every variable they are computed from" do
    lowered =
      lowered("""
      .decl o(t: symbol, v: number)
      .output o
      o(t, v) :- s(t), n(x, y), v = range(min(x, 1), strlen(t) - y).
      """)

    # The ends are computed once, where both atoms are joined, and asked
    # for by their values alone.
    assert reads(lowered, "herbrand__range0__site") == ["n", "s"]
    assert reads(lowered, "herbrand__range0__demand") == ["herbrand__range0__site"]
    assert "herbrand__range0__site" in reads(lowered, "o")

    rows = rows(lowered, %{"n" => [[0, 1], [4, 1], [7, 2]], "s" => [["abc"]]})
    assert rows["herbrand__range0__demand"] == [[0, 2], [1, 1], [1, 2]]
    assert rows["o"] == [["abc", 0], ["abc", 1]]
  end

  test "a value that is no variable is held equal to the range's number" do
    lowered =
      lowered("""
      .decl o(x: number)
      .output o
      o(x) :- n(x, y), y + 1 = range(0, x).
      """)

    assert rows(lowered, %{"n" => [[3, 1], [3, 2], [3, 5], [0, -1]]})["o"] == [[3]]
  end

  test "an int64 range has the powers of its own type" do
    lowered =
      lowered("""
      .decl wide(a: int64, b: int64) mutable
      .input wide
      .decl o(v: int64)
      .output o
      o(v) :- wide(a, b), v = range(a, b).
      """)

    assert [%IR.Relation{fields: fields}] =
             for(%IR.Relation{name: "herbrand__range0"} = made <- lowered.statements, do: made)

    assert Enum.map(fields, & &1.type) == [:int64, :int64, :int64]

    rows = rows(lowered, %{"wide" => [[1, 3]]})
    assert List.last(rows["herbrand__pow2__int64"]) == [Integer.pow(2, 62)]
    assert made(lowered, "herbrand__pow2__int32") == []
  end

  describe "what asks for a range" do
    # The reference engine's rows for a case's program as written and,
    # for the lowered program, of every relation the pass makes: what
    # asked for a range and the numbers it was given. FlowLog is held to
    # both where there is an engine (`Herbrand.FlowLog.RangeTest`).
    defp answers(name) do
      program = Answers.parse(RangeCases.text(name))
      {:ok, lowered, nil} = Answers.lowered(program)
      inputs = RangeCases.inputs(name)

      %{
        reference: Answers.reference(program, inputs),
        lowered: Answers.reference(Answers.probed(lowered), inputs)
      }
    end

    test "reads every atom joined to the ends, and no atom that is not" do
      # Generated rows hold no `"trim"`, so they derive nothing of the
      # first: the case's own inputs hold it to rows (below).
      # `instr` and both atoms of `u` are joined to the end by `i`.
      assert reads(
               lowered(RangeCases.rules(:trims), :nothing_derived),
               "herbrand__range0__demand"
             ) ==
               ["instr", "u"]

      # An atom that shares no variable with the ends is not joined to
      # them, and a negation of what a joined atom binds is a test.
      assert reads(lowered(RangeCases.rules(:kept)), "herbrand__range0__demand") ==
               ["instr", "skip", "u"]
    end

    test "leaves out an atom derived from the rule's own head unless it binds an end" do
      lowered = lowered(RangeCases.rules(:recursive))

      # `reach` only narrows here, and the rule derives it: a demand that
      # read it would be asked for inside the recursion.
      assert reads(lowered, "herbrand__range0__demand") == ["n"]

      # `far` binds the end, and `n` is derived apart from `far`.
      assert reads(lowered, "herbrand__range1__site") == ["far", "n"]
    end

    test "asks for no range of a row another atom of the rule excludes" do
      answers = answers(:trims)
      assert answers.reference == {:ok, %{"uses" => [[1, 5], [1, 6], [1, 7]]}}

      # Neither the `move` instruction's operand nor the operand of no
      # instruction asks for its thousand numbers.
      assert {:ok, %{"herbrand__range0__demand" => [[0, 3]]} = rows} = answers.lowered
      assert rows["herbrand__range0"] == [[0, 3, 0], [0, 3, 1], [0, 3, 2]]
      assert rows["uses"] == [[1, 5], [1, 6], [1, 7]]
    end

    test "asks by a negation of what a joined atom binds" do
      answers = answers(:kept)
      assert answers.reference == {:ok, %{"uses" => [[1, 0], [1, 1]]}}
      assert {:ok, %{"herbrand__range0__demand" => [[0, 2]]}} = answers.lowered
    end

    test "a recursive rule's ranges are its numbers, written and lowered" do
      answers = answers(:recursive)

      assert answers.reference ==
               {:ok,
                %{
                  "reach" => [[1, 0], [1, 1], [1, 2], [1, 3], [2, 0], [4, -2], [4, -1], [4, 0]],
                  "far" => for(x <- [1, 2, 4], k <- 0..5, do: [x, k])
                }}

      assert {:ok, lowered} = answers.lowered
      assert Map.take(lowered, ["reach", "far"]) == elem(answers.reference, 1)
    end
  end
end
