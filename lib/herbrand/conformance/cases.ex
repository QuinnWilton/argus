defmodule Herbrand.Conformance.Cases do
  @moduledoc """
  The hand-written cases of the conformance suite
  (`Herbrand.Conformance`): programs with the answers
  `docs/herbrand/semantics.md` gives them, each written against the
  sentences of the semantics it names.

  The cases are data, grouped here as the document is. A program is
  FlowLog text, which is the one written form every engine's tooling
  reads, and `Herbrand.Conformance.program/1` parses it.

  Where FlowLog's generic engine is known to answer otherwise than the
  semantics, the case says so (`flowlog:`): what it answers, and why.
  That is a pin on the engine (`t:Herbrand.Conformance.Case.pin/0`), not
  a case left out.
  """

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

  # A case. `flowlog: {answer, why}` pins FlowLog's generic engine to an
  # answer that is not the semantics', and `wrap: true` says the
  # reference engine gives that answer when it wraps arithmetic.
  defp c(name, rules, features, program, inputs, expect, opts \\ []) do
    pins =
      case Keyword.get(opts, :flowlog) do
        nil ->
          %{}

        {answer, why} ->
          reference = if Keyword.get(opts, :wrap, false), do: [overflow: :wrap], else: []
          %{flowlog_generic: %{answer: answer, why: why, reference: reference}}
      end

    %Case{
      name: name,
      rules: rules,
      features: features,
      program: program,
      inputs: inputs,
      expect: expect,
      pins: pins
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
      limits() ++
      components() ++
      inputs()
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
        [:facts, :extends_input],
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
        {:rejected, "H040"}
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
        {:rejected, "H041"}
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
        {:ok, %{"out" => [["a", 0], ["a", 1], ["b", 0], ["b", 1], ["c", 0], ["c", 1]]}},
        flowlog:
          {:refuses,
           "FlowLog's planner fails on this rule with an internal error " <>
             "(\"dedup: transformations form a cycle\")"}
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
        {:rejected, "H034"}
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
        {:ok, %{"out" => [["b"]], "first" => [["b"]], "second" => [[2]], "either" => [["b"]]}},
        flowlog:
          {{:ok,
            %{
              "out" => [["a"], ["b"]],
              "first" => [["a"], ["b"]],
              "second" => [[2]],
              "either" => [["a"], ["b"]]
            }},
           "FlowLog writes a bound value in place of its variable, for one head and one " <>
             "alternative at a time, and never computes one that those do not read"}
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
          """,
        %{"s" => [["a"]], "n" => [[1]]},
        {:ok, %{"out" => [[5, "any"]]}},
        flowlog:
          {{:ok, %{"out" => []}},
           "FlowLog's planner shares the join of `s` and `n` between the two rules, and " <>
             "the rule that only tests it for a row reads it after the other's " <>
             "`to_number`, which has a value for no row here"}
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
    why = "FlowLog wraps: checked arithmetic is not in the fork yet"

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
         }},
        flowlog:
          {{:ok,
            %{
              "add" => [[min, min + 1], [0, 1], [max, min]],
              "sub" => [[min, max], [0, -1], [max, max - 1]],
              "mul" => [[min, 0], [0, 0], [max, -2]]
            }}, why},
        wrap: true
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
        {:ok, %{"d" => [[3, -3]], "r" => [[min, 0], [3, 0]]}},
        flowlog: {{:ok, %{"d" => [[min, min], [3, -3]], "r" => [[min, 0], [3, 0]]}}, why},
        wrap: true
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
         }},
        flowlog:
          {{:ok,
            %{
              "up" => [[max, max + 1], [9_223_372_036_854_775_807, -9_223_372_036_854_775_808]],
              "byte_up" => [[0, 1], [255, 0]],
              "byte_down" => [[0, 255], [255, 254]]
            }}, why},
        wrap: true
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
        {:ok, %{"narrow" => [], "wide" => [["a", max + 1]], "counted" => [[4_294_967_297]]}},
        flowlog:
          {{:ok,
            %{
              "narrow" => [["a", min]],
              "wide" => [["a", max + 1]],
              "counted" => [[4_294_967_297]]
            }}, why},
        wrap: true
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
        {:ok, %{"shifted" => [[5, 10]]}},
        flowlog: {{:ok, %{"shifted" => [[5, 10], [1_073_741_824, min]]}}, why},
        wrap: true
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
        {:ok, %{"total" => []}},
        flowlog: {{:ok, %{"total" => [[min]]}}, why},
        wrap: true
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
        {:ok, %{"pw" => [[-2, min], [1, 1]]}},
        flowlog: {{:ok, %{"pw" => [[-2, min], [1, 1], [2, min], [3, 1_264_544_299]]}}, why},
        wrap: true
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
        {:rejected, "H042"},
        flowlog:
          {:diverges,
           "FlowLog does not hold a program to monotone lattice reads, and no round of " <>
             "this one equals the one before it"}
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
        {:rejected, "H042"},
        flowlog:
          {{:ok,
            %{
              "dist" => [["a", 0], ["b", 1], ["c", 2], ["d", 3]],
              "seen" => [["a", 0], ["b", 1], ["c", 2], ["d", 3]]
            }},
           "FlowLog does not hold a program to monotone lattice reads, and its rounds " <>
             "settle on this one"}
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
        {:rejected, "H042"},
        flowlog:
          {:diverges,
           "FlowLog does not hold a program to monotone lattice reads, and no round of " <>
             "this one equals the one before it"}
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
        [:limit, :extends_input],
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
        {:ok, %{"dist" => [["a", 0], ["b", 1], ["c", 2], ["d", 3]]}},
        flowlog:
          {{:limit, "dist", 4},
           "FlowLog counts a replaced row's successor before it uncounts the row, " <>
             "so a lattice relation at its limit trips as a value improves"}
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
