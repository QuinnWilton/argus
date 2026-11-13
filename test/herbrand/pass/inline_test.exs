defmodule Herbrand.Pass.InlineTest do
  @moduledoc """
  What `Herbrand.Pass.Inline` writes: the lowered program's own text,
  for each shape of inline rule and of reader.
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

  defp lowered(text, inline) do
    program = Conformance.mark(Answers.parse(@inputs <> text), inline: inline)
    {lowered, sources} = Inline.lower(program)
    assert length(sources) == length(lowered.statements)
    refute Inline.used?(lowered)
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
    assert lowered(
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
           ) == """
           .decl o(a: number)
           .output o

           o(a) :-
             e(a, _),
             e(a, y_2),
             e(y_2, _).
           """
  end

  test "a variable only one alternative of the reader read is `_` in the others" do
    assert lowered(
             """
             .decl from(x: number, y: number)
             from(x, y) :- e(x, y).
             .decl o(a: number)
             .output o
             o(a) :- from(a, b), e(a, c), (a = 1 ; c = b).
             """,
             ["from"]
           ) == """
           .decl o(a: number)
           .output o

           o(a) :-
             e(a, _),
             e(a, _),
             a = 1.

           o(a) :-
             e(a, b),
             e(a, c),
             c = b.
           """
  end

  test "a relation of several rules makes a rule for each, and a head's value an equality" do
    assert lowered(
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
           ) == """
           .decl o(a: number, b: number)
           .output o

           o(a, b) :-
             e(a, b),
             b > 2.

           o(a, b) :-
             b = a + 1,
             e(_, a),
             b > 2.

           o(a, b) :-
             a = 7,
             b = 8,
             b > 2.
           """
  end

  test "a rule whose head holds another constant than the atom asks for is left out" do
    assert lowered(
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
           ) == """
           .decl o(a: number)
           .output o

           o(a) :-
             e(a, _),
             e(a, _),
             a % 2 = 0.
           .decl p(a: number)
           .output p
           """
  end

  test "a constant and `_` as arguments, and a variable a head names twice" do
    assert lowered(
             """
             .decl same(x: number, y: number)
             same(x, x) :- e(x, _).
             .decl o(a: number)
             .output o
             o(a) :- e(a, _), same(a, 5), same(_, a).
             """,
             ["same"]
           ) == """
           .decl o(a: number)
           .output o

           o(a) :-
             e(a, _),
             5 = a,
             e(a, _),
             a = x_2,
             e(x_2, _).
           """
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

    assert text == """
           .decl src(x: number)

           src(x) :-
             e(x, _).
           .decl o(y: number)
           .output o

           o(y) :-
             e(_, y),
             !src(y),
             y < 3.
           .decl p(x: number)
           .output p

           p(x) :-
             e(x, _).
           """
  end

  describe "a negated relation of tests" do
    test "is each of its rules failing, a comparison by its opposite" do
      assert lowered(
               """
               .decl odd(x: number)
               odd(x) :- x % 2 = 1.
               odd(7).
               .decl o(x: number, y: number)
               .output o
               o(x, y) :- e(x, y), z = y + 1, !odd(x), !odd(z).
               """,
               ["odd"]
             ) == """
             .decl o(x: number, y: number)
             .output o

             o(x, y) :-
               e(x, y),
               z = y + 1,
               x % 2 != 1,
               x != 7,
               z % 2 != 1,
               z != 7.
             """
    end

    test "is a rule of the reader for each way its rules fail together" do
      text =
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

      # The first rule fails by either test; the second where both of
      # its alternatives fail.
      assert text == """
             .decl o(x: number, y: number)
             .output o

             o(x, y) :-
               e(x, y),
               x >= y,
               x != 0,
               x != y.

             o(x, y) :-
               e(x, y),
               y >= 10,
               x != 0,
               x != y.
             """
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
              near(x, y) :- x - y < 2, y - x < 2.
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

      rows = for x <- -3..3, y <- -3..3, do: [x, y]
      assert {:ok, %{"is" => is, "isnt" => isnt}} = Answers.reference(program, %{"e" => rows})
      assert Enum.sort(is ++ isnt) == rows
      assert is -- isnt == is

      # What the rules say of each pair, worked out here.
      near? = fn [x, y] -> (x - y < 2 and y - x < 2) or ((x == 0 or y == 0) and x != y) end
      assert is == Enum.filter(rows, near?)

      # The lowered program, which holds no inline relation, says the same.
      lowered = Pass.lower(program, :flowlog)
      assert Pass.used(lowered) == []

      assert Answers.reference(lowered, %{"e" => rows}) ==
               Answers.reference(program, %{"e" => rows})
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
    lowered = Pass.lower(program, :flowlog)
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

    assert_raise ArgumentError, ~r/the inline relation `loop` reads itself/, fn ->
      Inline.lower(program)
    end
  end
end
