defmodule Herbrand.Conformance.Dialect do
  @moduledoc false

  # The conformance cases of ranges, inline relations, demand, floats
  # and the functions between numeric types
  # (`docs/herbrand/semantics.md`: "Ranges", "Inline relations",
  # "Demand", "Floats", "Numbers of two types").
  #
  # A program is FlowLog text, as the cases of `Herbrand.Conformance.Cases`
  # are. FlowLog's text spells no inline relation, so a case says which of
  # its relations are inline beside its text (`marks: [inline: [...]]`),
  # and which are demanded (`marks: [demand: %{...}]`).
  # A float in a row is an Elixir float, or `:infinity`, `:neg_infinity`
  # or `:nan` (`Herbrand.Reference.Value`).

  alias Herbrand.Conformance.Case

  @pairs """
  .decl p(x: number, y: number) mutable
  .input p
  """

  @graph """
  .decl edge(x: symbol, y: symbol) mutable
  .input edge
  """

  @numbers """
  .decl n(x: number) mutable
  .input n
  """

  @floats """
  .decl f(x: f64) mutable
  .input f
  """

  defp c(name, rules, features, program, inputs, expect, marks \\ []) do
    %Case{
      name: name,
      rules: rules,
      features: features,
      program: program,
      inputs: inputs,
      expect: expect,
      marks: marks
    }
  end

  defp rows(rows), do: Enum.sort(rows)

  @doc "Every case, in the order of the semantics."
  @spec all() :: [Case.t()]
  def all, do: ranges() ++ inline() ++ demand() ++ floats() ++ conversions()

  # ---------------------------------------------------------------------------
  # Ranges
  # ---------------------------------------------------------------------------

  defp ranges do
    [
      c(
        "a range holds each whole number from its first end toward its second, and not the second",
        ~w[range.values],
        [:range],
        @pairs <>
          """
          .decl r(x: number, y: number, v: number)
          .output r
          r(x, y, v) :- p(x, y), v = range(x, y).
          """,
        %{"p" => [[1, 4], [4, 1], [2, 2], [-2, 0]]},
        {:ok,
         %{
           "r" => [
             [-2, 0, -2],
             [-2, 0, -1],
             [1, 4, 1],
             [1, 4, 2],
             [1, 4, 3],
             [4, 1, 2],
             [4, 1, 3],
             [4, 1, 4]
           ]
         }}
      ),
      c(
        "a range gives its variable values with no atom beside it, and tests a value another literal gave",
        ~w[range.binds],
        [:range],
        @pairs <>
          """
          .decl alone(v: number)
          .output alone
          alone(v) :- v = range(0, 3).
          .decl tested(x: number)
          .output tested
          tested(x) :- p(x, _), x = range(2, 5).
          .decl holds(x: number)
          .output holds
          holds(x) :- p(x, _), 3 = range(x, 5).
          .decl both(x: number, v: number)
          .output both
          both(x, v) :- p(x, _), v = range(0, x), v = range(1, 3).
          """,
        %{"p" => [[1, 4], [4, 1], [2, 2], [-2, 0]]},
        {:ok,
         %{
           "alone" => [[0], [1], [2]],
           "tested" => [[2], [4]],
           "holds" => [[-2], [1], [2]],
           "both" => [[2, 1], [4, 1], [4, 2]]
         }}
      ),
      c(
        "a range's ends may be computed, from a string's length and from another range's number",
        ~w[range.values range.binds],
        [:range, :strings],
        """
        .decl s(x: symbol) mutable
        .input s
        .decl at(x: symbol, i: number, c: symbol)
        .output at
        at(x, i, c) :- s(x), i = range(0, strlen(x)), c = substr(x, i, 1).
        .decl pair(i: number, j: number)
        .output pair
        pair(i, j) :- s(x), x = "abc", i = range(0, strlen(x)), j = range(i + 1, strlen(x)).
        """,
        %{"s" => [["abc"], ["hé"], ["x"]]},
        {:ok,
         %{
           "at" => [
             ["abc", 0, "a"],
             ["abc", 1, "b"],
             ["abc", 2, "c"],
             ["hé", 0, "h"],
             ["hé", 1, "é"],
             ["x", 0, "x"]
           ],
           "pair" => [[0, 1], [0, 2], [1, 2]]
         }}
      ),
      c(
        "ends computed from two columns of one atom are the ends of that row alone",
        ~w[range.values],
        [:range],
        @pairs <>
          """
          .decl r(x: number, v: number)
          .output r
          r(x, v) :- p(x, y), v = range(min(x, 1), y - 1), v < y.
          """,
        # Two rows share `x`, and each has ends of its own: `(0, 0)` has
        # the range from 0 down to 0, which is not less than 0, and
        # `(0, -1)` the range from 0 down to -1, neither less than -1.
        %{"p" => [[0, 0], [0, -1], [5, 3]]},
        {:ok, %{"r" => [[5, 1]]}}
      ),
      c(
        "a range's numbers are of its ends' type, and a range of more numbers than the type holds has none",
        ~w[range.type range.width integer.overflow],
        [:range, :integer_types, :overflow],
        """
        .decl b(x: int8, y: int8) mutable
        .input b
        .decl narrow(x: int8, y: int8, v: int8)
        .output narrow
        narrow(x, y, v) :- b(x, y), v = range(x, y), v > 125.
        .decl wide(v: int64)
        .output wide
        wide(v) :- b(_, _), v = range(4294967296, 4294967299).
        .decl none(v: int8)
        .output none
        none(v) :- b(_, _), v = range(-128, 127).
        .decl most(v: int8)
        .output most
        most(v) :- b(_, _), v = range(-1, 126), v > 123.
        """,
        %{"b" => [[120, 127], [-128, 127], [127, 120]]},
        {:ok,
         %{
           "narrow" => [[120, 127, 126], [127, 120, 126], [127, 120, 127]],
           "wide" => [[4_294_967_296], [4_294_967_297], [4_294_967_298]],
           "none" => [],
           "most" => [[124], [125]]
         }}
      ),
      c(
        "a range held to a value of another integer type holds where a number of it equals the value",
        ~w[range.type integer.widening],
        [:range, :integer_types],
        """
        .decl n(x: number, y: number) mutable
        .input n
        .decl w(v: int64) mutable
        .input w
        .decl s(v: int8) mutable
        .input s
        .decl u(v: uint32) mutable
        .input u
        .decl wide(v: int64, x: number)
        .output wide
        wide(v, x) :- n(x, y), w(v), v = range(x, y).
        .decl narrow(v: int8, x: number)
        .output narrow
        narrow(v, x) :- n(x, y), s(v), range(x, y) = v.
        .decl unsigned(v: uint32, x: number)
        .output unsigned
        unsigned(v, x) :- n(x, y), u(v), v = range(x, y).
        .decl named(x: number, y: number)
        .output named
        named(x, y) :- n(x, y), as(y, int64) = range(x, 5).
        .decl computed(v: int64, x: number)
        .output computed
        computed(v, x) :- n(x, y), w(v), v + 1 = range(x, y).
        .decl into(v: int64, x: number)
        .output into
        into(v, x) :- n(x, y), v = range(x, y).
        .decl either(v: int64)
        .output either
        either(v) :- w(v), n(x, y), (v = range(x, y); v = 4294967296).
        """,
        %{
          "n" => [[2, 5], [-2, 1], [3, 3]],
          "w" => [[4], [-1], [4_294_967_296], [2]],
          "s" => [[3], [-2], [9]],
          "u" => [[4], [4_294_967_295], [0]]
        },
        # `4294967296` and `4294967295` are numbers of no range of two
        # `number`s, and `9` of none of these.
        {:ok,
         %{
           "wide" => rows([[4, 2], [2, 2], [-1, -2]]),
           "narrow" => rows([[3, 2], [-2, -2]]),
           "unsigned" => rows([[4, 2], [0, -2]]),
           "named" => rows([[-2, 1], [3, 3]]),
           "computed" => rows([[2, 2], [-1, -2]]),
           "into" => rows([[2, 2], [3, 2], [4, 2], [-2, -2], [-1, -2], [0, -2]]),
           "either" => rows([[4], [-1], [2], [4_294_967_296]])
         }}
      ),
      c(
        "an inline rule's range gives its reader's variable its numbers at the head's type, or tests the value it has",
        ~w[range.type range.binds inline.reader integer.widening],
        [:range, :inline, :integer_types],
        """
        .decl n(x: number) mutable
        .input n
        .decl w(v: int64) mutable
        .input w
        .decl below(v: int64, x: number)
        below(v, x) :- v = range(0, x).
        .decl given(v: int64, x: number)
        .output given
        given(v, x) :- n(x), below(v, x).
        .decl tested(v: int64, x: number)
        .output tested
        tested(v, x) :- w(v), n(x), below(v, x).
        """,
        %{"n" => [[2], [-2], [3]], "w" => [[4], [-1], [4_294_967_296], [2]]},
        {:ok,
         %{
           "given" => rows([[0, 2], [1, 2], [0, -2], [-1, -2], [0, 3], [1, 3], [2, 3]]),
           "tested" => rows([[-1, -2], [2, 3]])
         }},
        inline: ["below"]
      ),
      c(
        "a range under a cast is not alone on its side, and is refused",
        ~w[range.placed],
        [:range, :integer_types],
        @pairs <>
          """
          .decl o(v: int64)
          .output o
          o(v) :- p(x, y), v = as(range(x, y), int64).
          """,
        %{"p" => [[1, 2]]},
        {:rejected, "H0905"}
      ),
      c(
        "a range that is not alone against a variable in a rule's body is refused",
        ~w[range.placed],
        [:range],
        @pairs <>
          """
          .decl o(v: number)
          .output o
          o(1 bshl range(0, 3)) :- p(_, _).
          """,
        %{"p" => [[1, 2]]},
        {:rejected, "H0905"}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Inline relations
  # ---------------------------------------------------------------------------

  defp inline do
    [
      c(
        "an inline relation is its rules written into the rule that reads it: one rule for each, a fact among them",
        ~w[inline.written],
        [:inline],
        @graph <>
          """
          .decl hop(x: symbol, z: symbol)
          hop(x, z) :- edge(x, y), edge(y, z).
          hop(x, x) :- edge(x, _).
          hop("z", "z").
          .decl two(x: symbol, z: symbol)
          .output two
          two(x, z) :- hop(x, z).
          .decl from(x: symbol)
          .output from
          from(x) :- edge(x, _), hop(x, _).
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["c", "c"]]},
        {:ok,
         %{
           "two" => [
             ["a", "a"],
             ["a", "c"],
             ["b", "b"],
             ["b", "c"],
             ["c", "c"],
             ["z", "z"]
           ],
           "from" => [["a"], ["b"], ["c"]]
         }},
        inline: ["hop"]
      ),
      c(
        "an inline rule leaves its head's variables to its reader, and one inline relation reads another",
        ~w[inline.reader inline.written],
        [:inline],
        @numbers <>
          """
          .decl small(x: number)
          small(x) :- x < 3.
          .decl between(x: number, y: number, gap: number)
          between(x, y, y - x) :- small(x), small(y), x < y.
          .decl o(x: number, y: number, gap: number)
          .output o
          o(x, y, gap) :- n(x), n(y), between(x, y, gap).
          """,
        %{"n" => [[0], [1], [2], [3]]},
        {:ok, %{"o" => [[0, 1, 1], [0, 2, 2], [1, 2, 1]]}},
        inline: ["small", "between"]
      ),
      c(
        "an inline rule says nothing of a column its body does not name: its reader's `_` or a variable with no value there holds of every row",
        ~w[inline.reader],
        [:inline],
        @numbers <>
          """
          .decl one(x: number, y: number)
          one(x, y) :- n(x).
          .decl dup(x: number, y: number, z: number)
          dup(x, y, y) :- n(x).
          .decl unread(x: number)
          .output unread
          unread(x) :- n(x), one(x, free).
          .decl blank(x: number)
          .output blank
          blank(x) :- n(x), dup(x, free, _).
          .decl first(x: number)
          .output first
          first(x) :- n(x), dup(x, _, free).
          .decl same(x: number, y: number)
          .output same
          same(x, y) :- n(x), n(y), dup(x, y, y).
          .decl cast(x: int64, y: number)
          cast(as(y, int64), y) :- n(_).
          .decl unread_cast(x: number)
          .output unread_cast
          unread_cast(x) :- n(x), cast(_, _).
          """,
        %{"n" => [[0], [1]]},
        {:ok,
         %{
           "unread" => [[0], [1]],
           "blank" => [[0], [1]],
           "first" => [[0], [1]],
           "same" => [[0, 0], [0, 1], [1, 0], [1, 1]],
           "unread_cast" => [[0], [1]]
         }},
        inline: ["one", "dup", "cast"]
      ),
      c(
        "an inline relation is read at its columns' types, and its rule compares, converts and widens between them",
        ~w[inline.columns inline.reader integer.widening],
        [:inline, :integer_types],
        """
        .decl n(x: number, y: number) mutable
        .input n
        .decl s(v: int8) mutable
        .input s
        .decl plus(x: number, y: number, t: int64)
        plus(x, y, t) :- t = x + y.
        .decl total(x: number, t: int64)
        .output total
        total(x, t) :- n(x, y), plus(x, y, t).
        .decl same(v: int8, x: number)
        same(v, x) :- as(v, number) = x.
        .decl both(v: int8)
        .output both
        both(v) :- s(v), n(x, _), same(v, x).
        .decl widened(x: number)
        .output widened
        widened(x) :- s(v), same(v, x).
        .decl apart(v: int8, x: number)
        .output apart
        apart(v, x) :- s(v), n(x, _), !same(v, x).
        .decl fits(v: int8, x: number)
        fits(v, x) :- v = to_int8(x).
        .decl narrowed(v: int8)
        .output narrowed
        narrowed(v) :- n(x, _), fits(v, x).
        """,
        %{"n" => [[2, 5], [300, 1], [-3, 0]], "s" => [[2], [9]]},
        # 300 is no `int8`, so `fits` holds of no `v` for it.
        {:ok,
         %{
           "total" => rows([[2, 7], [300, 301], [-3, -3]]),
           "both" => [[2]],
           "widened" => [[2], [9]],
           "apart" => rows([[2, 300], [2, -3], [9, 2], [9, 300], [9, -3]]),
           "narrowed" => rows([[2], [-3]])
         }},
        inline: ["plus", "same", "fits"]
      ),
      c(
        "an atom of an inline relation takes no integer of another type than its column's",
        ~w[inline.columns],
        [:inline, :integer_types],
        """
        .decl n(x: number) mutable
        .input n
        .decl w(y: int64) mutable
        .input w
        .decl under(a: number, b: number)
        under(a, b) :- a < b.
        .decl o(x: number)
        .output o
        o(x) :- n(x), w(y), under(x, y).
        """,
        %{"n" => [[1]], "w" => [[2]]},
        {:rejected, "H0401"},
        inline: ["under"]
      ),
      c(
        "an inline rule's equality gives its head's variable no value its column does not hold",
        ~w[inline.columns],
        [:inline, :integer_types],
        """
        .decl n(x: number) mutable
        .input n
        .decl eq(v: int8, x: number)
        eq(v, x) :- v = x.
        .decl o(v: number)
        .output o
        o(v) :- n(x), eq(v, x).
        """,
        %{"n" => [[1]]},
        {:rejected, "H0414"},
        inline: ["eq"]
      ),
      c(
        "a rule of an inline relation that cannot hold of an atom's constant is a rule all the same, and binds what it reads",
        ~w[inline.reader inline.written],
        [:inline],
        @numbers <>
          """
          .decl pick(x: number, k: number)
          pick(x, 2) :- n(x).
          pick(x, 1) :- x < 3.
          .decl o(x: number)
          .output o
          o(x) :- pick(x, 2).
          """,
        %{"n" => [[0], [5]]},
        {:rejected, "H0614"},
        inline: ["pick"]
      ),
      c(
        "an atom of an inline relation that asks for a constant no rule has there holds of nothing",
        ~w[inline.written],
        [:inline],
        @numbers <>
          """
          .decl one(x: number, k: number)
          one(1, 5).
          .decl none(x: number)
          .output none
          none(x) :- n(x), one(x, 0).
          .decl some(x: number)
          .output some
          some(x) :- n(x), one(x, 5).
          """,
        %{"n" => [[0], [1], [5]]},
        {:ok, %{"none" => [], "some" => [[1]]}},
        inline: ["one"]
      ),
      c(
        "an inline relation is written into a rule that reads a component's instance, and into a component's rule",
        ~w[inline.written component.instance],
        [:inline, :component, :recursion],
        @graph <>
          """
          .decl same(x: symbol, y: symbol)
          same(x, y) :- x = y.
          .decl other(x: symbol, y: symbol)
          other(x, y) :- x != y.
          .comp Walk {
            .decl seed(x: symbol)
            .decl reaches(x: symbol)
            reaches(x) :- seed(x).
            reaches(y) :- reaches(x), edge(x, y), other(x, y).
          }
          .init walk = Walk
          walk.seed("a").
          .decl o(x: symbol)
          .output o
          o(x) :- walk.reaches(x), edge(x, y), same(x, y).
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["c", "c"], ["d", "d"]]},
        {:ok, %{"o" => [["c"]]}},
        inline: ["same", "other"]
      ),
      c(
        "a member an instance gives a relation holds that relation's rows, beside the member's own rules",
        ~w[component.bind component.instance],
        [:component, :bind, :recursion, :negation, :count],
        @graph <>
          """
          .decl skip(x: symbol, y: symbol) mutable
          .input skip
          .comp Walk {
            .decl step(x: symbol, y: symbol)
            .decl cut(x: symbol, y: symbol)
            .decl seed(x: symbol)
            .decl reaches(x: symbol)
            .decl fan(x: symbol, n: number)
            reaches(x) :- seed(x).
            reaches(y) :- reaches(x), step(x, y), !cut(x, y).
            fan(x, count : { step(x, _) }) :- reaches(x).
          }
          .comp Twice {
            .decl step(x: symbol, y: symbol)
            .decl seed(x: symbol)
            .decl none(x: symbol, y: symbol)
            .init inner = Walk
          }
          .init walk = Walk
          walk.seed("a").
          .init again = Twice
          again.seed(x) :- walk.reaches(x), x != "a".
          .decl o(x: symbol, n: number)
          .output o
          o(x, n) :- walk.fan(x, n).
          .decl p(x: symbol, n: number)
          .output p
          p(x, n) :- again.inner.fan(x, n).
          """,
        %{
          "edge" => [["a", "b"], ["b", "c"], ["b", "d"], ["d", "e"]],
          "skip" => [["b", "d"]]
        },
        {:ok,
         %{
           "o" => [["a", 1], ["b", 1], ["c", 0]],
           "p" => [["b", 1], ["c", 0], ["d", 1], ["e", 0]]
         }},
        binds: %{
          "walk" => [{"step", "edge"}, {"cut", "skip"}],
          "again" => [{"step", "edge"}],
          "inner" => [{"step", "step"}, {"seed", "seed"}, {"cut", "none"}]
        }
      ),
      c(
        "a reader that gives an inline rule's variable no value is refused",
        ~w[inline.reader],
        [:inline],
        @numbers <>
          """
          .decl small(x: number)
          small(x) :- x < 3.
          .decl o(x: number)
          .output o
          o(x) :- small(x).
          .decl kept(x: number)
          .output kept
          kept(x) :- n(x).
          """,
        %{"n" => [[1]]},
        {:rejected, "H0601"},
        inline: ["small"]
      ),
      c(
        "an inline rule that says nothing of a column holds whatever its reader has there",
        ~w[inline.reader inline.written],
        [:inline],
        @numbers <>
          """
          .decl low(x: number, y: number)
          low(x, y) :- x < 3.
          .decl o(x: number)
          .output o
          o(x) :- n(x), low(x, _).
          .decl p(x: number, y: number)
          .output p
          p(x, y) :- n(x), n(y), low(x, y).
          """,
        %{"n" => [[1], [2], [3]]},
        {:ok,
         %{
           "o" => [[1], [2]],
           "p" => [[1, 1], [1, 2], [1, 3], [2, 1], [2, 2], [2, 3]]
         }},
        inline: ["low"]
      ),
      c(
        "an inline relation is stratified as what its rules read, and may be read in a recursion",
        ~w[inline.strata],
        [:inline, :negation, :recursion],
        @graph <>
          """
          .decl step(x: symbol, y: symbol)
          step(x, y) :- edge(x, y), x != y.
          .decl leaf(x: symbol)
          leaf(x) :- edge(_, x), !edge(x, _).
          .decl reach(x: symbol, y: symbol)
          .output reach
          reach(x, y) :- step(x, y).
          reach(x, z) :- reach(x, y), step(y, z).
          .decl ends(x: symbol, y: symbol)
          .output ends
          ends(x, y) :- reach(x, y), leaf(y).
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["a", "d"], ["b", "b"]]},
        {:ok,
         %{
           "reach" => [["a", "b"], ["a", "c"], ["a", "d"], ["b", "c"]],
           "ends" => [["a", "c"], ["a", "d"], ["b", "c"]]
         }},
        inline: ["step", "leaf"]
      ),
      c(
        "a negation an inline relation brings into its reader's own recursion is refused",
        ~w[inline.strata negation.stratified],
        [:inline, :negation, :recursion],
        @graph <>
          """
          .decl fresh(x: symbol, y: symbol)
          fresh(x, y) :- edge(x, y), !reach(y, x).
          .decl reach(x: symbol, y: symbol)
          .output reach
          reach(x, y) :- edge(x, y).
          reach(x, z) :- reach(x, y), fresh(y, z).
          """,
        %{"edge" => [["a", "b"]]},
        {:rejected, "H0701"},
        inline: ["fresh"]
      ),
      c(
        "a negation and an aggregate read an inline relation as the relation its rules derive",
        ~w[inline.tested],
        [:inline, :negation, :count],
        @graph <>
          """
          .decl src(x: symbol)
          src(x) :- edge(x, _).
          .decl sink(y: symbol)
          .output sink
          sink(y) :- edge(_, y), !src(y).
          .decl sources(n: number)
          .output sources
          sources(n) :- n = count : { src(x) }.
          .decl out(x: symbol)
          .output out
          out(x) :- src(x), x != "a".
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["a", "c"]]},
        {:ok, %{"sink" => [["c"]], "sources" => [[2]], "out" => [["b"]]}},
        inline: ["src"]
      ),
      c(
        "a negated inline relation of tests holds where none of its rules does",
        ~w[inline.negated],
        [:inline, :negation],
        @numbers <>
          """
          .decl odd_or_small(x: number)
          odd_or_small(x) :- x < 3.
          odd_or_small(x) :- x % 2 = 1, x != 7.
          odd_or_small(9).
          .decl o(x: number)
          .output o
          o(x) :- n(x), !odd_or_small(x).
          .decl p(x: number)
          .output p
          p(x) :- n(x), odd_or_small(x).
          """,
        %{"n" => [[1], [2], [4], [5], [7], [8], [9], [10]]},
        {:ok, %{"o" => [[4], [7], [8], [10]], "p" => [[1], [2], [5], [9]]}},
        inline: ["odd_or_small"]
      ),
      c(
        "a negated inline relation whose rule reads an atom has rules that stand alone",
        ~w[inline.tested],
        [:inline, :negation],
        @numbers <>
          """
          .decl below(x: number)
          below(x) :- n(y), x < y.
          .decl o(x: number)
          .output o
          o(x) :- n(x), !below(x).
          """,
        %{"n" => [[1]]},
        {:rejected, "H0904"},
        inline: ["below"]
      ),
      c(
        "a negated inline relation of tests is given a value in every column",
        ~w[inline.negated inline.tested],
        [:inline, :negation],
        @numbers <>
          """
          .decl under(x: number, y: number)
          under(x, y) :- x < y.
          .decl o(x: number)
          .output o
          o(x) :- n(x), !under(x, _).
          """,
        %{"n" => [[1]]},
        {:rejected, "H0904"},
        inline: ["under"]
      ),
      c(
        "an inline relation is no output",
        ~w[inline.refused],
        [:inline],
        @numbers <>
          """
          .decl small(x: number)
          .output small
          small(x) :- n(x), x < 3.
          """,
        %{"n" => [[1]]},
        {:rejected, "H0901"},
        inline: ["small"]
      ),
      c(
        "an inline relation that reads itself through another is refused",
        ~w[inline.refused],
        [:inline],
        @numbers <>
          """
          .decl even(x: number)
          even(0).
          even(x) :- odd(y), x = y + 1.
          .decl odd(x: number)
          odd(x) :- even(y), x = y + 1.
          .decl o(x: number)
          .output o
          o(x) :- n(x), even(x).
          """,
        %{"n" => [[1]]},
        {:rejected, "H0903"},
        inline: ["even", "odd"]
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Demand
  # ---------------------------------------------------------------------------

  defp demand do
    [
      c(
        "a demanded relation holds a row only where its demand relation holds the row's key, through a recursion that asks as it goes",
        ~w[demand.guard demand.ordinary],
        [:demand, :recursion],
        @graph <>
          """
          .decl want(x: symbol) mutable
          .input want
          .decl asked(x: symbol)
          asked(x) :- want(x).
          asked(y) :- asked(x), edge(x, y).
          .decl reaches(x: symbol, y: symbol)
          .output reaches
          reaches(x, y) :- edge(x, y).
          reaches(x, z) :- edge(x, y), reaches(y, z).
          """,
        %{
          "edge" => [["a", "b"], ["b", "c"], ["c", "d"], ["e", "f"]],
          "want" => [["b"]]
        },
        {:ok, %{"reaches" => [["b", "c"], ["b", "d"], ["c", "d"]]}},
        demand: %{"reaches" => {"asked", ["x"]}}
      ),
      c(
        "a fact of a demanded relation holds where its key is asked for, and a computed key is asked for by its value",
        ~w[demand.fact demand.value],
        [:demand, :facts, :head_expression, :arithmetic],
        @numbers <>
          """
          .decl asked(kind: symbol, x: number)
          asked("square", x) :- n(x).
          .decl sq(x: number, kind: symbol, y: number)
          .output sq
          sq(x + 1, "square", x * x) :- n(x).
          sq(x, "cube", x * x * x) :- n(x).
          sq(7, "square", 49).
          sq(100, "square", 0).
          """,
        %{"n" => [[1], [2], [7]]},
        {:ok, %{"sq" => [[2, "square", 1], [7, "square", 49]]}},
        demand: %{"sq" => {"asked", ["kind", "x"]}}
      ),
      c(
        "each instance of a component asks for its own keys, and a rule of an instance's member is read with that instance's demand relation",
        ~w[demand.scope component.instance],
        [:demand, :component, :recursion],
        @graph <>
          """
          .comp Walk {
            .decl asked(x: symbol)
            .decl hop(x: symbol, y: symbol)
            hop(x, y) :- edge(x, y).
            hop(x, z) :- hop(x, y), edge(y, z).
          }
          .init near = Walk
          .init far = Walk
          near.asked("a").
          far.asked(x) :- edge(_, x).
          far.hop(x, x) :- edge(x, _).
          .decl o(which: symbol, x: symbol, y: symbol)
          .output o
          o("near", x, y) :- near.hop(x, y).
          o("far", x, y) :- far.hop(x, y).
          """,
        %{"edge" => [["a", "b"], ["b", "c"]]},
        {:ok,
         %{
           "o" => [
             ["far", "b", "b"],
             ["far", "b", "c"],
             ["near", "a", "b"],
             ["near", "a", "c"]
           ]
         }},
        demand: %{"hop" => {"asked", ["x"]}}
      ),
      c(
        "a negation of a demanded relation holds wherever its key is not asked for, and a preference chooses among the rows that are",
        ~w[demand.read demand.guard],
        [:demand, :negation, :prefer],
        @numbers <>
          """
          .decl asked(x: number)
          asked(x) :- n(x), x < 3.
          .decl half(x: number, how: symbol)
          half(x, "even") :- n(x), x % 2 = 0.
          half(x, "any") :- n(x).
          .decl o(x: number, how: symbol)
          .output o
          o(x, how) :- half(x, how).
          o(x, "none") :- n(x), !half(x, _).
          """,
        %{"n" => [[1], [2], [3], [4]]},
        {:ok, %{"o" => [[1, "any"], [2, "even"], [3, "none"], [4, "none"]]}},
        demand: %{"half" => {"asked", ["x"]}},
        prefer: %{"half" => ["x"]},
        tiers: %{"half" => [0, 1]}
      ),
      c(
        "a demand that names no relation of its relation's scope is refused",
        ~w[demand.refused],
        [:demand],
        @numbers <>
          """
          .decl o(x: number)
          .output o
          o(x) :- n(x).
          """,
        %{"n" => [[1]]},
        {:rejected, "H0101"},
        demand: %{"o" => {"asked", ["x"]}}
      ),
      c(
        "a demanded relation that is read and that nothing asks for is refused",
        ~w[demand.ordinary],
        [:demand],
        @numbers <>
          """
          .decl asked(x: number)
          .decl o(x: number)
          o(x) :- n(x).
          .decl p(x: number)
          .output p
          p(x) :- n(x), o(x).
          """,
        %{"n" => [[1]]},
        {:rejected, "H1001"},
        demand: %{"o" => {"asked", ["x"]}}
      ),
      c(
        "a demanded input is refused",
        ~w[demand.refused],
        [:demand],
        @numbers <>
          """
          .decl asked(x: number)
          asked(1).
          .decl o(x: number)
          .output o
          o(x) :- n(x).
          """,
        %{"n" => [[1]]},
        {:rejected, "H1003"},
        demand: %{"n" => {"asked", ["x"]}}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Floats
  # ---------------------------------------------------------------------------

  defp floats do
    hash = &Herbrand.Values.hash/1

    [
      c(
        "a float has one zero and one NaN, which is equal to itself and after every other float",
        ~w[float.values float.order],
        [:floats, :min, :max, :count],
        @floats <>
          """
          .decl g(y: f64) mutable
          .input g
          .decl same(x: f64, y: f64)
          .output same
          same(x, y) :- f(x), g(y), x = y.
          .decl after(x: f64)
          .output after
          after(x) :- f(x), x > 1000000.0.
          .decl least(m: f64)
          .output least
          least(m) :- m = min x : { f(x) }.
          .decl greatest(m: f64)
          .output greatest
          greatest(m) :- m = max x : { f(x) }.
          .decl distinct(n: number)
          .output distinct
          distinct(n) :- n = count : { f(x) }.
          """,
        %{
          "f" => [[0.0], [-0.0], [:nan], [:infinity], [:neg_infinity], [1.5]],
          "g" => [[-0.0], [:nan], [1.5], [2.5]]
        },
        {:ok,
         %{
           "same" => rows([[0.0, 0.0], [:nan, :nan], [1.5, 1.5]]),
           "after" => rows([[:infinity], [:nan]]),
           "least" => [[:neg_infinity]],
           "greatest" => [[:nan]],
           "distinct" => [[5]]
         }}
      ),
      c(
        "float arithmetic is IEEE 754's and has a value everywhere, by zero and past the greatest float too",
        ~w[float.arithmetic],
        [:floats, :arithmetic],
        """
        .decl p(x: f64, y: f64) mutable
        .input p
        .decl o(x: f64, y: f64, added: f64, less: f64, times: f64, over: f64, left: f64)
        .output o
        o(x, y, x + y, x - y, x * y, x / y, x % y) :- p(x, y).
        """,
        %{
          "p" => [
            [0.1, 0.2],
            [-3.5, 2.0],
            [1.0, 0.0],
            [-1.0, -0.0],
            [0.0, 0.0],
            [1.0e308, 1.0e308],
            [:infinity, :infinity],
            [:neg_infinity, 3.0]
          ]
        },
        {:ok,
         %{
           "o" =>
             rows([
               [0.1, 0.2, 0.30000000000000004, -0.1, 0.020000000000000004, 0.5, 0.1],
               [-3.5, 2.0, -1.5, -5.5, -7.0, -1.75, -1.5],
               [1.0, 0.0, 1.0, 1.0, 0.0, :infinity, :nan],
               [-1.0, 0.0, -1.0, -1.0, 0.0, :neg_infinity, :nan],
               [0.0, 0.0, 0.0, 0.0, 0.0, :nan, :nan],
               [1.0e308, 1.0e308, :infinity, 0.0, :infinity, 1.0, 0.0],
               [:infinity, :infinity, :infinity, :nan, :infinity, :nan, :nan],
               [
                 :neg_infinity,
                 3.0,
                 :neg_infinity,
                 :neg_infinity,
                 :neg_infinity,
                 :neg_infinity,
                 :nan
               ]
             ])
         }}
      ),
      c(
        "a float constant is the nearest float of its type, and to_string the shortest decimal that reads back",
        ~w[float.constant float.to-string],
        [:floats, :strings],
        @floats <>
          """
          .decl g(x: f32) mutable
          .input g
          .decl narrow(x: f32, s: symbol)
          .output narrow
          narrow(0.1, to_string(x)) :- g(x).
          .decl wide(x: f64, s: symbol)
          .output wide
          wide(0.1, to_string(x)) :- f(x).
          .decl sums(s: symbol)
          .output sums
          sums(to_string(x + 0.1)) :- g(x).
          """,
        %{
          "g" => [[0.1], [16_777_216.0], [1.5]],
          "f" => [[0.1], [1.0e21], [1.0e-7], [100.0], [:nan], [:neg_infinity], [-0.0]]
        },
        {:ok,
         %{
           # The `f32` nearest 0.1, as the `f64` of the same value.
           "narrow" =>
             rows([
               [0.10000000149011612, "0.1"],
               [0.10000000149011612, "1.5"],
               [0.10000000149011612, "16777216"]
             ]),
           "wide" =>
             rows([
               [0.1, "-inf"],
               [0.1, "0"],
               [0.1, "0.0000001"],
               [0.1, "0.1"],
               [0.1, "100"],
               [0.1, "1000000000000000000000"],
               [0.1, "NaN"]
             ]),
           "sums" => [["0.2"], ["1.6"], ["16777216"]]
         }}
      ),
      c(
        "a float and an integer do not mix in arithmetic",
        ~w[float.mixed],
        [:floats],
        @floats <>
          """
          .decl o(x: f64)
          .output o
          o(x + 1) :- f(x).
          """,
        %{"f" => [[1.5]]},
        {:rejected, "H0407"}
      ),
      c(
        "a float is negated as a float, and a whole number as a whole number",
        ~w[float.mixed],
        [:floats],
        @floats <>
          """
          .decl n(x: number) mutable
          .input n
          .decl o(x: f64)
          .output o
          o(0 - x) :- f(x).
          .decl p(x: number)
          .output p
          p(0 - x) :- n(x).
          """,
        %{"f" => [[1.5], [-0.25]], "n" => [[2], [-3]]},
        {:ok, %{"o" => rows([[-1.5], [0.25]]), "p" => [[-2], [3]]}}
      ),
      c(
        "count, min and max range over floats, and a lattice column keeps the least or the greatest",
        ~w[float.aggregate lattice.keeps],
        [:floats, :aggregate, :count, :min, :max, :lattice],
        """
        .decl w(k: symbol, v: f64) mutable
        .input w
        .decl o(k: symbol, least: f64, greatest: f64, n: number)
        .output o
        o(k, a, b, n) :- w(k, _), a = min v1 : { w(k, v1) }, b = max v2 : { w(k, v2) }, n = count : { w(k, v3) }.
        .decl low(k: symbol, v: min<f64>)
        .output low
        low(k, v) :- w(k, v).
        .decl high(k: symbol, v: max<f64>)
        .output high
        high(k, v) :- w(k, v).
        """,
        %{
          "w" => [
            ["a", 1.5],
            ["a", -2.25],
            ["a", :nan],
            ["b", 0.0],
            ["b", -0.0],
            ["c", :neg_infinity],
            ["c", :infinity]
          ]
        },
        {:ok,
         %{
           "o" => [
             ["a", -2.25, :nan, 3],
             ["b", 0.0, 0.0, 1],
             ["c", :neg_infinity, :infinity, 2]
           ],
           "low" => [["a", -2.25], ["b", 0.0], ["c", :neg_infinity]],
           "high" => [["a", :nan], ["b", 0.0], ["c", :infinity]]
         }}
      ),
      c(
        "a float hashes by the bits of its f64, the two zeros alike",
        ~w[hash.id float.values],
        [:floats, :hash],
        @floats <>
          """
          .decl id(x: f64, h: uint64)
          .output id
          id(x, hash(x)) :- f(x).
          .decl pair(h: uint64)
          .output pair
          pair(hash(x, "a", 1)) :- f(x), x = 1.5.
          """,
        %{"f" => [[1.5], [-0.0], [:nan]]},
        {:ok,
         %{
           # The first eight bytes of SHA-256 of `f` and the float's bits,
           # computed apart from either engine.
           "id" =>
             rows([
               [1.5, 12_208_416_065_220_454_938],
               [0.0, 17_750_292_844_848_381_631],
               [:nan, 5_579_005_026_967_167_517]
             ]),
           "pair" => [[hash.([1.5, "a", 1])]]
         }}
      ),
      c(
        "a sum of floats is of its type, 0 of no match, and an infinity or the NaN where its targets are",
        ~w[float.sum aggregate.empty],
        [:floats, :aggregate, :sum],
        """
        .decl w(k: symbol, v: f64) mutable
        .input w
        .decl n(k: symbol, v: float) mutable
        .input n
        .decl total(k: symbol, t: f64)
        .output total
        total(k, t) :- w(k, _), t = sum v : { w(k, v) }.
        .decl narrow(k: symbol, t: float)
        .output narrow
        narrow(k, t) :- n(k, _), t = sum v : { n(k, v) }.
        .decl scaled(k: symbol, t: f64)
        .output scaled
        scaled(k, t) :- w(k, _), t = sum v * 2.0 : { w(k, v), v < 100.0 }.
        .decl none(t: f64)
        .output none
        none(t) :- t = sum v : { w("nobody", v) }.
        """,
        %{
          "w" => [
            ["a", 0.5],
            ["a", 0.25],
            ["a", 1.5],
            ["b", -2.5],
            ["c", 1.0],
            ["c", :infinity],
            ["d", :infinity],
            ["d", :neg_infinity],
            ["e", :nan],
            ["e", 1.0],
            ["f", 1.0e308],
            ["f", 1.5e308]
          ],
          "n" => [["a", 0.5], ["a", 0.25], ["b", 3.0e38], ["b", 2.0e38]]
        },
        {:ok,
         %{
           "total" =>
             rows([
               ["a", 2.25],
               ["b", -2.5],
               ["c", :infinity],
               ["d", :nan],
               ["e", :nan],
               ["f", :infinity]
             ]),
           "narrow" => rows([["a", 0.75], ["b", :infinity]]),
           "scaled" =>
             rows([
               ["a", 4.5],
               ["b", -5.0],
               ["c", 2.0],
               ["d", :neg_infinity],
               ["e", 2.0],
               ["f", 0.0]
             ]),
           "none" => [[0.0]]
         }}
      ),
      c(
        "a sum of floats is exact and rounded once, whatever the order of its targets",
        ~w[float.sum],
        [:floats, :aggregate, :sum],
        """
        .decl w(k: symbol, v: f64) mutable
        .input w
        .decl total(k: symbol, t: f64)
        .output total
        total(k, t) :- w(k, _), t = sum v : { w(k, v) }.
        """,
        %{
          "w" => [
            ["tenths", 0.1],
            ["tenths", 0.2],
            ["tenths", 0.3],
            ["lost", 1.0e16],
            ["lost", 1.0],
            ["lost", -1.0e16],
            ["back", 1.5e308],
            ["back", 1.0e308],
            ["back", -1.5e308]
          ]
        },
        {:ok, %{"total" => rows([["tenths", 0.6], ["lost", 1.0], ["back", 1.0e308]])}}
      ),
      c(
        "a mean is the float nearest its targets' sum over their count, whatever number they are",
        ~w[aggregate.mean],
        [:floats, :aggregate],
        """
        .decl n(k: symbol, v: number) mutable
        .input n
        .decl w(k: symbol, v: f64) mutable
        .input w
        .decl avg(k: symbol, m: f64)
        .output avg
        avg(k, m) :- n(k, _), m = mean v : { n(k, v) }.
        .decl narrow(k: symbol, m: float)
        .output narrow
        narrow(k, m) :- n(k, _), m = mean v : { n(k, v) }.
        .decl of_floats(k: symbol, m: f64)
        .output of_floats
        of_floats(k, m) :- w(k, _), m = mean v : { w(k, v) }.
        .decl none(m: f64)
        .output none
        none(m) :- m = mean v : { n("nobody", v) }.
        """,
        %{
          "n" => [["a", 1], ["a", 2], ["b", 1], ["b", 2], ["b", 7], ["c", -3]],
          "w" => [["a", 0.5], ["a", 1.5], ["b", 2.25], ["c", 1.0], ["c", :infinity]]
        },
        {:ok,
         %{
           "avg" => rows([["a", 1.5], ["b", 3.3333333333333335], ["c", -3.0]]),
           "narrow" => rows([["a", 1.5], ["b", 3.3333332538604736], ["c", -3.0]]),
           "of_floats" => rows([["a", 1.0], ["b", 2.25], ["c", :infinity]]),
           "none" => []
         }}
      ),
      c(
        "a mean is of the width of what it is compared with, and an f64 where nothing says",
        ~w[aggregate.mean],
        [:floats, :aggregate, :strings],
        """
        .decl n(k: symbol, v: number) mutable
        .input n
        .decl lim(k: symbol, x: float) mutable
        .input lim
        .decl above(k: symbol)
        .output above
        above(k) :- lim(k, x), m = mean v : { n(k, v) }, m > x.
        .decl shown(k: symbol, t: symbol)
        .output shown
        shown(k, to_string(m)) :- lim(k, _), m = mean v : { n(k, v) }.
        """,
        %{
          "n" => [["a", 1], ["a", 2], ["b", -1], ["b", 0], ["b", 2]],
          "lim" => [["a", 1.25], ["b", 0.5], ["c", 0.0]]
        },
        # A third is written by sixteen digits as an `f64`, and by eight
        # as an `f32`.
        {:ok, %{"above" => [["a"]], "shown" => [["a", "1.5"], ["b", "0.3333333333333333"]]}}
      ),
      c(
        "a float power is C's pow with one zero, and has a value everywhere",
        ~w[float.power],
        [:floats, :arithmetic],
        """
        .decl p(x: f64, y: f64) mutable
        .input p
        .decl o(x: f64, y: f64, power: f64)
        .output o
        o(x, y, x ^ y) :- p(x, y).
        .decl q(x: float, power: float)
        .output q
        q(x, x ^ 2.0) :- p(_, y), x = 1.5, y = 10.0.
        """,
        %{
          "p" => [
            [2.0, 10.0],
            [9.0, 0.5],
            [-2.0, 3.0],
            [-8.0, 1.5],
            [0.0, -1.0],
            [0.0, 0.0],
            [:nan, 0.0],
            [1.0, :nan],
            [2.0, :nan],
            [2.0, :infinity],
            [0.5, :infinity],
            [-1.0, :neg_infinity],
            [:neg_infinity, 3.0],
            [:infinity, -1.0],
            [10.0, 400.0],
            [-10.0, 401.0]
          ]
        },
        {:ok,
         %{
           "o" =>
             rows([
               [2.0, 10.0, 1024.0],
               [9.0, 0.5, 3.0],
               [-2.0, 3.0, -8.0],
               [-8.0, 1.5, :nan],
               [0.0, -1.0, :infinity],
               [0.0, 0.0, 1.0],
               [:nan, 0.0, 1.0],
               [1.0, :nan, 1.0],
               [2.0, :nan, :nan],
               [2.0, :infinity, :infinity],
               [0.5, :infinity, 0.0],
               [-1.0, :neg_infinity, 1.0],
               [:neg_infinity, 3.0, :neg_infinity],
               [:infinity, -1.0, 0.0],
               [10.0, 400.0, :infinity],
               [-10.0, 401.0, :neg_infinity]
             ]),
           "q" => [[1.5, 2.25]]
         }}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Numbers of two types
  # ---------------------------------------------------------------------------

  defp conversions do
    [
      c(
        "to_float is the nearest f64 to a number, and to the decimal a string spells",
        ~w[convert.to-float partial.to-float],
        [:conversions, :floats, :integer_types, :partial],
        """
        .decl i(n: number, big: int64) mutable
        .input i
        .decl s(x: symbol) mutable
        .input s
        .decl num(n: number, x: f64, half: f64, y: f64)
        .output num
        num(n, to_float(n), to_float(n) / 2.0, to_float(big)) :- i(n, big).
        .decl text(x: symbol, v: f64)
        .output text
        text(x, to_float(x)) :- s(x).
        """,
        %{
          "i" => [
            [3, 9_007_199_254_740_993],
            [-7, -9_007_199_254_740_995],
            [0, 9_223_372_036_854_775_807]
          ],
          "s" =>
            Enum.map(
              ~w[3 -0.5 3.4e38 1E-3 007.50 1e-400 1.8e308 .5 5. inf NaN 0x10 one] ++ [" 1"],
              &[&1]
            )
        },
        {:ok,
         %{
           "num" => [
             [-7, -7.0, -3.5, -9_007_199_254_740_996.0],
             [0, 0.0, 0.0, 9_223_372_036_854_775_808.0],
             [3, 3.0, 1.5, 9_007_199_254_740_992.0]
           ],
           "text" => [
             ["-0.5", -0.5],
             ["007.50", 7.5],
             ["1E-3", 0.001],
             ["1e-400", 0.0],
             ["3", 3.0],
             ["3.4e38", 3.4e38]
           ]
         }}
      ),
      c(
        "ftoi drops a float's fraction, and has no value where no int32 is left",
        ~w[convert.ftoi partial.ftoi],
        [:conversions, :floats, :partial],
        @floats <>
          """
          .decl whole(x: f64, n: number)
          .output whole
          whole(x, ftoi(x)) :- f(x).
          .decl is_whole(x: f64)
          .output is_whole
          is_whole(x) :- f(x), to_float(ftoi(x)) = x.
          """,
        %{
          "f" => [
            [1.75],
            [-1.75],
            [2_147_483_647.5],
            [2_147_483_648.0],
            [-2_147_483_648.5],
            [:nan],
            [:infinity],
            [4.0],
            [-0.0]
          ]
        },
        {:ok,
         %{
           "whole" => [
             [-2_147_483_648.5, -2_147_483_648],
             [-1.75, -1],
             [0.0, 0],
             [1.75, 1],
             [4.0, 4],
             [2_147_483_647.5, 2_147_483_647]
           ],
           "is_whole" => [[0.0], [4.0]]
         }}
      ),
      c(
        "min and max are the least and the greatest of two values or more, of their one type",
        ~w[extremum.value],
        [:extrema, :floats, :integer_types],
        @pairs <>
          """
          .decl fp(x: f64, y: f64) mutable
          .input fp
          .decl big(b: int64) mutable
          .input big
          .decl ints(x: number, y: number, lo: number, hi: number, clamped: number)
          .output ints
          ints(x, y, min(x, y), max(x, y), min(max(x, 0), 10)) :- p(x, y).
          .decl three(x: number, m: number)
          .output three
          three(x, max(x, y, 3)) :- p(x, y).
          .decl floats(x: f64, y: f64, lo: f64, hi: f64)
          .output floats
          floats(x, y, min(x, y), max(x, y)) :- fp(x, y).
          .decl wide(m: int64)
          .output wide
          wide(max(b, 1)) :- big(b).
          """,
        %{
          "p" => [[3, 9], [7, 7], [-5, 2], [12, -1]],
          "fp" => [[1.5, -2.25], [:nan, :infinity], [:neg_infinity, 0.5], [-0.0, 0.0]],
          "big" => [[-4], [9_000_000_000]]
        },
        {:ok,
         %{
           "ints" => [[-5, 2, -5, 2, 0], [3, 9, 3, 9, 3], [7, 7, 7, 7, 7], [12, -1, -1, 12, 10]],
           "three" => [[-5, 3], [3, 9], [7, 7], [12, 12]],
           "floats" =>
             rows([
               [1.5, -2.25, -2.25, 1.5],
               [:nan, :infinity, :infinity, :nan],
               [:neg_infinity, 0.5, :neg_infinity, 0.5],
               [0.0, 0.0, 0.0, 0.0]
             ]),
           "wide" => [[1], [9_000_000_000]]
         }}
      ),
      c(
        "two integer types meet at the type that holds both, each operator its own two",
        ~w[integer.widening integer.overflow],
        [:arithmetic, :conversions, :extrema, :head_expression, :integer_types, :overflow, :sum],
        """
        .decl q(i: symbol, n: number, p: int64) mutable
        .input q
        .decl s(i: symbol, t: int8, u: uint32) mutable
        .input s
        .decl cost(i: symbol, c: int64)
        .output cost
        cost(i, 1000 * n * p) :- q(i, n, p).
        .decl early(i: symbol, c: int64)
        .output early
        early(i, 1000 * as(n, int64) * p) :- q(i, n, p).
        .decl held(i: symbol, n: int64)
        .output held
        held(i, n) :- q(i, n, _).
        .decl less(i: symbol)
        .output less
        less(i) :- q(i, n, p), n < p.
        .decl signs(i: symbol, m: int64, d: int64)
        .output signs
        signs(i, min(t, u), t - u) :- s(i, t, u).
        .decl same(i: symbol)
        .output same
        same(i) :- q(i, n, p), s(i, t, _), n = p, t <= n.
        .decl grown(i: symbol, x: int64)
        .output grown
        grown(i, x) :- q(i, n, _), s(i, t, _), x = n + t.
        .decl total(i: symbol, x: int64)
        .output total
        total(i, x) :- q(i, _, _), x = sum n : { q(i, n, _) }.
        """,
        %{
          "q" => [
            ["a", 3, 5_000_000_000],
            ["b", 3_000_000, 7],
            ["c", -4, -4],
            ["d", 2_147_483_647, 2_147_483_647],
            ["d", 1, 9]
          ],
          "s" => [["a", -128, 4_294_967_295], ["c", 127, 0], ["d", 1, 1]]
        },
        {:ok,
         %{
           # `1000 * n` is of `number`s, and leaves a `number` for `b` and `d`.
           "cost" => [["a", 15_000_000_000_000], ["c", 16_000], ["d", 9000]],
           "early" =>
             rows([["a", 15_000_000_000_000], ["b", 21_000_000_000], ["c", 16_000], ["d", 9000]]),
           "held" =>
             rows([["a", 3], ["b", 3_000_000], ["c", -4], ["d", 1], ["d", 2_147_483_647]]),
           "less" => [["a"], ["d"]],
           # An `int8` and a `uint32` meet at `int64`.
           "signs" => [["a", -128, -4_294_967_423], ["c", 0, 127], ["d", 1, 0]],
           "same" => [["d"]],
           # `n + t` is of `number`s, and leaves a `number` for `d`'s greatest.
           "grown" => [["a", -125], ["c", 123], ["d", 2]],
           # A sum is held to its targets' type before it meets the column's.
           "total" => [["a", 3], ["b", 3_000_000], ["c", -4]]
         }}
      ),
      c(
        "a conversion to an integer type is the same number, where the type holds it",
        ~w[convert.to-integer partial.to-integer],
        [:conversions, :integer_types, :partial],
        """
        .decl n(i: symbol, big: int64, small: int8, u: uint64) mutable
        .input n
        .decl narrowed(i: symbol, v: int8)
        .output narrowed
        narrowed(i, to_int8(big)) :- n(i, big, _, _).
        .decl unsigned(i: symbol, v: uint32)
        .output unsigned
        unsigned(i, to_uint32(big)) :- n(i, big, _, _).
        .decl signed(i: symbol, v: int64)
        .output signed
        signed(i, to_int64(u)) :- n(i, _, _, u).
        .decl widened(i: symbol, v: int64)
        .output widened
        widened(i, to_int64(small)) :- n(i, _, small, _).
        .decl fits(i: symbol)
        .output fits
        fits(i) :- n(i, big, _, _), to_int8(big) < 100.
        .decl mixed(i: symbol, v: uint64)
        .output mixed
        mixed(i, to_uint64(big) + u) :- n(i, big, _, u).
        .decl never(i: symbol, v: int8)
        .output never
        never(i, to_int8(300)) :- n(i, _, _, _).
        """,
        %{
          "n" => [
            ["a", 127, -128, 0],
            ["b", 128, 127, 18_446_744_073_709_551_615],
            ["c", -1, -1, 9_223_372_036_854_775_807],
            ["d", 4_294_967_295, 0, 9_223_372_036_854_775_808],
            ["e", -129, 5, 1]
          ]
        },
        {:ok,
         %{
           "narrowed" => [["a", 127], ["c", -1]],
           "unsigned" => [["a", 127], ["b", 128], ["d", 4_294_967_295]],
           "signed" => [["a", 0], ["c", 9_223_372_036_854_775_807], ["e", 1]],
           "widened" => [["a", -128], ["b", 127], ["c", -1], ["d", 0], ["e", 5]],
           "fits" => [["c"]],
           "mixed" => [["a", 127], ["d", 9_223_372_041_149_743_103]],
           "never" => []
         }}
      ),
      c(
        "an inline test of two integer types is read, and negated, at the type they meet at",
        ~w[integer.widening inline.negated],
        [:inline, :integer_types, :negation],
        """
        .decl w(i: symbol, n: number, p: int64) mutable
        .input w
        .decl below(n: number, p: int64)
        below(n, p) :- n < p.
        .decl under(i: symbol)
        .output under
        under(i) :- w(i, n, p), below(n, p).
        .decl over(i: symbol)
        .output over
        over(i) :- w(i, n, p), !below(n, p).
        """,
        %{"w" => [["a", 1, 5_000_000_000], ["b", 5, 5], ["c", 9, -9_000_000_000]]},
        {:ok, %{"under" => [["a"]], "over" => [["b"], ["c"]]}},
        inline: ["below"]
      ),
      c(
        "a demanded relation's key of a wider type is asked for by a narrower value cast to it",
        ~w[integer.widening demand.value],
        [:demand, :head_expression, :integer_types],
        @numbers <>
          """
          .decl want(k: int64) mutable
          .input want
          .decl asked(k: int64)
          asked(k) :- want(k).
          .decl wide(k: int64, y: int64)
          .output wide
          wide(as(x, int64), x * 2) :- n(x).
          """,
        %{"n" => [[1], [2], [3]], "want" => [[2], [5_000_000_000]]},
        {:ok, %{"wide" => [[2, 4]]}},
        demand: %{"wide" => {"asked", ["k"]}}
      ),
      c(
        "a lattice over strings keeps the least and the greatest by their bytes, past ASCII too",
        ~w[lattice.keeps string.order],
        [:lattice, :strings],
        @graph <>
          """
          .decl first(x: symbol, y: min<symbol>)
          .output first
          first(x, y) :- edge(x, y).
          .decl last(x: symbol, y: max<symbol>)
          .output last
          last(x, y) :- edge(x, y).
          """,
        %{
          "edge" => [
            ["u", "é"],
            ["u", "z"],
            ["u", "€"],
            ["u", "Z"],
            ["u", "𝄞"],
            ["v", "ab"],
            ["v", "a"],
            ["v", ""]
          ]
        },
        {:ok, %{"first" => [["u", "Z"], ["v", ""]], "last" => [["u", "𝄞"], ["v", "ab"]]}}
      ),
      c(
        "a record's component and a value of another integer type meet as two values do",
        ~w[integer.widening convert.to-integer],
        [:conversions, :integer_types, :tuple],
        """
        .type pair = (a: number, b: int64)
        .decl w(i: symbol, n: number, p: int64) mutable
        .input w
        .decl made(i: symbol, t: pair)
        made(i, (n, n)) :- w(i, n, _).
        .decl equal(i: symbol)
        .output equal
        equal(i) :- made(i, t), w(i, n, p), t = (n, p).
        .decl narrow(i: symbol)
        .output narrow
        narrow(i) :- made(i, t), w(i, _, p), t = (p, p).
        .decl apart(i: symbol, b: int64)
        .output apart
        apart(i, a + b) :- made(i, t), t = (a, b).
        """,
        %{
          "w" => [["a", 1, 5_000_000_000], ["b", 5, 5], ["c", 9, -9_000_000_000], ["d", 7, 7]]
        },
        {:ok,
         %{
           "equal" => [["b"], ["d"]],
           # No `number` is 5,000,000,000, so no record's first component is.
           "narrow" => [["b"], ["d"]],
           "apart" => [["a", 2], ["b", 10], ["c", 18], ["d", 14]]
         }}
      )
    ]
  end
end
