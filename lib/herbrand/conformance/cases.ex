defmodule Herbrand.Conformance.Cases do
  @moduledoc false

  # The hand-written cases of the conformance suite
  # (`Herbrand.Conformance`): programs with the answers
  # `docs/herbrand/semantics.md` gives them, each written against the
  # sentences of the semantics it names.
  #
  # The cases are data, grouped here as the document is. A program is
  # FlowLog text, which is the one written form every engine's tooling
  # reads, and `Herbrand.Conformance.program/1` parses it. FlowLog's text
  # spells no witness column and no preference, so a case that uses one
  # says it beside its text (`marks:`), and the marks are put on the
  # parsed program.
  #
  # Where FlowLog's generic engine is known to answer otherwise than the
  # semantics, the case says so (`flowlog:`): what it answers, and why.
  # That is a pin on the engine (`t:Herbrand.Conformance.Case.pin/0`), not
  # a case left out.

  alias Herbrand.Conformance.Case

  @graph """
  .decl edge(x: symbol, y: symbol) mutable
  .input edge
  """

  @weights """
  .decl w(x: symbol, v: number) mutable
  .input w
  """

  @numbers """
  .decl n(x: number) mutable
  .input n
  """

  @strings """
  .decl s(x: symbol) mutable
  .input s
  """

  # A case. `marks:` is what the program says beyond its text.
  defp c(name, rules, features, program, inputs, expect, opts \\ []) do
    %Case{
      name: name,
      rules: rules,
      features: features,
      program: program,
      inputs: inputs,
      expect: expect,
      marks: Keyword.get(opts, :marks, [])
    }
  end

  @doc "Every case, in the order of the semantics."
  @spec all() :: [Case.t()]
  def all do
    model() ++
      negation() ++
      shapes() ++
      comparisons() ++
      aggregates() ++
      partial() ++
      width() ++
      strings() ++
      lattices() ++
      witnesses() ++
      preference() ++
      limits() ++
      components() ++
      inputs() ++
      hashes() ++
      Herbrand.Conformance.Values.all() ++
      Herbrand.Conformance.Bounds.all() ++
      Herbrand.Conformance.Dialect.all()
  end

  # ---------------------------------------------------------------------------
  # Hash
  # ---------------------------------------------------------------------------

  defp hashes do
    hash = &Herbrand.Values.hash/1

    [
      c(
        "hash128 is the same 128-bit id in every engine, an id among its values is hashed as " <>
          "one, and an id's low bits are written and read",
        ~w[hash.id128],
        [:hash, :strings, :integer_types],
        @strings <>
          """
          .decl known(id: id128)
          .output known
          known(id) :- s("ctx"), id = hash128("Called", 7, "ctx").
          .decl nested(x: symbol, id: id128)
          .output nested
          nested(x, id) :- s(x), id = hash128("outer", hash128("inner", x), 2).
          .decl tagged(x: symbol, id: id128, low: uint64)
          .output tagged
          tagged(x, t, id_low(t) band 255) :- s(x), n = strlen(x), t = id_with(hash128(x), 8, n).
          .decl spelled(x: symbol)
          .output spelled
          spelled(x) :- s(x), hash128("Called", 7, x) = 101224973186809550226407530676825973053.
          .decl apart(x: symbol, y: symbol)
          .output apart
          apart(x, y) :- s(x), s(y), hash128(x) != hash128(y).
          .decl whole(x: symbol)
          .output whole
          whole(x) :- s(x), t = hash128(x), id_with(t, 0, 255) = t, id_low(id_with(t, 64, 7)) = 7.
          """,
        %{"s" => [["ctx"], ["é"], [""]]},
        {:ok,
         %{
           "known" => [[101_224_973_186_809_550_226_407_530_676_825_973_053]],
           "nested" =>
             Enum.sort(
               for x <- ["ctx", "é", ""] do
                 inner = Herbrand.Values.hash128(["inner", x])
                 [x, Herbrand.Values.hash128(["outer", {:id, inner}, 2])]
               end
             ),
           "tagged" =>
             Enum.sort(
               for {x, n} <- [{"ctx", 3}, {"é", 1}, {"", 0}] do
                 [x, Herbrand.Values.id_with(Herbrand.Values.hash128([x]), 8, n), n]
               end
             ),
           "spelled" => [["ctx"]],
           "apart" =>
             Enum.sort(for x <- ["ctx", "é", ""], y <- ["ctx", "é", ""], x != y, do: [x, y]),
           "whole" => [[""], ["ctx"], ["é"]]
         }}
      ),
      c(
        "hash is the same id in every engine, for strings, numbers of any width and booleans",
        ~w[hash.id],
        [:hash, :strings, :integer_types],
        @strings <>
          """
          .decl known(id: uint64)
          .output known
          known(id) :- s("ctx"), id = hash("Called", 7, "ctx").
          .decl mixed(x: symbol, id: uint64)
          .output mixed
          mixed(x, id) :- s(x), n = strlen(x), id = hash(x, n, 0 - n, True, False).
          .decl wide(x: symbol, id: uint64)
          .output wide
          wide(x, id) :- s(x), id = hash(as(18446744073709551615, uint64), as(-9223372036854775808, int64), x).
          .decl nested(x: symbol, id: uint64)
          .output nested
          nested(x, id) :- s(x), id = hash(hash(x), "").
          .decl small(a: int8, b: uint8, c: int16, d: uint16, e: uint32) mutable
          .input small
          .decl narrow(a: int8, id: uint64)
          .output narrow
          narrow(a, id) :- small(a, b, c, d, e), id = hash(a, b, c, d, e).
          """,
        %{
          "s" => [["ctx"], ["é"], [""]],
          "small" => [[-128, 255, -32_768, 65_535, 4_294_967_295], [1, 1, 1, 1, 1]]
        },
        {:ok,
         %{
           "known" => [[5_487_416_791_946_292_471]],
           "mixed" =>
             Enum.sort(
               for {x, n} <- [{"ctx", 3}, {"é", 1}, {"", 0}],
                   do: [x, hash.([x, n, -n, true, false])]
             ),
           "wide" =>
             Enum.sort(
               for x <- ["ctx", "é", ""],
                   do: [x, hash.([18_446_744_073_709_551_615, -9_223_372_036_854_775_808, x])]
             ),
           "nested" => Enum.sort(for x <- ["ctx", "é", ""], do: [x, hash.([hash.([x]), ""])]),
           # A number hashes by its value, whatever the width of its column.
           "narrow" => [
             [-128, hash.([-128, 255, -32_768, 65_535, 4_294_967_295])],
             [1, hash.([1, 1, 1, 1, 1])]
           ]
         }}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # The least model
  # ---------------------------------------------------------------------------

  defp model do
    [
      c(
        "a recursive rule derives to its fixpoint, round a cycle",
        ~w[model.rounds model.least],
        [:recursion],
        @graph <>
          """
          .decl reach(x: symbol, y: symbol)
          .output reach
          reach(x, y) :- edge(x, y).
          reach(x, z) :- reach(x, y), edge(y, z).
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["c", "a"], ["c", "d"]]},
        {:ok,
         %{
           "reach" => for(x <- ~w[a b c], y <- ~w[a b c d], do: [x, y])
         }}
      ),
      c(
        "relations that derive each other are solved together",
        ~w[model.strata],
        [:recursion],
        """
        .decl succ(x: number, y: number) mutable
        .input succ
        .decl even(x: number)
        .decl odd(x: number)
        .output even
        .output odd
        even(0) :- succ(0, _).
        odd(y) :- even(x), succ(x, y).
        even(y) :- odd(x), succ(x, y).
        """,
        %{"succ" => for(i <- 0..4, do: [i, i + 1])},
        {:ok, %{"even" => [[0], [2], [4]], "odd" => [[1], [3], [5]]}}
      ),
      c(
        "a relation holds its inputs, its facts and what its rules derive, each row once",
        ~w[model.holds value.set],
        [:facts, :derives_input],
        @graph <>
          """
          edge("x", "y").
          edge("a", "b").
          edge(y, x) :- edge(x, y).
          .decl out(x: symbol, y: symbol)
          .output out
          out(x, y) :- edge(x, y).
          out(x, y) :- edge(y, x).
          """,
        %{"edge" => [["a", "b"]]},
        {:ok, %{"out" => [["a", "b"], ["b", "a"], ["x", "y"], ["y", "x"]]}}
      ),
      c(
        "a relation nothing derives is empty, and so is what reads it",
        ~w[model.least],
        [],
        @graph <>
          """
          .decl never(x: symbol)
          .decl out(x: symbol)
          .output out
          out(x) :- edge(x, _), never(x).
          """,
        %{"edge" => [["a", "b"]]},
        {:ok, %{"out" => []}}
      ),
      c(
        "a constant in an atom selects, and a variable written twice must agree",
        ~w[rule.atom],
        [],
        @graph <>
          """
          .decl to_b(x: symbol)
          .output to_b
          to_b(x) :- edge(x, "b").
          .decl looped(x: symbol)
          .output looped
          looped(x) :- edge(x, x).
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["c", "c"]]},
        {:ok, %{"to_b" => [["a"]], "looped" => [["c"]]}}
      ),
      c(
        "names match without regard to case",
        ~w[names.case],
        [:recursion],
        """
        .decl Edge(x: symbol, y: symbol) mutable
        .input edge
        .decl reach(x: symbol, y: symbol)
        .output REACH
        Reach(x, y) :- EDGE(x, y).
        reach(x, z) :- reach(x, y), edge(y, z).
        """,
        %{"edge" => [["a", "b"], ["b", "c"]]},
        {:ok, %{"reach" => [["a", "b"], ["a", "c"], ["b", "c"]]}}
      ),
      c(
        "a fact holds negative numbers and any text",
        ~w[model.holds],
        [:facts],
        @graph <>
          """
          .decl f(x: symbol, n: number)
          .output f
          f("a b\\t\\"c\\"", -2).
          f("é", 0).
          f(x, 9) :- edge(x, _).
          """,
        %{"edge" => [["a", "b"]]},
        {:ok, %{"f" => [["a", 9], ["a b\t\"c\"", -2], ["é", 0]]}}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Negation and stratification
  # ---------------------------------------------------------------------------

  defp negation do
    [
      c(
        "a negated atom holds where the relation has no such row",
        ~w[negation.absent],
        [:negation],
        @graph <>
          """
          .decl root(x: symbol)
          .output root
          root(x) :- edge(x, _), !edge(_, x).
          .decl not_to_b(x: symbol)
          .output not_to_b
          not_to_b(x) :- edge(x, _), !edge(x, "b").
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["d", "a"], ["a", "c"]]},
        {:ok, %{"root" => [["d"]], "not_to_b" => [["b"], ["d"]]}}
      ),
      c(
        "two strata that join a relation with itself each read it whole",
        ~w[negation.absent rule.atom],
        [:negation],
        """
        .decl a(x: number) mutable
        .input a
        .decl b(x: number, y: symbol) mutable
        .input b
        .decl n(x: number, y: number, z: symbol)
        n(-1, y, z) :- b(_, z), b(y, z).
        .decl out(x: number)
        .output out
        out(x) :- a(x), b(y, z), b(_, z), !n(x, y, z).
        """,
        %{"a" => [[-1], [0], [7]], "b" => [[2, "b"], [3, "c"]]},
        {:ok, %{"out" => [[0], [7]]}}
      ),
      c(
        "a negation reads the whole of a relation solved in an earlier stratum",
        ~w[negation.stratified],
        [:negation, :recursion],
        @graph <>
          """
          .decl node(x: symbol)
          node(x) :- edge(x, _).
          node(x) :- edge(_, x).
          .decl reach(x: symbol)
          reach("a") :- node("a").
          reach(y) :- reach(x), edge(x, y).
          .decl unreached(x: symbol)
          .output unreached
          unreached(x) :- node(x), !reach(x).
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["d", "a"], ["e", "d"]]},
        {:ok, %{"unreached" => [["d"], ["e"]]}}
      ),
      c(
        "a negated lattice relation is read as merged",
        ~w[negation.stratified lattice.readers],
        [:negation, :lattice],
        @weights <>
          """
          .decl lo(x: symbol, v: min<number>)
          lo(x, v) :- w(x, v).
          .decl without_three(x: symbol)
          .output without_three
          without_three(x) :- w(x, _), !lo(x, 3).
          """,
        %{"w" => [["a", 3], ["a", -1], ["b", 3], ["c", 5]]},
        {:ok, %{"without_three" => [["a"], ["c"]]}}
      ),
      c(
        "a negation inside its own recursion has no meaning",
        ~w[negation.stratified],
        [:negation, :recursion],
        @graph <>
          """
          .decl p(x: symbol)
          .output p
          p(x) :- edge(x, _), !p(x).
          """,
        %{"edge" => [["a", "b"]]},
        {:rejected, "H0701"}
      ),
      c(
        "an aggregate inside its own recursion has no meaning",
        ~w[aggregate.stratified],
        [:aggregate, :recursion],
        @graph <>
          """
          .decl p(x: symbol, n: number)
          .output p
          p(x, n) :- edge(x, _), n = count : p(x, _).
          """,
        %{"edge" => [["a", "b"]]},
        {:rejected, "H0702"}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Disjunction, several heads, head expressions, tuples
  # ---------------------------------------------------------------------------

  defp shapes do
    [
      c(
        "a disjunction is one rule for each alternative",
        ~w[rule.disjunction],
        [:disjunction, :negation],
        @graph <>
          @weights <>
          """
          .decl out(x: symbol)
          .output out
          out(x) :- edge(x, _), (w(x, 3) ; w(x, v), v > 4 ; !w(x, 5), edge(_, x)).
          """,
        %{
          "edge" => [["a", "b"], ["b", "c"], ["c", "c"], ["d", "a"]],
          "w" => [["a", 3], ["b", 0], ["c", 5], ["a", -1], ["z", 4]]
        },
        {:ok, %{"out" => [["a"], ["b"], ["c"]]}}
      ),
      c(
        "disjunctions nest, and two in one body multiply",
        ~w[rule.disjunction],
        [:disjunction],
        @graph <>
          """
          .decl out(x: symbol, y: symbol)
          .output out
          out(x, y) :- (edge(x, "b") ; (edge(x, "c") ; edge("d", x))), (edge(y, x) ; edge(x, y)).
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["d", "a"]]},
        {:ok, %{"out" => [["a", "b"], ["a", "d"], ["b", "a"], ["b", "c"]]}}
      ),
      c(
        "a rule of several heads derives each from every binding of its body",
        ~w[rule.heads],
        [:multiple_heads, :head_expression],
        @graph <>
          """
          .decl from(x: symbol)
          .decl to(y: symbol, n: number)
          .output from
          .output to
          from(x), to(y, 1 + 2 * 3 - 4) :- edge(x, y).
          """,
        %{"edge" => [["a", "b"], ["b", "c"]]},
        {:ok, %{"from" => [["a"], ["b"]], "to" => [["b", 3], ["c", 3]]}}
      ),
      c(
        "a head computes its columns, with the usual precedence",
        ~w[rule.heads integer.precedence],
        [:head_expression],
        @numbers <>
          """
          .decl out(x: number, y: number)
          .output out
          out(x, 2 + x * 3 - x / 2) :- n(x).
          .decl text(x: number, y: symbol)
          .output text
          text(x, cat("<", cat(to_string(x), ">"))) :- n(x).
          """,
        %{"n" => [[-2], [0], [3], [31]]},
        {:ok,
         %{
           "out" => [[-2, -3], [0, 2], [3, 10], [31, 80]],
           "text" => [[-2, "<-2>"], [0, "<0>"], [3, "<3>"], [31, "<31>"]]
         }}
      ),
      c(
        "an equality said twice holds as it does said once",
        ~w[rule.equality rule.comparison],
        [],
        @graph <>
          """
          .decl out(x: symbol)
          .output out
          out(x) :- edge(x, _), edge(y, _), x = y, x = y.
          .decl turned(x: symbol)
          .output turned
          turned(x) :- edge(x, _), edge(_, y), x = y, y = x.
          """,
        %{"edge" => [["a", "b"], ["b", "c"]]},
        {:ok, %{"out" => [["a"], ["b"]], "turned" => [["b"]]}}
      ),
      c(
        "a head of constants is derived once its body holds, a count nothing reads beside it",
        ~w[rule.heads aggregate.once],
        [:aggregate, :count],
        @graph <>
          """
          .decl flag(x: symbol)
          .output flag
          flag("k") :- edge("b", v), edge(_, v), n = count : edge("b", "a").
          """,
        %{"edge" => [["b", "a"], ["c", "a"]]},
        {:ok, %{"flag" => [["k"]]}}
      ),
      c(
        "two tuples taken apart into the same variables are joined on them",
        ~w[tuple.build rule.equality],
        [:tuple, :head_expression],
        """
        .type Ops = (a: number, b: number, c: number)
        .decl i(s: symbol, x: number) mutable
        .input i
        .decl p(s: symbol, o: Ops)
        .decl q(s: symbol, o: Ops)
        .decl ax(x: number, y: number)
        p(s, (x, x, x)) :- i(s, x).
        q(s, (x, x + 1, x)) :- i(s, x).
        q(s, (x, x, x)) :- i(s, x), x < 2.
        ax(x, x * 10) :- i(_, x).
        .decl out(s: symbol, o: Ops, y: number)
        out(s, (a, b, c), y) :- p(s, t), q(s, u), t = (a, b, c), u = (a, b, c), ax(b, y).
        .decl flat(s: symbol, y: number)
        .output flat
        flat(s, y) :- out(s, _, y).
        """,
        %{"i" => [["a", 1], ["b", 2]]},
        {:ok, %{"flat" => [["a", 10]]}}
      ),
      c(
        "a tuple taken apart twice gives the parts both ways agree on",
        ~w[tuple.build rule.equality],
        [:tuple, :head_expression],
        @graph <>
          """
          .type Ends = (a: symbol, b: symbol)
          .decl ends(e: Ends)
          ends((x, y)) :- edge(x, y).
          .decl out(x: symbol, y: symbol)
          .output out
          out(x, y) :- ends(e), edge(_, x), e = (x, y), e = (x, _).
          """,
        %{"edge" => [["a", "b"], ["b", "c"]]},
        {:ok, %{"out" => [["b", "c"]]}}
      ),
      c(
        "a tuple is built in a head, compared whole, and taken apart by an equality",
        ~w[tuple.build value.tuple rule.equality],
        [:tuple, :head_expression],
        """
        .type Pair = (a: symbol, n: number)
        """ <>
          @graph <>
          @weights <>
          """
          .decl p(x: symbol, t: Pair)
          p(x, (y, v)) :- edge(x, y), w(y, v).
          .decl apart(x: symbol, y: symbol, v: number)
          .output apart
          apart(x, y, v) :- p(x, t), t = (y, v).
          .decl first(x: symbol, y: symbol)
          .output first
          first(x, y) :- p(x, t), (y, _) = t.
          .decl same(x: symbol, y: symbol)
          .output same
          same(x, y) :- p(x, s), p(y, t), s = t, x != y.
          .decl with_five(x: symbol)
          .output with_five
          with_five(x) :- p(x, t), t = (_, 5).
          """,
        %{
          "edge" => [["a", "b"], ["b", "c"], ["c", "c"], ["d", "a"]],
          "w" => [["a", 3], ["b", 0], ["c", 5], ["a", -1]]
        },
        {:ok,
         %{
           "apart" => [["a", "b", 0], ["b", "c", 5], ["c", "c", 5], ["d", "a", -1], ["d", "a", 3]],
           "first" => [["a", "b"], ["b", "c"], ["c", "c"], ["d", "a"]],
           "same" => [["b", "c"], ["c", "b"]],
           "with_five" => [["b"], ["c"]]
         }}
      ),
      c(
        "a boolean is True or False, and is written true or false",
        ~w[boolean.values string.to-string],
        [:boolean],
        @weights <>
          """
          .decl big(x: symbol, t: bool)
          big(x, True) :- w(x, v), v > 2.
          big(x, False) :- w(x, v), v <= 2.
          .decl out(x: symbol, t: symbol)
          .output out
          out(x, to_string(t)) :- big(x, t).
          .decl differ(x: symbol, y: symbol)
          .output differ
          differ(x, y) :- big(x, s), big(y, t), s != t, x < y.
          .decl small(x: symbol)
          .output small
          small(x) :- big(x, False).
          """,
        %{"w" => [["a", 1], ["b", 3]]},
        {:ok,
         %{
           "out" => [["a", "false"], ["b", "true"]],
           "differ" => [["a", "b"]],
           "small" => [["a"]]
         }}
      ),
      c(
        "a subtype is its parent's values, and a cast changes no value",
        ~w[value.subtype],
        [:nominal_type],
        """
        .type Node <: symbol
        .decl edge(x: Node, y: Node) mutable
        .input edge
        .decl name(x: symbol)
        .output name
        name(as(x, symbol)) :- edge(x, _).
        .decl node(x: Node)
        .output node
        node(as(cat(x, "!"), Node)) :- name(x).
        """,
        %{"edge" => [["a", "b"]]},
        {:ok, %{"name" => [["a"]], "node" => [["a!"]]}}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Comparisons and bindings
  # ---------------------------------------------------------------------------

  defp comparisons do
    [
      c(
        "an equality gives an unbound variable its value, from either side, and tests a bound one",
        ~w[rule.equality],
        [:binding],
        @weights <>
          """
          .decl squared(x: symbol, n: number)
          .output squared
          squared(x, n) :- w(x, v), n = v * v, n > 9.
          .decl next(x: symbol, n: number)
          .output next
          next(x, n) :- w(x, v), v + 1 = n.
          .decl fixed(x: symbol)
          .output fixed
          fixed(x) :- w(x, v), v * v = v.
          """,
        %{"w" => [["a", 3], ["b", 0], ["c", 5], ["a", -1], ["z", 4], ["o", 1]]},
        {:ok,
         %{
           "squared" => [["c", 25], ["z", 16]],
           "next" => [["a", 0], ["a", 4], ["b", 1], ["c", 6], ["o", 2], ["z", 5]],
           "fixed" => [["b"], ["o"]]
         }}
      ),
      c(
        "an output whose every rule compares constants that never compare so has no rows",
        ~w[rule.comparison rule.equality],
        [:binding, :disjunction],
        @weights <>
          """
          .decl never(x: symbol)
          .output never
          never(x) :- w(x, _), 1 = 2.
          never(x) :- w(x, _), y = "a", y != "a".
          never(x) :- w(x, _), (2 * 3 != 6 ; n = 1, m = n + 1, m = 3).
          .decl some(x: symbol)
          .output some
          some(x) :- w(x, _), "a" = "b".
          some(x) :- w(x, v), v = 5, 1 < 2.
          """,
        %{"w" => [["a", 3], ["c", 5]]},
        {:ok, %{"never" => [], "some" => [["c"]]}}
      ),
      c(
        "two truth values that differ never compare equal",
        ~w[rule.comparison],
        [:boolean],
        @weights <>
          """
          .decl never(x: symbol)
          .output never
          never(x) :- w(x, _), True = False.
          .decl ever(x: symbol)
          .output ever
          ever(x) :- w(x, _).
          """,
        %{"w" => [["a", 3]]},
        {:ok, %{"never" => [], "ever" => [["a"]]}}
      ),
      c(
        "numbers order by value",
        ~w[rule.comparison integer.order],
        [],
        @numbers <>
          """
          .decl lt(x: number, y: number)
          .output lt
          lt(x, y) :- n(x), n(y), x < y.
          .decl ge(x: number)
          .output ge
          ge(x) :- n(x), x >= 0 - 1.
          """,
        %{"n" => [[-10], [-1], [0], [2]]},
        {:ok,
         %{
           "lt" => [[-10, -1], [-10, 0], [-10, 2], [-1, 0], [-1, 2], [0, 2]],
           "ge" => [[-1], [0], [2]]
         }}
      ),
      c(
        "strings order by their bytes: upper case before lower, a prefix before what extends it",
        ~w[string.order rule.comparison],
        [],
        @strings <>
          """
          .decl below(x: symbol)
          .output below
          below(x) :- s(x), x < "a".
          .decl between(x: symbol)
          .output between
          between(x) :- s(x), "a" <= x, x <= "b".
          .decl above(x: symbol)
          .output above
          above(x) :- s(x), x > "z".
          """,
        %{"s" => [[""], ["B"], ["Z"], ["a"], ["ab"], ["b"], ["é"], ["€"], ["𝄞"], ["10"], ["9"]]},
        {:ok,
         %{
           "below" => [[""], ["10"], ["9"], ["B"], ["Z"]],
           "between" => [["a"], ["ab"], ["b"]],
           "above" => [["é"], ["€"], ["𝄞"]]
         }}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Aggregates
  # ---------------------------------------------------------------------------

  defp aggregates do
    graph = %{
      "edge" => [["a", "b"], ["a", "c"], ["b", "c"], ["c", "c"]],
      "k" => [["a"], ["b"], ["z"]]
    }

    keyed =
      @graph <>
        """
        .decl k(x: symbol) mutable
        .input k
        """

    weights = %{"w" => [["a", 3], ["b", 3], ["c", 5], ["a", -1]], "k" => [["a"], ["b"], ["z"]]}

    keyed_weights =
      @weights <>
        """
        .decl k(x: symbol) mutable
        .input k
        """

    [
      c(
        "a count is of the distinct bindings of the variables its body names",
        ~w[aggregate.distinct],
        [:aggregate, :count],
        keyed <>
          """
          .decl pairs(n: number)
          .output pairs
          pairs(n) :- n = count : edge(x, y).
          .decl sources(n: number)
          .output sources
          sources(n) :- n = count : edge(x, _).
          .decl any(n: number)
          .output any
          any(n) :- n = count : edge(_, _).
          """,
        graph,
        {:ok, %{"pairs" => [[4]], "sources" => [[3]], "any" => [[1]]}}
      ),
      c(
        "a variable bound outside an aggregate selects a group, and a count of nothing is 0",
        ~w[aggregate.group aggregate.empty],
        [:aggregate, :count],
        keyed <>
          """
          .decl fan(x: symbol, n: number)
          .output fan
          fan(x, n) :- k(x), n = count : edge(x, y).
          .decl has(x: symbol, n: number)
          .output has
          has(x, n) :- k(x), n = count : edge(x, _).
          .decl one(x: symbol)
          .output one
          one(x) :- k(x), count : edge(x, y) = 1.
          .decl none(x: symbol)
          .output none
          none(x) :- k(x), count : edge(x, y) = 0.
          """,
        graph,
        {:ok,
         %{
           "fan" => [["a", 2], ["b", 1], ["z", 0]],
           "has" => [["a", 1], ["b", 1], ["z", 0]],
           "one" => [["b"]],
           "none" => [["z"]]
         }}
      ),
      c(
        "a sum adds its target once for each distinct binding, and a sum of nothing is 0",
        ~w[aggregate.ops aggregate.empty],
        [:aggregate, :sum],
        keyed_weights <>
          """
          .decl total(n: number)
          .output total
          total(n) :- n = sum v : { w(x, v) }.
          .decl distinct(n: number)
          .output distinct
          distinct(n) :- n = sum v : { w(_, v) }.
          .decl doubled(n: number)
          .output doubled
          doubled(n) :- n = sum v * 2 : { w(x, v) }.
          .decl each(x: symbol, n: number)
          .output each
          each(x, n) :- k(x), n = sum v : { w(x, v) }.
          """,
        weights,
        {:ok,
         %{
           "total" => [[10]],
           "distinct" => [[7]],
           "doubled" => [[20]],
           "each" => [["a", 2], ["b", 3], ["z", 0]]
         }}
      ),
      c(
        "a min or max of nothing derives no row",
        ~w[aggregate.ops aggregate.empty],
        [:aggregate, :min, :max],
        keyed_weights <>
          """
          .decl least(x: symbol, n: number)
          .output least
          least(x, n) :- k(x), n = min v : { w(x, v) }.
          .decl greatest(n: number)
          .output greatest
          greatest(n) :- n = max v : { w(x, v) }.
          .decl over(n: number)
          .output over
          over(n) :- n = max v : { w(x, v), v > 100 }.
          """,
        weights,
        {:ok, %{"least" => [["a", -1], ["b", 3]], "greatest" => [[5]], "over" => []}}
      ),
      c(
        "an aggregate's body joins and filters before it counts",
        ~w[aggregate.body],
        [:aggregate, :count, :sum],
        keyed <>
          @weights <>
          """
          .decl two_steps(x: symbol, n: number)
          .output two_steps
          two_steps(x, n) :- k(x), n = count : { edge(x, y), edge(y, z) }.
          .decl heavy(n: number)
          .output heavy
          heavy(n) :- n = count : { w(x, v), v > 100 }.
          .decl heavy_sum(n: number)
          .output heavy_sum
          heavy_sum(n) :- n = sum v : { w(x, v), v > 4 }.
          """,
        Map.merge(graph, %{"w" => [["a", 3], ["c", 5], ["d", 6]]}),
        {:ok,
         %{
           "two_steps" => [["a", 2], ["b", 1], ["z", 0]],
           "heavy" => [[0]],
           "heavy_sum" => [[11]]
         }}
      ),
      c(
        "a column held to a computed value, in a rule's body and in an aggregate's",
        ~w[rule.atom rule.equality aggregate.body aggregate.distinct],
        [:aggregate, :count, :sum],
        @weights <>
          """
          .decl step(x: symbol, m: number)
          .output step
          step(x, m) :- w(x, v), w(_, m), m = v + 2.
          .decl ahead(x: symbol, v: number, n: number)
          .output ahead
          ahead(x, v, n) :- w(x, v), n = count : { w(y, m), m = v + 2 }.
          .decl ahead_sum(x: symbol, v: number, n: number)
          .output ahead_sum
          ahead_sum(x, v, n) :- w(x, v), n = sum m : { w(y, m), m = v + 2 }.
          .decl among(n: number)
          .output among
          among(n) :- n = count : { w(x, v), w(y, m), m = v + 2 }.
          """,
        %{"w" => [["a", 3], ["b", 3], ["c", 5], ["d", 5], ["a", -1]]},
        {:ok,
         %{
           "step" => [["a", 5], ["b", 5]],
           "ahead" => [["a", -1, 0], ["a", 3, 2], ["b", 3, 2], ["c", 5, 0], ["d", 5, 0]],
           "ahead_sum" => [["a", -1, 0], ["a", 3, 10], ["b", 3, 10], ["c", 5, 0], ["d", 5, 0]],
           "among" => [[4]]
         }}
      ),
      c(
        "over no rows at all, an aggregate with no group still answers, and one with a group has none",
        ~w[aggregate.once],
        [:aggregate, :count, :sum, :max],
        keyed_weights <>
          """
          .decl total(n: number)
          .output total
          total(n) :- n = count : w(x, v).
          .decl summed(n: number)
          .output summed
          summed(n) :- n = sum v : { w(x, v) }.
          .decl greatest(n: number)
          .output greatest
          greatest(n) :- n = max v : { w(x, v) }.
          .decl each(x: symbol, n: number)
          .output each
          each(x, n) :- k(x), n = count : w(x, v).
          """,
        %{"w" => [], "k" => []},
        {:ok, %{"total" => [[0]], "summed" => [[0]], "greatest" => [], "each" => []}}
      ),
      c(
        "a match whose target or filter has no value is no match",
        ~w[aggregate.no-value],
        [:aggregate, :count, :sum, :partial],
        keyed_weights <>
          """
          .decl inverse(x: symbol, n: number)
          .output inverse
          inverse(x, n) :- k(x), n = sum 10 / v : { w(x, v) }.
          .decl dividing(x: symbol, n: number)
          .output dividing
          dividing(x, n) :- k(x), n = count : { w(x, v), 10 / v > 0 }.
          """,
        %{"w" => [["a", 3], ["a", -1], ["b", 0], ["a", 0]], "k" => [["a"], ["b"]]},
        {:ok, %{"inverse" => [["a", -7], ["b", 0]], "dividing" => [["a", 1], ["b", 0]]}}
      ),
      c(
        "a rule joins one relation three times beside a count of it",
        ~w[aggregate.group rule.atom],
        [:aggregate, :count],
        @weights <>
          """
          .decl out(x: symbol, n: number)
          .output out
          out(x, n) :- w("a", _), w(x, _), w(_, v), n = count : w(x, v).
          """,
        %{"w" => [["a", 3], ["b", 3], ["c", 5]]},
        {:ok, %{"out" => [["a", 0], ["a", 1], ["b", 0], ["b", 1], ["c", 0], ["c", 1]]}}
      ),
      c(
        "a count of an atom's own columns in another order, behind an atom sharing nothing",
        ~w[aggregate.group aggregate.empty rule.atom],
        [:aggregate, :count],
        @graph <>
          @strings <>
          """
          .decl behind(x: symbol, k: symbol, n: number)
          .output behind
          behind(x, k, n) :- s(k), edge(x, y), n = count : edge(y, x).
          .decl in_front(x: symbol, k: symbol, n: number)
          .output in_front
          in_front(x, k, n) :- edge(x, y), s(k), n = count : edge(y, x).
          """,
        %{"edge" => [["a", "b"], ["b", "a"], ["a", "c"]], "s" => [["k"]]},
        {:ok,
         %{
           "behind" => [["a", "k", 0], ["a", "k", 1], ["b", "k", 1]],
           "in_front" => [["a", "k", 0], ["a", "k", 1], ["b", "k", 1]]
         }}
      ),
      c(
        "a variable an aggregate shares with its rule must be bound outside it",
        ~w[aggregate.group],
        [:aggregate, :count],
        @graph <>
          """
          .decl fan(x: symbol, n: number)
          .output fan
          fan(x, n) :- n = count : edge(x, y).
          """,
        %{"edge" => [["a", "b"]]},
        {:rejected, "H0607"}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Partial functions
  # ---------------------------------------------------------------------------

  defp partial do
    [
      c(
        "division truncates toward zero, a remainder takes its dividend's sign, and neither has a value by zero",
        ~w[partial.division integer.division],
        [:arithmetic, :partial],
        @numbers <>
          """
          .decl d(x: number, y: number, q: number, r: number)
          .output d
          d(x, y, x / y, x % y) :- n(x), n(y).
          """,
        %{"n" => [[-7], [0], [2]]},
        {:ok,
         %{
           "d" => [
             [-7, -7, 1, 0],
             [-7, 2, -3, -1],
             [0, -7, 0, 0],
             [0, 2, 0, 0],
             [2, -7, 0, 2],
             [2, 2, 1, 0]
           ]
         }}
      ),
      c(
        "a rule derives no row from a binding one of its values is undefined for, wherever the value sits",
        ~w[partial.no-row partial.negated-test],
        [:arithmetic, :partial, :negation],
        @weights <>
          """
          .decl head(x: symbol, n: number)
          .output head
          head(x, 10 / v) :- w(x, v).
          .decl compared(x: symbol)
          .output compared
          compared(x) :- w(x, v), 10 / v != 99.
          .decl bound(x: symbol, n: number)
          .output bound
          bound(x, n) :- w(x, v), n = 10 % v.
          .decl refused(x: symbol)
          .output refused
          refused(x) :- w(x, v), !match("x", to_string(10 / v)).
          """,
        %{"w" => [["a", 3], ["b", 0], ["c", 5]]},
        {:ok,
         %{
           "head" => [["a", 3], ["c", 2]],
           "compared" => [["a"], ["c"]],
           "bound" => [["a", 1], ["c", 0]],
           "refused" => [["a"], ["c"]]
         }}
      ),
      c(
        "a binding nothing reads still has to have a value",
        ~w[partial.no-row],
        [:arithmetic, :partial, :binding],
        @weights <>
          """
          .decl out(x: symbol)
          .output out
          out(x) :- w(x, v), n = 10 / v.
          .decl first(x: symbol)
          .decl second(n: number)
          .output first
          .output second
          first(x), second(n) :- w(x, v), n = 10 / v.
          .decl either(x: symbol)
          .output either
          either(x) :- w(x, v), n = 10 / v, (n > 100 ; v >= 0).
          """,
        %{"w" => [["a", 0], ["b", 5]]},
        {:ok, %{"out" => [["b"]], "first" => [["b"]], "second" => [[2]], "either" => [["b"]]}}
      ),
      c(
        "a partial function in one rule drops no row of another",
        ~w[partial.no-row],
        [:strings, :partial],
        @strings <>
          @numbers <>
          """
          .decl out(n: number, x: symbol)
          .output out
          out(5, "any") :- s(_), n(_).
          out(v, x) :- s(x), n(_), v = to_number(x).
          out(6, y) :- s(x), n(_), y = substr(x, 5, 1).
          .decl beside(x: symbol)
          .output beside
          beside(x) :- s(x), n(v), v > 0, to_number(x) > 0.
          beside(x) :- s(x), n(v), v > 0.
          """,
        %{"s" => [["a"]], "n" => [[1]]},
        {:ok, %{"out" => [[5, "any"]], "beside" => [["a"]]}}
      ),
      c(
        "to_number has a value for an optional sign and digits that fit a number, and for nothing else",
        ~w[partial.to-number],
        [:strings, :partial],
        @strings <>
          """
          .decl tn(x: symbol, n: number)
          .output tn
          tn(x, to_number(x)) :- s(x).
          """,
        %{
          "s" => [
            ["42"],
            ["-42"],
            ["+5"],
            ["007"],
            ["2147483647"],
            ["2147483648"],
            ["-2147483648"],
            ["-2147483649"],
            [""],
            ["-"],
            [" 5"],
            ["5 "],
            ["x"],
            ["4.2"],
            ["٣"]
          ]
        },
        {:ok,
         %{
           "tn" => [
             ["+5", 5],
             ["-2147483648", -2_147_483_648],
             ["-42", -42],
             ["007", 7],
             ["2147483647", 2_147_483_647],
             ["42", 42]
           ]
         }}
      ),
      c(
        "substr counts characters from 0, takes what there is, and has no value from outside the string",
        ~w[partial.substr string.substr],
        [:strings, :partial],
        @strings <>
          """
          .decl sub(x: symbol, y: symbol)
          .output sub
          sub(x, substr(x, 1, 2)) :- s(x).
          .decl tail(x: symbol, y: symbol)
          .output tail
          tail(x, substr(x, strlen(x), 5)) :- s(x).
          .decl back(x: symbol, y: symbol)
          .output back
          back(x, substr(x, 0, 0 - 1)) :- s(x).
          .decl before(x: symbol, y: symbol)
          .output before
          before(x, substr(x, 0 - 1, 1)) :- s(x).
          """,
        %{"s" => [["abc"], ["héllo"], ["a"], [""]]},
        {:ok,
         %{
           "sub" => [["a", ""], ["abc", "bc"], ["héllo", "él"]],
           "tail" => [["", ""], ["a", ""], ["abc", ""], ["héllo", ""]],
           "back" => [],
           "before" => []
         }}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Integer width
  # ---------------------------------------------------------------------------

  defp width do
    max = 2_147_483_647
    min = -2_147_483_648

    [
      c(
        "arithmetic that leaves a number's width derives no row",
        ~w[integer.overflow],
        [:arithmetic, :overflow],
        @numbers <>
          """
          .decl add(x: number, y: number)
          .output add
          add(x, x + 1) :- n(x).
          .decl sub(x: number, y: number)
          .output sub
          sub(x, x - 1) :- n(x).
          .decl mul(x: number, y: number)
          .output mul
          mul(x, x * 2) :- n(x).
          """,
        %{"n" => [[0], [max], [min]]},
        {:ok,
         %{
           "add" => [[min, min + 1], [0, 1]],
           "sub" => [[0, -1], [max, max - 1]],
           "mul" => [[0, 0]]
         }}
      ),
      c(
        "the least number divided by -1 leaves the width, and its remainder does not",
        ~w[integer.overflow],
        [:arithmetic, :overflow, :partial],
        @numbers <>
          """
          .decl d(x: number, q: number)
          .output d
          d(x, x / (0 - 1)) :- n(x).
          .decl r(x: number, r: number)
          .output r
          r(x, x % (0 - 1)) :- n(x).
          """,
        %{"n" => [[3], [min]]},
        {:ok, %{"d" => [[3, -3]], "r" => [[min, 0], [3, 0]]}}
      ),
      c(
        "every integer type has its own width",
        ~w[integer.overflow value.integer-types],
        [:arithmetic, :overflow, :integer_types],
        """
        .decl l(x: int64) mutable
        .input l
        .decl b(x: uint8) mutable
        .input b
        .decl up(x: int64, y: int64)
        .output up
        up(x, x + 1) :- l(x).
        .decl byte_up(x: uint8, y: uint8)
        .output byte_up
        byte_up(x, x + 1) :- b(x).
        .decl byte_down(x: uint8, y: uint8)
        .output byte_down
        byte_down(x, x - 1) :- b(x).
        """,
        %{"l" => [[max], [9_223_372_036_854_775_807]], "b" => [[0], [255]]},
        {:ok,
         %{
           "up" => [[max, max + 1]],
           "byte_up" => [[0, 1]],
           "byte_down" => [[255, 254]]
         }}
      ),
      c(
        "a constant and a count take the type of the column they are written into",
        ~w[integer.exact],
        [:arithmetic, :overflow, :integer_types, :aggregate, :count],
        @weights <>
          """
          .decl narrow(x: symbol, n: number)
          .output narrow
          narrow(x, n) :- w(x, _), n = 2147483647 + 1.
          .decl wide(x: symbol, n: int64)
          .output wide
          wide(x, n) :- w(x, _), n = 2147483647 + 1.
          .decl counted(n: int64)
          .output counted
          counted(n + 4294967296) :- n = count : w(_, _).
          """,
        %{"w" => [["a", 1]]},
        {:ok, %{"narrow" => [], "wide" => [["a", max + 1]], "counted" => [[4_294_967_297]]}}
      ),
      c(
        "bits are two's complement, and a shift reads its count modulo the width",
        ~w[integer.bits integer.shift],
        [:arithmetic, :bitwise],
        @numbers <>
          """
          .decl shifted(x: number, l: number, r: number, u: number)
          .output shifted
          shifted(x, x bshl 1, x bshr 1, x bshru 1) :- n(x).
          .decl round(x: number, l: number)
          .output round
          round(x, x bshl 33) :- n(x).
          .decl bits(x: number, a: number, o: number, e: number)
          .output bits
          bits(x, x band 6, x bor 6, x bxor 6) :- n(x).
          """,
        %{"n" => [[-8], [5]]},
        {:ok,
         %{
           "shifted" => [[-8, -16, -4, 2_147_483_644], [5, 10, 2, 2]],
           "round" => [[-8, -16], [5, 10]],
           "bits" => [[-8, 0, -2, -2], [5, 4, 7, 3]]
         }}
      ),
      c(
        "a left shift that leaves the width derives no row",
        ~w[integer.overflow integer.shift],
        [:arithmetic, :bitwise, :overflow],
        @numbers <>
          """
          .decl shifted(x: number, l: number)
          .output shifted
          shifted(x, x bshl 1) :- n(x).
          """,
        %{"n" => [[5], [1_073_741_824]]},
        {:ok, %{"shifted" => [[5, 10]]}}
      ),
      c(
        "a sum that leaves its width derives no row",
        ~w[integer.overflow aggregate.ops],
        [:aggregate, :sum, :overflow],
        @weights <>
          """
          .decl total(n: number)
          .output total
          total(n) :- n = sum v : { w(x, v) }.
          """,
        %{"w" => [["a", max], ["b", 1]]},
        {:ok, %{"total" => []}}
      ),
      c(
        "a sum is held to its width once, as a whole",
        ~w[integer.overflow aggregate.ops],
        [:aggregate, :sum, :overflow],
        @weights <>
          """
          .decl total(n: number)
          .output total
          total(n) :- n = sum v : { w(x, v) }.
          .decl each(x: symbol, n: number)
          .output each
          each(x, n) :- w(x, _), n = sum v : { w(x, v) }.
          """,
        %{"w" => [["a", max], ["b", 1], ["c", -1], ["d", max], ["d", 1], ["e", min], ["e", -1]]},
        {:ok, %{"total" => [[max - 1]], "each" => [["a", max], ["b", 1], ["c", -1]]}}
      ),
      c(
        "a count written into a type too narrow for it derives no row",
        ~w[integer.overflow aggregate.ops],
        [:aggregate, :count, :overflow, :integer_types],
        @numbers <>
          """
          .decl narrow(c: int8)
          .output narrow
          narrow(c) :- c = count : n(x).
          .decl wide(c: int16)
          .output wide
          wide(c) :- c = count : n(x).
          .decl below(c: int8)
          .output below
          below(c) :- c = count : { n(x), x < 127 }.
          """,
        %{"n" => for(x <- 0..127, do: [x])},
        {:ok, %{"narrow" => [], "wide" => [[128]], "below" => [[127]]}}
      ),
      c(
        "a constant that does not fit its column is refused by the checker",
        ~w[integer.overflow],
        [:arithmetic, :overflow],
        @numbers <>
          """
          .decl out(x: number)
          .output out
          out(2147483648) :- n(_).
          """,
        %{"n" => [[1]]},
        {:rejected, "H0403"}
      ),
      c(
        "a power to a negative exponent is 0, but of 1 and -1; anything to the power 0 is 1",
        ~w[integer.power],
        [:arithmetic],
        @numbers <>
          """
          .decl pw(x: number, y: number, z: number)
          .output pw
          pw(x, y, x ^ y) :- n(x), n(y).
          """,
        %{"n" => [[-2], [-1], [0], [3]]},
        {:ok,
         %{
           "pw" => [
             [-2, -2, 0],
             [-2, -1, 0],
             [-2, 0, 1],
             [-2, 3, -8],
             [-1, -2, 1],
             [-1, -1, -1],
             [-1, 0, 1],
             [-1, 3, -1],
             [0, -2, 0],
             [0, -1, 0],
             [0, 0, 1],
             [0, 3, 0],
             [3, -2, 0],
             [3, -1, 0],
             [3, 0, 1],
             [3, 3, 27]
           ]
         }}
      ),
      c(
        "a power that leaves the width derives no row",
        ~w[integer.overflow integer.power],
        [:arithmetic, :overflow],
        @numbers <>
          """
          .decl pw(x: number, z: number)
          .output pw
          pw(x, x ^ 31) :- n(x).
          """,
        %{"n" => [[-2], [1], [2], [3]]},
        {:ok, %{"pw" => [[-2, min], [1, 1]]}}
      ),
      c(
        "an input row whose number does not fit its column is refused",
        ~w[integer.overflow input.refused],
        [:inputs],
        @numbers <>
          """
          .decl out(x: number)
          .output out
          out(x) :- n(x).
          """,
        %{"n" => [[max + 1]]},
        {:refused, :bad_input}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Strings and patterns
  # ---------------------------------------------------------------------------

  defp strings do
    [
      c(
        "a string's length is its characters, not its bytes",
        ~w[string.strlen],
        [:strings],
        @strings <>
          """
          .decl len(x: symbol, n: number)
          .output len
          len(x, strlen(x)) :- s(x).
          """,
        %{"s" => [[""], ["abc"], ["héllo"], ["€"], ["𝄞"], ["a\nb"], ["é"]]},
        {:ok,
         %{
           "len" => [
             ["", 0],
             ["a\nb", 3],
             ["abc", 3],
             ["é", 2],
             ["héllo", 5],
             ["€", 1],
             ["𝄞", 1]
           ]
         }}
      ),
      c(
        "a pattern matches a whole string or not at all",
        ~w[pattern.whole pattern.dot],
        [:strings, :match],
        @strings <>
          """
          .decl a_any(x: symbol)
          .output a_any
          a_any(x) :- s(x), match("a.*", x).
          .decl just_b(x: symbol)
          .output just_b
          just_b(x) :- s(x), match("b", x).
          .decl one(x: symbol)
          .output one
          one(x) :- s(x), match(".", x).
          .decl choice(x: symbol)
          .output choice
          choice(x) :- s(x), match("ab|b", x).
          .decl not_a(x: symbol)
          .output not_a
          not_a(x) :- s(x), !match("a.*", x).
          """,
        %{"s" => [["abc"], ["b"], ["a"], [""], ["a\nb"], ["ab\n"], ["é"], ["cab"]]},
        {:ok,
         %{
           "a_any" => [["a"], ["abc"]],
           "just_b" => [["b"]],
           "one" => [["a"], ["b"], ["é"]],
           "choice" => [["b"]],
           "not_a" => [[""], ["a\nb"], ["ab\n"], ["b"], ["cab"], ["é"]]
         }}
      ),
      c(
        "a class matches by Unicode, and a pattern that does not compile matches nothing",
        ~w[pattern.unicode pattern.invalid],
        [:strings, :match, :negation],
        @strings <>
          """
          .decl digits(x: symbol)
          .output digits
          digits(x) :- s(x), match("\\\\d+", x).
          .decl word(x: symbol)
          .output word
          word(x) :- s(x), match("\\\\w+", x).
          .decl ascii(x: symbol)
          .output ascii
          ascii(x) :- s(x), match("[0-9a-z]+", x).
          .decl broken(x: symbol)
          .output broken
          broken(x) :- s(x), match("(", x).
          .decl not_broken(x: symbol)
          .output not_broken
          not_broken(x) :- s(x), !match("(", x).
          """,
        %{"s" => [["42"], ["٣"], ["héllo"], ["a b"], ["("]]},
        {:ok,
         %{
           "digits" => [["42"], ["٣"]],
           "word" => [["42"], ["héllo"], ["٣"]],
           "ascii" => [["42"]],
           "broken" => [],
           "not_broken" => [["("], ["42"], ["a b"], ["héllo"], ["٣"]]
         }}
      ),
      c(
        "a pattern can be a value of the rule",
        ~w[pattern.value],
        [:strings, :match],
        @strings <>
          """
          .decl p(x: symbol) mutable
          .input p
          .decl hit(p: symbol, x: symbol)
          .output hit
          hit(q, x) :- p(q), s(x), match(q, x).
          """,
        %{"s" => [["abc"], ["b"]], "p" => [["a.c"], ["("], ["b?"]]},
        {:ok, %{"hit" => [["a.c", "abc"], ["b?", "b"]]}}
      ),
      c(
        "contains finds a substring, and every string holds the empty one",
        ~w[string.contains],
        [:strings, :contains, :negation],
        @strings <>
          """
          .decl has_b(x: symbol)
          .output has_b
          has_b(x) :- s(x), contains("b", x).
          .decl has_empty(x: symbol)
          .output has_empty
          has_empty(x) :- s(x), contains("", x).
          .decl no_b(x: symbol)
          .output no_b
          no_b(x) :- s(x), !contains("b", x).
          .decl inside(x: symbol, y: symbol)
          .output inside
          inside(x, y) :- s(x), s(y), contains(x, y), x != y.
          """,
        %{"s" => [["abc"], ["b"], [""], ["é"]]},
        {:ok,
         %{
           "has_b" => [["abc"], ["b"]],
           "has_empty" => [[""], ["abc"], ["b"], ["é"]],
           "no_b" => [[""], ["é"]],
           "inside" => [["", "abc"], ["", "b"], ["", "é"], ["b", "abc"]]
         }}
      ),
      c(
        "cat joins strings, and to_string writes a number in decimal",
        ~w[string.cat string.to-string],
        [:strings, :head_expression],
        @graph <>
          @numbers <>
          """
          .decl joined(x: symbol)
          .output joined
          joined(cat(x, cat("-", y))) :- edge(x, y).
          .decl written(x: symbol)
          .output written
          written(to_string(x)) :- n(x).
          """,
        %{"edge" => [["a", "b"], ["é", ""]], "n" => [[-7], [0], [10]]},
        {:ok, %{"joined" => [["a-b"], ["é-"]], "written" => [["-7"], ["0"], ["10"]]}}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Lattices
  # ---------------------------------------------------------------------------

  defp lattices do
    [
      c(
        "a lattice relation holds, for each value of its other columns, the least or greatest",
        ~w[lattice.keeps],
        [:lattice],
        @weights <>
          @graph <>
          """
          .decl lo(x: symbol, v: min<number>)
          .output lo
          lo(x, v) :- w(x, v).
          .decl hi(x: symbol, v: max<number>)
          .output hi
          hi(x, v) :- w(x, v).
          .decl first(v: min<number>, x: symbol)
          .output first
          first(v, x) :- w(x, v).
          .decl least(v: min<number>)
          .output least
          least(v) :- w(_, v).
          .decl earliest(x: symbol, y: min<symbol>)
          .output earliest
          earliest(x, y) :- edge(x, y).
          """,
        %{
          "w" => [["a", 3], ["a", 7], ["b", 3], ["c", 5], ["a", -1]],
          "edge" => [["a", "b"], ["a", "B"], ["b", "c"]]
        },
        {:ok,
         %{
           "lo" => [["a", -1], ["b", 3], ["c", 5]],
           "hi" => [["a", 7], ["b", 3], ["c", 5]],
           "first" => [[-1, "a"], [3, "b"], [5, "c"]],
           "least" => [[-1]],
           "earliest" => [["a", "B"], ["b", "c"]]
         }}
      ),
      c(
        "a recursion through a min lattice ends round a cycle, at the least value",
        ~w[lattice.rounds lattice.read.flow],
        [:lattice, :recursion],
        @graph <>
          """
          .decl hops(x: symbol, y: symbol, d: min<number>)
          .output hops
          hops(x, y, 1) :- edge(x, y).
          hops(x, z, d + 1) :- hops(x, y, d), edge(y, z).
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["c", "a"], ["c", "d"]]},
        {:ok,
         %{
           "hops" => [
             ["a", "a", 3],
             ["a", "b", 1],
             ["a", "c", 2],
             ["a", "d", 3],
             ["b", "a", 2],
             ["b", "b", 3],
             ["b", "c", 1],
             ["b", "d", 2],
             ["c", "a", 1],
             ["c", "b", 2],
             ["c", "c", 3],
             ["c", "d", 1]
           ]
         }}
      ),
      c(
        "a longer way found first gives way to a shorter one found later",
        ~w[lattice.rounds lattice.read.flow],
        [:lattice, :recursion],
        """
        .decl road(x: symbol, y: symbol, w: number) mutable
        .input road
        .decl dist(x: symbol, d: min<number>)
        .output dist
        dist("a", 0) :- road("a", _, _).
        dist(y, d + w) :- dist(x, d), road(x, y, w).
        .decl far(x: symbol)
        .output far
        far(x) :- dist(x, d), d > 2.
        """,
        %{
          "road" => [["a", "b", 1], ["b", "c", 1], ["a", "c", 10], ["c", "d", 1], ["a", "d", 50]]
        },
        {:ok, %{"dist" => [["a", 0], ["b", 1], ["c", 2], ["d", 3]], "far" => [["d"]]}}
      ),
      c(
        "a recursion through a max lattice keeps the greatest value, found late or early",
        ~w[lattice.rounds lattice.read.flow],
        [:lattice, :recursion],
        @graph <>
          """
          .decl depth(x: symbol, d: max<number>)
          .output depth
          depth("a", 0) :- edge("a", _).
          depth(y, d + 1) :- depth(x, d), edge(x, y).
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["a", "c"], ["c", "d"], ["a", "d"]]},
        {:ok, %{"depth" => [["a", 0], ["b", 1], ["c", 2], ["d", 3]]}}
      ),
      c(
        "a test that a better lattice value fails is refused in its own recursion",
        ~w[lattice.read.monotone lattice.read.refused],
        [:lattice, :recursion, :lattice_read],
        @graph <>
          """
          .decl depth(x: symbol, d: max<number>)
          .output depth
          depth("a", 0) :- edge("a", _).
          depth(y, d + 1) :- depth(x, d), edge(x, y), d < 5.
          """,
        %{"edge" => [["a", "b"], ["b", "a"]]},
        {:rejected, "H0703"}
      ),
      c(
        "a lattice value copied into a plain column is refused in its own recursion",
        ~w[lattice.read.monotone lattice.read.refused],
        [:lattice, :recursion, :lattice_read],
        @graph <>
          """
          .decl start(x: symbol, d: number) mutable
          .input start
          .decl dist(x: symbol, d: min<number>)
          .output dist
          .decl seen(x: symbol, d: number)
          .output seen
          dist(x, d) :- start(x, d).
          dist(y, d + 1) :- dist(x, d), edge(x, y).
          dist(y, d) :- seen(y, d).
          seen(x, d) :- dist(x, d).
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["c", "d"]], "start" => [["a", 0], ["d", 10]]},
        {:rejected, "H0703"}
      ),
      c(
        "a test that stays true as a lattice value improves may gate its own recursion",
        ~w[lattice.read.test],
        [:lattice, :recursion, :lattice_read],
        @graph <>
          """
          .decl start(x: symbol, d: number) mutable
          .input start
          .decl dist(x: symbol, d: min<number>)
          .output dist
          .decl near(x: symbol)
          .output near
          dist(x, d) :- start(x, d).
          dist(y, d + 1) :- dist(x, d), edge(x, y), near(x).
          near(x) :- dist(x, d), d < 3.
          """,
        %{
          "edge" => [["a", "b"], ["b", "c"], ["c", "d"], ["d", "e"], ["e", "f"]],
          "start" => [["a", 0], ["d", 10]]
        },
        {:ok,
         %{
           "dist" => [["a", 0], ["b", 1], ["c", 2], ["d", 3]],
           "near" => [["a"], ["b"], ["c"]]
         }}
      ),
      c(
        "a lattice value compared with an integer of a wider type in its own recursion is the number it was",
        ~w[lattice.read.test integer.widening],
        [:lattice, :recursion, :lattice_read, :integer_types],
        @graph <>
          """
          .decl start(x: symbol, d: number) mutable
          .input start
          .decl cap(c: int64) mutable
          .input cap
          .decl dist(x: symbol, d: min<number>)
          .output dist
          .decl near(x: symbol)
          .output near
          dist(x, d) :- start(x, d).
          dist(y, d + 1) :- dist(x, d), edge(x, y), near(x).
          near(x) :- dist(x, d), cap(c), d < c.
          """,
        %{
          "edge" => [["a", "b"], ["b", "c"], ["c", "d"], ["d", "e"], ["e", "f"]],
          "start" => [["a", 0], ["d", 10]],
          "cap" => [[3]]
        },
        {:ok,
         %{
           "dist" => [["a", 0], ["b", 1], ["c", 2], ["d", 3]],
           "near" => [["a"], ["b"], ["c"]]
         }}
      ),
      c(
        "a lattice relation matched on one exact value is refused in its own recursion",
        ~w[lattice.read.constant],
        [:lattice, :recursion, :lattice_read],
        @graph <>
          """
          .decl hops(x: symbol, y: symbol, d: min<number>)
          .output hops
          .decl seen(x: symbol, y: symbol, d: number)
          .output seen
          hops(x, y, 5) :- edge(x, y).
          hops(x, y, 1) :- seen(x, y, 5), edge(x, y).
          seen(x, y, d) :- hops(x, y, d).
          """,
        %{"edge" => [["a", "b"]]},
        {:rejected, "H0703"}
      ),
      c(
        "a later stratum reads a lattice relation's final rows alone",
        ~w[lattice.readers],
        [:lattice, :recursion],
        @graph <>
          """
          .decl hops(x: symbol, d: min<number>)
          hops("a", 0) :- edge("a", _).
          hops(y, d + 1) :- hops(x, d), edge(x, y).
          .decl at(x: symbol, d: number)
          .output at
          at(x, d) :- hops(x, d).
          .decl count_at(n: number)
          .output count_at
          count_at(n) :- n = count : hops(_, d).
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["a", "c"], ["c", "d"], ["b", "d"]]},
        {:ok, %{"at" => [["a", 0], ["b", 1], ["c", 1], ["d", 2]], "count_at" => [[3]]}}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Witnesses
  # ---------------------------------------------------------------------------

  @offers """
  .decl offer(item: symbol, price: number, seller: symbol) mutable
  .input offer
  .decl cheapest(item: symbol, price: min<number>, seller: symbol)
  .output cheapest
  cheapest(i, p, s) :- offer(i, p, s).
  """

  @roots """
  .decl root(x: symbol) mutable
  .input root
  """

  defp witnesses do
    offers = [["pen", 3, "zed"], ["pen", 2, "bob"], ["pen", 2, "amy"], ["ink", 5, "cat"]]

    [
      c(
        "a witness is the row's that gave the least value, and the least of those that tie",
        ~w[witness.keeps],
        [:witness, :lattice],
        @offers,
        %{"offer" => offers},
        {:ok, %{"cheapest" => [["ink", 5, "cat"], ["pen", 2, "amy"]]}},
        marks: [witness: %{"cheapest" => ["seller"]}]
      ),
      c(
        "witnesses are compared in their columns' order, and the least is kept of a greatest value",
        ~w[witness.keeps witness.order],
        [:witness, :lattice],
        """
        .decl score(team: symbol, points: number, round: number, player: symbol) mutable
        .input score
        .decl top(round: number, team: symbol, points: max<number>, player: symbol)
        .output top
        top(r, t, p, pl) :- score(t, p, r, pl).
        """,
        %{
          "score" => [
            ["red", 7, 2, "zoe"],
            ["red", 9, 3, "yan"],
            ["red", 9, 1, "zoe"],
            ["red", 9, 1, "abe"],
            ["blue", 4, 5, "kim"]
          ]
        },
        {:ok, %{"top" => [[1, "red", 9, "abe"], [5, "blue", 4, "kim"]]}},
        marks: [witness: %{"top" => ["round", "player"]}]
      ),
      c(
        "facts give witnesses as rules do",
        ~w[witness.keeps],
        [:witness, :lattice, :facts],
        @weights <>
          """
          .decl rank(kind: symbol, n: min<number>, why: symbol)
          .output rank
          rank("a", 2, "late").
          rank("a", 1, "zeta").
          rank("a", 1, "beta").
          rank(k, n, "given") :- w(k, n).
          """,
        %{"w" => [["a", 1], ["b", 4]]},
        {:ok, %{"rank" => [["a", 1, "beta"], ["b", 4, "given"]]}},
        marks: [witness: %{"rank" => ["why"]}]
      ),
      c(
        "a binding whose witness has no value gives its key no lattice value either",
        ~w[witness.keeps partial.no-row],
        [:witness, :lattice, :partial],
        """
        .decl t(x: symbol, v: number, s: symbol) mutable
        .input t
        .decl pick(x: symbol, v: min<number>, n: number)
        .output pick
        pick(x, v, to_number(s)) :- t(x, v, s).
        """,
        %{"t" => [["a", 1, "zz"], ["a", 2, "7"], ["b", 3, "zz"]]},
        {:ok, %{"pick" => [["a", 2, 7]]}},
        marks: [witness: %{"pick" => ["n"]}]
      ),
      c(
        "a later stratum joins, negates and counts a witness as any column",
        ~w[witness.readers],
        [:witness, :lattice, :negation, :count],
        @offers <>
          """
          .decl wins(seller: symbol, item: symbol)
          .output wins
          wins(s, i) :- cheapest(i, _, s).
          .decl loses(seller: symbol)
          .output loses
          loses(s) :- offer(_, _, s), !cheapest(_, _, s).
          .decl sold_by(seller: symbol, n: number)
          .output sold_by
          sold_by(s, n) :- offer(_, _, s), n = count : cheapest(_, _, s).
          """,
        %{"offer" => offers},
        {:ok,
         %{
           "cheapest" => [["ink", 5, "cat"], ["pen", 2, "amy"]],
           "wins" => [["amy", "pen"], ["cat", "ink"]],
           "loses" => [["bob"], ["zed"]],
           "sold_by" => [["amy", 1], ["bob", 0], ["cat", 1], ["zed", 0]]
         }},
        marks: [witness: %{"cheapest" => ["seller"]}]
      ),
      c(
        "a recursion keeps the least witness of each least value, whichever is found first",
        ~w[witness.rounds witness.keeps],
        [:witness, :lattice, :recursion],
        @graph <>
          @roots <>
          """
          .decl near(x: symbol, d: min<number>, via: symbol)
          .output near
          near(x, 0, x) :- root(x).
          near(y, d + 1, x) :- near(x, d, _), edge(x, y).
          """,
        %{
          "root" => [["a"]],
          "edge" => [["a", "c"], ["a", "b"], ["c", "d"], ["b", "d"], ["d", "a"], ["d", "e"]]
        },
        {:ok,
         %{
           "near" => [["a", 0, "a"], ["b", 1, "a"], ["c", 1, "a"], ["d", 2, "b"], ["e", 3, "d"]]
         }},
        marks: [witness: %{"near" => ["via"]}]
      ),
      c(
        "a witness carried round a recursion is the least that reaches each least value",
        ~w[witness.carried witness.rounds],
        [:witness, :lattice, :recursion],
        @graph <>
          @roots <>
          """
          .decl first(x: symbol, d: min<number>, step: symbol)
          .output first
          first(y, 1, y) :- root(x), edge(x, y).
          first(y, d + 1, s) :- first(x, d, s), edge(x, y).
          """,
        %{
          "root" => [["a"]],
          "edge" => [
            ["a", "c"],
            ["a", "b"],
            ["c", "d"],
            ["b", "m"],
            ["m", "d"],
            ["d", "e"],
            ["m", "e"],
            ["e", "a"]
          ]
        },
        {:ok,
         %{
           "first" => [
             ["a", 4, "b"],
             ["b", 1, "b"],
             ["c", 1, "c"],
             ["d", 2, "c"],
             ["e", 3, "b"],
             ["m", 2, "b"]
           ]
         }},
        marks: [witness: %{"first" => ["step"]}]
      ),
      c(
        "a witness joined on inside its own recursion is refused",
        ~w[witness.carried],
        [:witness, :lattice, :recursion],
        @graph <>
          @roots <>
          """
          .decl first(x: symbol, d: min<number>, step: symbol)
          .output first
          first(y, 1, y) :- root(x), edge(x, y).
          first(y, d + 1, s) :- first(x, d, s), edge(x, y), edge(s, _).
          """,
        %{"root" => [["a"]], "edge" => [["a", "b"]]},
        {:rejected, "H0809"},
        marks: [witness: %{"first" => ["step"]}]
      ),
      c(
        "a witness carried beside a lattice value that does not move with the atom's is refused",
        ~w[witness.carried],
        [:witness, :lattice, :recursion],
        @graph <>
          @roots <>
          """
          .decl first(x: symbol, d: min<number>, step: symbol)
          .output first
          first(y, 1, y) :- root(x), edge(x, y).
          first(y, 7, s) :- first(x, _, s), edge(x, y).
          """,
        %{"root" => [["a"]], "edge" => [["a", "b"]]},
        {:rejected, "H0809"},
        marks: [witness: %{"first" => ["step"]}]
      ),
      c(
        "a witness with no lattice column beside it is refused, and so is one on an input",
        ~w[witness.carried],
        [:witness],
        @graph <>
          """
          .decl out(x: symbol, y: symbol)
          .output out
          out(x, y) :- edge(x, y).
          """,
        %{"edge" => [["a", "b"]]},
        {:rejected, "H0806"},
        marks: [witness: %{"out" => ["y"]}]
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Preference
  # ---------------------------------------------------------------------------

  @sites """
  .decl call(f: symbol, s: symbol) mutable
  .input call
  .decl func(f: symbol) mutable
  .input func
  .decl site(f: symbol, at: symbol)
  .output site
  site(f, s) :- call(f, s).
  site(f, "") :- func(f).
  """

  defp preference do
    sited = [prefer: %{"site" => ["f"]}, tiers: %{"site" => [0, 1]}]
    calls = %{"call" => [["a", "s1"], ["a", "s2"]], "func" => [["a"], ["b"]]}

    [
      c(
        "a later tier's rows stand only in the groups no earlier tier derives a row of",
        ~w[prefer.tiers prefer.keeps],
        [:prefer],
        @sites,
        calls,
        {:ok, %{"site" => [["a", "s1"], ["a", "s2"], ["b", ""]]}},
        marks: sited
      ),
      c(
        "a group holds every row of its earliest tier, and tiers fall through in order",
        ~w[prefer.keeps],
        [:prefer],
        """
        .decl known(x: symbol, y: symbol, how: symbol) mutable
        .input known
        .decl guessed(x: symbol, y: symbol) mutable
        .input guessed
        .decl pair(x: symbol, y: symbol) mutable
        .input pair
        .decl basis(x: symbol, y: symbol, how: symbol)
        .output basis
        basis(x, y, how) :- known(x, y, how).
        basis(x, y, "guessed") :- guessed(x, y).
        basis(y, x, "mirrored") :- guessed(x, y).
        basis(x, y, "none") :- pair(x, y).
        """,
        %{
          "known" => [["a", "b", "seen"], ["a", "b", "told"]],
          "guessed" => [["a", "b"], ["c", "d"]],
          "pair" => [["a", "b"], ["c", "d"], ["d", "c"], ["e", "f"]]
        },
        {:ok,
         %{
           "basis" => [
             ["a", "b", "seen"],
             ["a", "b", "told"],
             ["b", "a", "mirrored"],
             ["c", "d", "guessed"],
             ["d", "c", "mirrored"],
             ["e", "f", "none"]
           ]
         }},
        marks: [prefer: %{"basis" => ["x", "y"]}, tiers: %{"basis" => [0, 1, 1, 2]}]
      ),
      c(
        "with no grouping column a relation's rows are one group",
        ~w[prefer.tiers],
        [:prefer],
        """
        .decl primary(x: symbol) mutable
        .input primary
        .decl backup(x: symbol) mutable
        .input backup
        .decl missing(x: symbol) mutable
        .input missing
        .decl chosen(x: symbol)
        .output chosen
        chosen(x) :- primary(x).
        chosen(x) :- backup(x).
        .decl spare(x: symbol)
        .output spare
        spare(x) :- missing(x).
        spare(x) :- backup(x).
        """,
        %{"primary" => [["p1"], ["p2"]], "backup" => [["b1"]], "missing" => []},
        {:ok, %{"chosen" => [["p1"], ["p2"]], "spare" => [["b1"]]}},
        marks: [
          prefer: %{"chosen" => [], "spare" => []},
          tiers: %{"chosen" => [0, 1], "spare" => [0, 1]}
        ]
      ),
      c(
        "a fact is of tier 0, and a row two tiers derive is held as the earlier's",
        ~w[prefer.tiers prefer.keeps],
        [:prefer, :facts],
        """
        .decl extra(x: symbol, y: symbol) mutable
        .input extra
        .decl dflt(x: symbol, y: symbol)
        .output dflt
        dflt("a", "fixed").
        dflt(x, y) :- extra(x, y).
        """,
        %{"extra" => [["a", "other"], ["a", "fixed"], ["b", "more"]]},
        {:ok, %{"dflt" => [["a", "fixed"], ["b", "more"]]}},
        marks: [prefer: %{"dflt" => ["x"]}, tiers: %{"dflt" => [1]}]
      ),
      c(
        "a reader, a negation and a count read the rows that stand",
        ~w[prefer.readers],
        [:prefer, :negation, :count],
        @sites <>
          """
          .decl unsited(f: symbol)
          .output unsited
          unsited(f) :- func(f), !site(f, "").
          .decl sites(f: symbol, n: number)
          .output sites
          sites(f, n) :- func(f), n = count : site(f, at).
          """,
        calls,
        {:ok,
         %{
           "site" => [["a", "s1"], ["a", "s2"], ["b", ""]],
           "unsited" => [["a"]],
           "sites" => [["a", 2], ["b", 1]]
         }},
        marks: sited
      ),
      c(
        "a component's relation takes a later tier from the program that makes the instance",
        ~w[prefer.keeps component.instance],
        [:prefer, :component],
        """
        .decl call(f: symbol, s: symbol) mutable
        .input call
        .decl func(f: symbol) mutable
        .input func
        .comp Sited {
          .decl found(f: symbol, at: symbol)
          .decl site(f: symbol, at: symbol)
          site(f, s) :- found(f, s).
        }
        .init here = Sited
        .init there = Sited
        here.found(f, s) :- call(f, s).
        here.site(f, "") :- func(f).
        there.found(f, "t") :- func(f).
        .decl out(f: symbol, at: symbol)
        .output out
        out(f, s) :- here.site(f, s).
        .decl plain(f: symbol, at: symbol)
        .output plain
        plain(f, s) :- there.site(f, s).
        """,
        calls,
        {:ok,
         %{
           "out" => [["a", "s1"], ["a", "s2"], ["b", ""]],
           "plain" => [["a", "t"], ["b", "t"]]
         }},
        marks: [prefer: %{"site" => ["f"]}, tiers: %{"here.site" => [1]}]
      ),
      c(
        "a preference inside a recursion is refused where what decides it lies below the recursion too",
        ~w[prefer.refused],
        [:prefer, :recursion],
        """
        .decl start(f: symbol, s: symbol) mutable
        .input start
        .decl clause(s: symbol, t: symbol) mutable
        .input clause
        .decl next(t: symbol, f: symbol, s: symbol) mutable
        .input next
        .decl asked(f: symbol, s: symbol)
        asked(f, s) :- start(f, s).
        asked(f, s) :- site(_, _, t), next(t, f, s).
        .decl site(f: symbol, s: symbol, t: symbol)
        .output site
        site(f, s, t) :- asked(f, s), clause(s, t).
        site(f, s, "any") :- asked(f, s).
        """,
        %{
          "start" => [["f", "s1"], ["f", "s2"]],
          "clause" => [["s1", "a"], ["s1", "b"], ["s3", "c"]],
          "next" => [["a", "g", "s3"], ["any", "h", "s4"], ["c", "k", "s5"], ["z", "no", "s6"]]
        },
        {:rejected, "H0805"},
        marks: [prefer: %{"site" => ["f", "s"]}, tiers: %{"site" => [0, 1]}]
      ),
      c(
        "the negation of what lies below a recursion chooses a fallback inside it",
        ~w[prefer.refused negation.stratified],
        [:recursion, :negation],
        """
        .decl start(f: symbol, s: symbol) mutable
        .input start
        .decl clause(s: symbol, t: symbol) mutable
        .input clause
        .decl next(t: symbol, f: symbol, s: symbol) mutable
        .input next
        .decl asked(f: symbol, s: symbol)
        asked(f, s) :- start(f, s).
        asked(f, s) :- site(_, _, t), next(t, f, s).
        .decl site(f: symbol, s: symbol, t: symbol)
        .output site
        site(f, s, t) :- asked(f, s), clause(s, t).
        site(f, s, "any") :- asked(f, s), !clause(s, _).
        """,
        %{
          "start" => [["f", "s1"], ["f", "s2"]],
          "clause" => [["s1", "a"], ["s1", "b"], ["s3", "c"]],
          "next" => [["a", "g", "s3"], ["any", "h", "s4"], ["c", "k", "s5"], ["z", "no", "s6"]]
        },
        {:ok,
         %{
           "site" => [
             ["f", "s1", "a"],
             ["f", "s1", "b"],
             ["f", "s2", "any"],
             ["g", "s3", "c"],
             ["h", "s4", "any"],
             ["k", "s5", "any"]
           ]
         }}
      ),
      c(
        "a preference inside a recursion that the recursion itself decides is refused",
        ~w[prefer.refused],
        [:prefer, :recursion],
        @graph <>
          """
          .decl reach(x: symbol, y: symbol)
          .output reach
          reach(x, y) :- edge(x, y).
          reach(x, z) :- reach(x, y), edge(y, z).
          """,
        %{"edge" => [["a", "b"]]},
        {:rejected, "H0805"},
        marks: [prefer: %{"reach" => ["x"]}, tiers: %{"reach" => [1, 0]}]
      ),
      c(
        "a preference on a lattice relation is refused",
        ~w[prefer.refused],
        [:prefer, :lattice],
        @weights <>
          """
          .decl lo(x: symbol, v: min<number>)
          .output lo
          lo(x, v) :- w(x, v).
          """,
        %{"w" => [["a", 1]]},
        {:rejected, "H0802"},
        marks: [prefer: %{"lo" => ["x"]}]
      ),
      c(
        "a later tier that derives an input is refused",
        ~w[prefer.refused],
        [:prefer, :derives_input],
        @graph <>
          """
          .decl out(x: symbol, y: symbol)
          .output out
          out(x, y) :- edge(x, y).
          edge(x, x) :- edge(x, _).
          """,
        %{"edge" => [["a", "b"]]},
        {:rejected, "H0803"},
        marks: [prefer: %{"edge" => ["x"]}, tiers: %{"edge" => [1]}]
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Limits
  # ---------------------------------------------------------------------------

  defp limits do
    chain = fn n -> for i <- 1..(n - 1)//1, do: ["n#{i}", "n#{i + 1}"] end

    reach = fn limit ->
      @graph <>
        """
        .decl reach(x: symbol, y: symbol)
        .output reach
        reach(x, y) :- edge(x, y).
        reach(x, z) :- reach(x, y), edge(y, z).
        .limitsize reach(n=#{limit})
        """
    end

    cheapest = fn limit ->
      """
      .decl offer(item: symbol, seller: symbol, price: number) mutable
      .input offer
      .decl cheapest(item: symbol, price: min<number>, seller: symbol)
      cheapest(i, p, s) :- offer(i, s, p).
      .limitsize cheapest(n=#{limit})
      .decl priced(item: symbol, price: number)
      .output priced
      priced(i, p) :- cheapest(i, p, _).
      """
    end

    site = fn limit ->
      """
      .decl call(f: symbol, at: symbol) mutable
      .input call
      .decl func(f: symbol) mutable
      .input func
      .decl site(f: symbol, at: symbol)
      .output site
      site(f, s) :- call(f, s).
      site(f, "") :- func(f).
      .limitsize site(n=#{limit})
      """
    end

    [
      c(
        "a relation at its limit is solved as any other",
        ~w[limit.at],
        [:limit, :recursion],
        reach.(6),
        %{"edge" => chain.(4)},
        {:ok, %{"reach" => for(i <- 1..3, j <- (i + 1)..4, do: ["n#{i}", "n#{j}"])}}
      ),
      c(
        "a relation one row past its limit stops the solve, which answers no output",
        ~w[limit.reached],
        [:limit, :recursion],
        reach.(5),
        %{"edge" => chain.(4)},
        {:limit, "reach", 5}
      ),
      c(
        "a limit of no rows holds over no rows",
        ~w[limit.at],
        [:limit],
        reach.(0),
        %{"edge" => []},
        {:ok, %{"reach" => []}}
      ),
      c(
        "a limit stops a solve in a stratum before the outputs'",
        ~w[limit.reached],
        [:limit],
        @graph <>
          """
          .decl pair(x: symbol, y: symbol)
          pair(x, y) :- edge(x, _), edge(_, y).
          .limitsize pair(n=3)
          .decl out(x: symbol)
          .output out
          out(x) :- pair(x, _).
          """,
        %{"edge" => chain.(3)},
        {:limit, "pair", 3}
      ),
      c(
        "only a relation rules derive is held to its limit, and only when an output depends on it",
        ~w[limit.derived solve.reached],
        [:limit],
        @graph <>
          """
          .limitsize edge(n=1)
          .decl pair(x: symbol, y: symbol)
          pair(x, y) :- edge(x, _), edge(_, y).
          .limitsize pair(n=1)
          .decl known(x: symbol)
          known("n1").
          known("n2").
          .limitsize known(n=1)
          .decl out(x: symbol)
          .output out
          out(x) :- edge(x, _).
          .decl named(x: symbol)
          .output named
          named(x) :- known(x).
          """,
        %{"edge" => chain.(5)},
        {:ok, %{"out" => [["n1"], ["n2"], ["n3"], ["n4"]], "named" => [["n1"], ["n2"]]}}
      ),
      c(
        "an input that rules extend is held to its limit, its input rows counted",
        ~w[limit.derived],
        [:limit, :derives_input],
        """
        .decl seen(x: symbol) mutable
        .input seen
        .limitsize seen(n=2)
        seen(cat(x, "!")) :- seen(x), x = "a".
        .decl out(x: symbol)
        .output out
        out(x) :- seen(x).
        """,
        %{"seen" => [["a"], ["b"]]},
        {:limit, "seen", 2}
      ),
      c(
        "a lattice relation's rows are counted once each, whatever values they held on the way",
        ~w[limit.lattice],
        [:limit, :lattice, :recursion],
        """
        .decl road(x: symbol, y: symbol, w: number) mutable
        .input road
        .decl dist(x: symbol, d: min<number>)
        .output dist
        dist("a", 0) :- road("a", _, _).
        dist(y, d + w) :- dist(x, d), road(x, y, w).
        .limitsize dist(n=4)
        """,
        %{
          "road" => [["a", "b", 1], ["b", "c", 1], ["a", "c", 10], ["c", "d", 1], ["a", "d", 50]]
        },
        {:ok, %{"dist" => [["a", 0], ["b", 1], ["c", 2], ["d", 3]]}}
      ),
      c(
        "a witness relation's rows are its keys, whoever reads its witnesses",
        ~w[limit.witness],
        [:limit, :lattice, :witness],
        cheapest.(2),
        %{"offer" => [["tea", "ann", 3], ["tea", "bob", 2], ["rice", "ann", 5]]},
        {:ok, %{"priced" => [["rice", 5], ["tea", 2]]}},
        marks: [witness: %{"cheapest" => ["seller"]}]
      ),
      c(
        "a witness relation past its limit stops a solve that reads none of its witnesses",
        ~w[limit.witness limit.reached],
        [:limit, :lattice, :witness],
        cheapest.(1),
        %{"offer" => [["tea", "ann", 3], ["tea", "bob", 2], ["rice", "ann", 5]]},
        {:limit, "cheapest", 1},
        marks: [witness: %{"cheapest" => ["seller"]}]
      ),
      c(
        "a relation with a preference is held to the rows it holds, not to every tier's",
        ~w[limit.prefer],
        [:limit, :prefer],
        site.(2),
        %{"call" => [["f1", "s1"]], "func" => [["f1"], ["f2"]]},
        {:ok, %{"site" => [["f1", "s1"], ["f2", ""]]}},
        marks: [prefer: %{"site" => ["f"]}, tiers: %{"site" => [0, 1]}]
      ),
      c(
        "a relation with a preference past its limit stops the solve",
        ~w[limit.prefer limit.reached],
        [:limit, :prefer],
        site.(1),
        %{"call" => [["f1", "s1"]], "func" => [["f1"], ["f2"]]},
        {:limit, "site", 1},
        marks: [prefer: %{"site" => ["f"]}, tiers: %{"site" => [0, 1]}]
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Components
  # ---------------------------------------------------------------------------

  defp components do
    [
      c(
        "an instance is its component's statements under the instance's name",
        ~w[component.instance],
        [:component],
        @graph <>
          """
          .comp Closure {
            .decl seed(x: symbol, y: symbol)
            .decl reach(x: symbol, y: symbol)
            reach(x, y) :- seed(x, y).
            reach(x, z) :- reach(x, y), seed(y, z).
          }
          .init forward = Closure
          .init backward = Closure
          forward.seed(x, y) :- edge(x, y).
          backward.seed(y, x) :- edge(x, y).
          backward.seed("z", "c").
          .decl out(x: symbol, y: symbol)
          .output out
          out(x, y) :- forward.reach(x, y), !backward.reach(x, y).
          .decl back(x: symbol, y: symbol)
          .output back
          back(x, y) :- backward.reach(x, y).
          """,
        %{"edge" => [["a", "b"], ["b", "c"]]},
        {:ok,
         %{
           "out" => [["a", "b"], ["a", "c"], ["b", "c"]],
           "back" => [["b", "a"], ["c", "a"], ["c", "b"], ["z", "a"], ["z", "b"], ["z", "c"]]
         }}
      ),
      c(
        "a type parameter is the type its instance gives, and its own where the instance gives none",
        ~w[component.parameter component.instance],
        [:component, :recursion],
        @graph <>
          """
          .decl weight(x: symbol, n: number) mutable
          .input weight
          .comp Carry {
            .type what = symbol
            .decl seed(x: symbol, w: what)
            .decl at(x: symbol, w: what)
            at(x, w) :- seed(x, w).
            at(y, w) :- at(x, w), edge(x, y).
          }
          .init named = Carry
          .init weighed = Carry
          named.seed(x, x) :- edge(x, _).
          weighed.seed(x, n) :- weight(x, n).
          .decl o(x: symbol, w: symbol)
          .output o
          o(x, w) :- named.at(x, w).
          .decl p(x: symbol, n: number)
          .output p
          p(x, n + 1) :- weighed.at(x, n).
          """,
        %{"edge" => [["a", "b"], ["b", "c"]], "weight" => [["a", 3]]},
        {:ok,
         %{
           "o" => [["a", "a"], ["b", "a"], ["b", "b"], ["c", "a"], ["c", "b"]],
           "p" => [["a", 4], ["b", 4], ["c", 4]]
         }},
        marks: [
          params: %{"Carry" => %{"what" => :default}},
          types: %{"weighed" => [{"what", :int32}]}
        ]
      ),
      c(
        "a component inherits its parent's statements, makes instances of its own, and shadows a global",
        ~w[component.scope lattice.read.test],
        [:component, :lattice],
        @graph <>
          """
          .decl limit(n: number)
          limit(99).
          .comp Walk {
            .decl step(x: symbol, y: symbol)
            .decl at(x: symbol, d: min<number>)
            at(y, d + 1) :- at(x, d), step(x, y), limit(n), d < n.
          }
          .comp Bounded : Walk {
            .decl limit(n: number)
            limit(2).
          }
          .comp Both {
            .init near = Bounded
            .init far = Walk
            .decl gap(x: symbol)
            gap(x) :- far.at(x, _), !near.at(x, _).
          }
          .init w = Both
          w.near.step(x, y) :- edge(x, y).
          w.far.step(x, y) :- edge(x, y).
          w.near.at("a", 0) :- edge("a", _).
          w.far.at("a", 0) :- edge("a", _).
          .decl out(x: symbol)
          .output out
          out(x) :- w.gap(x).
          .decl far(x: symbol, d: number)
          .output far
          far(x, d) :- w.far.at(x, d).
          """,
        %{"edge" => [["a", "b"], ["b", "c"], ["c", "d"], ["d", "e"]]},
        {:ok,
         %{
           "out" => [["d"], ["e"]],
           "far" => [["a", 0], ["b", 1], ["c", 2], ["d", 3], ["e", 4]]
         }}
      )
    ]
  end

  # ---------------------------------------------------------------------------
  # Inputs
  # ---------------------------------------------------------------------------

  defp inputs do
    [
      c(
        "a row that is not of its relation's columns is refused",
        ~w[input.refused],
        [:inputs],
        @graph <>
          """
          .decl out(x: symbol)
          .output out
          out(x) :- edge(x, _).
          """,
        %{"edge" => [["a", "b"], ["c"]]},
        {:refused, :bad_input}
      )
    ]
  end
end
