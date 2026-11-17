defmodule Herbrand.Pass.InlineTest do
  @moduledoc """
  What `Herbrand.Pass.Inline` writes, for each shape of inline rule and
  of reader: a program with no inline relation that gives the rows the
  written one gives (the reference engine reads both). The first test
  shows the text; the others hold only what a reader would see in rows,
  and a fragment where the shape of the text is the point.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Conformance
  alias Herbrand.FlowLog.Emit
  alias Herbrand.Pass
  alias Herbrand.Pass.Inline
  alias Herbrand.Test.Answers

  @inputs """
  .decl e(x: number, y: number) mutable
  .input e
  """

  # Every pair of a grid wide enough that each test of the rules below
  # holds of some rows and fails of others.
  @grid for x <- -2..11, y <- -2..11, do: [x, y]

  # The lowered program's text. Whatever the text, the lowered program
  # holds no inline relation and gives the rows the written one gives.
  defp lowered(text, inline) do
    program = Conformance.mark(Answers.parse(@inputs <> text), inline: inline)
    {lowered, sources} = Inline.lower(program)
    assert length(sources) == length(lowered.statements)
    refute Inline.used?(lowered)

    assert {:ok, _rows} = written = Answers.reference(program, %{"e" => @grid})
    assert Answers.reference(lowered, %{"e" => @grid}) == written

    lowered |> Emit.emit() |> String.replace_prefix(@inputs, "")
  end

  test "a rule is written in with its own variables renamed and its head's the reader's" do
    assert lowered(
             """
             .decl hop(x: number, z: number)
             hop(x, z) :- e(x, y), e(y, z).
             .decl o(a: number, y: number)
             .output o
             o(a, y) :- e(a, y), hop(y, a).
             """,
             ["hop"]
           ) == """
           .decl o(a: number, y: number)
           .output o

           o(a, y) :-
             e(a, y),
             e(y, y_1),
             e(y_1, a).
           """
  end

  test "a column neither the reader nor the rule reads is `_` in the rule's atom" do
    lowered(
      """
      .decl from(x: number, y: number)
      from(x, y) :- e(x, y).
      .decl twice(x: number, y: number)
      twice(x, y) :- e(x, y), e(y, _).
      .decl o(a: number)
      .output o
      o(a) :- from(a, _), twice(a, _).
      """,
      ["from", "twice"]
    )
  end

  test "a variable only one alternative of the reader read is `_` in the others" do
    lowered(
      """
      .decl from(x: number, y: number)
      from(x, y) :- e(x, y).
      .decl o(a: number)
      .output o
      o(a) :- from(a, b), e(a, c), (a = 1 ; c = b).
      """,
      ["from"]
    )
  end

  test "a relation of several rules makes a rule for each, and a head's value an equality" do
    lowered(
      """
      .decl near(x: number, y: number)
      near(x, y) :- e(x, y).
      near(x, x + 1) :- e(_, x).
      near(7, 8).
      .decl o(a: number, b: number)
      .output o
      o(a, b) :- near(a, b), b > 2.
      """,
      ["near"]
    )
  end

  test "a rule whose head holds another constant than the atom asks for is left out" do
    lowered(
      """
      .decl kind(x: number, k: symbol)
      kind(1, "one").
      kind(x, "even") :- e(x, _), x % 2 = 0.
      .decl o(a: number)
      .output o
      o(a) :- e(a, _), kind(a, "even").
      .decl p(a: number)
      .output p
      p(a) :- e(a, _), kind(a, "odd").
      """,
      ["kind"]
    )
  end

  test "a constant and `_` as arguments, and a variable a head names twice" do
    lowered(
      """
      .decl same(x: number, y: number)
      same(x, x) :- e(x, _).
      .decl o(a: number)
      .output o
      o(a) :- e(a, _), same(a, 5), same(_, a).
      """,
      ["same"]
    )
  end

  test "a relation a negation or a count reads is kept, and still written into what reads it positively" do
    text =
      lowered(
        """
        .decl src(x: number)
        src(x) :- e(x, _).
        .decl small(x: number)
        small(x) :- x < 3.
        .decl o(y: number)
        .output o
        o(y) :- e(_, y), !src(y), small(y).
        .decl p(x: number)
        .output p
        p(x) :- src(x).
        """,
        ["src", "small"]
      )

    assert text =~ "!src(y)"
    assert text =~ ".decl src(x: number)"
    refute text =~ "small"
  end

  describe "a negated relation of tests" do
    test "is each of its rules failing, a comparison by its opposite" do
      lowered(
        """
        .decl odd(x: number)
        odd(x) :- x % 2 = 1.
        odd(7).
        .decl o(x: number, y: number)
        .output o
        o(x, y) :- e(x, y), z = y + 1, !odd(x), !odd(z).
        """,
        ["odd"]
      )
    end

    test "is a rule of the reader for each way its rules fail together" do
      lowered(
        """
        .decl mid(x: number, y: number)
        mid(x, y) :- x < y, y < 10.
        mid(x, y) :- (x = 0 ; x = y).
        .decl o(x: number, y: number)
        .output o
        o(x, y) :- e(x, y), !mid(x, y).
        """,
        ["mid"]
      )
    end

    test "that holds of everything makes no rule of its reader, and one of nothing no test" do
      text =
        lowered(
          """
          .decl any(x: number)
          any(x) :- x = x.
          any(x) :- x < 3.
          .decl three(x: number)
          three(3).
          .decl o(x: number)
          .output o
          o(x) :- e(x, _), !three(4).
          .decl p(x: number)
          .output p
          p(x) :- e(x, _).
          .decl q(x: number)
          .output q
          q(x) :- e(x, _), !any(x).
          """,
          ["any", "three"]
        )

      assert text =~ "o(x) :-\n  e(x, _).\n"
      assert text =~ "q(x) :-\n  e(x, _),\n  x != x,\n  x >= 3.\n"
    end

    test "with a column given no value, or a rule that reads an atom, is read as a relation" do
      text =
        lowered(
          """
          .decl under(x: number, y: number)
          under(x, y) :- e(x, y), x < y.
          .decl o(x: number)
          .output o
          o(x) :- e(x, _), !under(x, _).
          """,
          ["under"]
        )

      assert text =~ ".decl under(x: number, y: number)\n"
      assert text =~ "!under(x, _)"
    end

    test "and the relation itself split a relation in two, as the reference engine reads them" do
      program =
        Conformance.mark(
          Answers.parse(
            @inputs <>
              """
              .decl near(x: number, y: number)
              near(x, y) :- x / 2 = y / 2, x % 3 != 1.
              near(x, y) :- (x = 0 ; y = 0), x != y.
              .decl is(x: number, y: number)
              .output is
              is(x, y) :- e(x, y), near(x, y).
              .decl isnt(x: number, y: number)
              .output isnt
              isnt(x, y) :- e(x, y), !near(x, y).
              """
          ),
          inline: ["near"]
        )

      # The ends of the type's width among them: every value the rules
      # test has a value there too.
      ends = [-2_147_483_648, 2_147_483_647]

      rows =
        Enum.sort(
          for x <- Enum.to_list(-3..3) ++ ends, y <- Enum.to_list(-3..3) ++ ends, do: [x, y]
        )

      assert {:ok, %{"is" => is, "isnt" => isnt}} = Answers.reference(program, %{"e" => rows})
      assert Enum.sort(is ++ isnt) == rows
      assert is -- isnt == is

      # What the rules say of each pair, worked out here.
      near? = fn [x, y] ->
        (div(x, 2) == div(y, 2) and rem(x, 3) != 1) or ((x == 0 or y == 0) and x != y)
      end

      assert is == Enum.filter(rows, near?)

      # The lowered program, which holds no inline relation, says the same.
      lowered = Pass.lower(program, :flowlog).program
      assert Pass.used(lowered) == []

      assert Answers.reference(lowered, %{"e" => rows}) ==
               Answers.reference(program, %{"e" => rows})
    end
  end

  describe "a relation whose tests compute what may have no value" do
    # `x + y` leaves the width at the ends of it, where no rule of the
    # relation holds, so its negation does: the opposite comparison has
    # no value there either, and would hold of nothing.
    @ends [[2_147_483_647, 1], [-2_147_483_648, -1], [1, 2], [20, 30]]

    defp sums(rule) do
      Conformance.mark(
        Answers.parse(
          @inputs <>
            """
            .decl small(x: number, y: number)
            #{rule}
            .decl is(x: number, y: number)
            .output is
            is(x, y) :- e(x, y), small(x, y).
            .decl isnt(x: number, y: number)
            .output isnt
            isnt(x, y) :- e(x, y), !small(x, y).
            """
        ),
        inline: ["small"]
      )
    end

    test "is no predicate: negated, its rules stand alone or the program is refused" do
      program = sums("small(x, y) :- x + y < 10.")
      assert "H132" in for(d <- Herbrand.Check.diagnostics(program, interface: false), do: d.code)

      for rule <- [
            "small(x, y) :- x * y < 10.",
            "small(x, y) :- x / y < 10.",
            "small(x, y) :- x % 0 < 10.",
            "small(x, y) :- x / -1 < y.",
            "small(x, y) :- to_number(to_string(x)) < y.",
            "small(x, y) :- x < 10, y - 1 < 10."
          ] do
        codes = for d <- Herbrand.Check.diagnostics(sums(rule), interface: false), do: d.code
        assert "H132" in codes, rule
      end
    end

    test "negated, is read as the relation it is, and holds where no rule has a value" do
      program = sums("small(x, y) :- e(x, y), x + y < 10.")

      assert {:ok, %{"is" => [[1, 2]], "isnt" => isnt}} =
               Answers.reference(program, %{"e" => @ends})

      assert isnt == Enum.sort(@ends -- [[1, 2]])

      lowered = Pass.lower(program, :flowlog).program
      assert Pass.used(lowered) == []

      assert Answers.reference(lowered, %{"e" => @ends}) ==
               Answers.reference(program, %{"e" => @ends})
    end

    test "read by a rule that leaves a computed column unread, holds only where it has a value" do
      # The relation with `inline:` taken off means the same.
      plain =
        Answers.parse(
          @inputs <>
            """
            .decl next(x: number, y: number)
            next(x, x + 1) :- e(x, _).
            .decl o(x: number)
            .output o
            o(x) :- next(x, _).
            """
        )

      rows = [[1, 0], [2_147_483_647, 0]]
      assert Answers.reference(plain, %{"e" => rows}) == {:ok, %{"o" => [[1]]}}

      program = Conformance.mark(plain, inline: ["next"])
      assert Answers.reference(program, %{"e" => rows}) == {:ok, %{"o" => [[1]]}}
    end
  end

  describe "a column an aggregate computes, which the reader leaves unread" do
    # `w` holds the keys asked about, of which 3 has no row of `e`.
    defp aggregated(value) do
      Answers.parse(
        @inputs <>
          """
          .decl w(k: number) mutable
          .input w
          .decl least(k: number, low: number)
          least(k, #{value}) :- w(k).
          .decl o(k: number)
          .output o
          o(k) :- least(k, _).
          """
      )
    end

    @rows %{"e" => [[1, 5], [1, 7], [2, 9]], "w" => [[1], [2], [3]]}

    # The written program, the one with `least` inline, and that one
    # lowered: the first says what the other two mean.
    defp readings(value, rows) do
      plain = aggregated(value)
      program = Conformance.mark(plain, inline: ["least"])
      assert Herbrand.Check.diagnostics(program, interface: false) == []

      for program <- [plain, program, Pass.lower(program, :flowlog).program] do
        assert {:ok, %{"o" => keys}} = Answers.reference(program, rows)
        List.flatten(keys)
      end
    end

    test "holds only where a least or a greatest has a value: over no match it has none" do
      for op <- ~w[min max] do
        assert readings("#{op} v : e(k, v)", @rows) == [[1, 2], [1, 2], [1, 2]], op
      end
    end

    test "holds only where a sum stays in its type's width" do
      assert readings("sum v : e(k, v)", @rows) == [[1, 2, 3], [1, 2, 3], [1, 2, 3]]

      wide = %{"e" => [[1, 2_147_483_647], [1, 1], [2, 9]], "w" => [[1], [2], [3]]}
      assert readings("sum v : e(k, v)", wide) == [[2, 3], [2, 3], [2, 3]]
    end

    test "holds of every key where it is a count, which is 0 over no match" do
      assert readings("count : e(k, _)", @rows) == [[1, 2, 3], [1, 2, 3], [1, 2, 3]]
    end
  end

  test "the lowering for FlowLog writes inline relations in before it lowers a range" do
    program =
      Conformance.mark(
        Answers.parse(
          @inputs <>
            """
            .decl upto(n: number, v: number)
            upto(n, v) :- v = range(0, n).
            .decl o(x: number, v: number)
            .output o
            o(x, v) :- e(x, _), upto(x, v).
            """
        ),
        inline: ["upto"]
      )

    assert Pass.used(program) == [:inline, :range]
    lowered = Pass.lower(program, :flowlog).program
    assert Pass.used(lowered) == []
    assert Emit.emit(lowered) =~ "herbrand__range0(0, x, v)"
  end

  test "an inline relation that reads itself is refused by the pass too" do
    program =
      Conformance.mark(
        Answers.parse(
          @inputs <>
            """
            .decl loop(x: number)
            loop(x) :- e(x, y), loop(y).
            .decl o(x: number)
            .output o
            o(x) :- loop(x).
            """
        ),
        inline: ["loop"]
      )

    assert_raise Herbrand.Pass.Error, ~r/the inline relation `loop` reads itself/, fn ->
      Inline.lower(program)
    end
  end
end
