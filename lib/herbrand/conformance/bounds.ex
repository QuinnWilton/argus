defmodule Herbrand.Conformance.Bounds do
  @moduledoc false

  # The conformance cases of bounds: a list type's `max:` and a union or
  # list type's `bound:` (`docs/herbrand/semantics.md`, "Bounds").
  #
  # Each case's program is a rule module defined here, as the cases of
  # values are (`Herbrand.Conformance.Values`).

  alias Herbrand.Conformance.Case

  defmodule Base do
    @moduledoc false
    use Herbrand.Rules, library: true

    input n(x: number)
    input edge(x: symbol, y: symbol)
  end

  defmodule Walk do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type names :: list(symbol, max: 3)

    relation path(at: symbol, seen: names)
    output path

    rule path(a, []), do: edge(a, _)

    rule path(b, [a | seen]) do
      path(a, seen)
      edge(a, b)
    end
  end

  defmodule Trail do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type trail :: start(at: symbol) | step(at: symbol, before: trail), bound: 4

    relation went(at: symbol, how: trail)
    output went

    rule went("n1", {:start, "n1"}), do: edge("n1", _)

    rule went(b, {:step, b, how}) do
      went(a, how)
      edge(a, b)
    end
  end

  # A value that holds the one before it twice: one new value a round,
  # each of twice the parts.
  defmodule Doubled do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type tree :: leaf() | fork(left: tree, right: tree), bound: 8

    relation grown(tree: tree)
    relation any(x: number)
    output any

    rule grown({:leaf}), do: n(_)
    rule grown({:fork, t, t}), do: grown(t)
    rule any(x), do: n(x) and grown(_)
  end

  defmodule Said do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type flag :: yes() | no(), bound: 1

    relation said(x: number, flag: flag)
    output said

    rule said(x, {:yes}), do: n(x)

    rule said(x, {:no}) do
      n(x)
      x > 100
    end
  end

  defmodule Boxed do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type box :: box(text: symbol), bound: 1

    relation boxed(box: box, number: number)
    output boxed

    rule boxed({:box, text}, to_number(text)), do: edge(text, _)
  end

  defmodule Tagged do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type tags :: list(symbol, max: 2)
    type item :: item(name: symbol, tags: tags)

    relation tagged(item: item)
    output tagged

    rule tagged({:item, name, [a, b]}) do
      edge(name, a)
      edge(name, b)
      a < b
    end

    rule tagged({:item, name, [a, b, c]}) do
      edge(name, a)
      edge(name, b)
      edge(name, c)
      a < b
      b < c
    end
  end

  defmodule Stated do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type duo :: list(symbol, max: 2)

    relation held(names: duo)
    output held
    relation seen(x: number)
    output seen

    fact held(["a", "b", "c"])
    rule seen(x), do: n(x)
  end

  defmodule Counted do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type letters :: list(symbol), bound: 2

    relation spelled(x: number, letters: letters)
    output spelled

    fact spelled(0, ["a"])
    rule spelled(x, []), do: n(x)

    rule spelled(x, ["b", "a"]) do
      n(x)
      x > 1
    end
  end

  defmodule Preferred do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type pick :: pick(x: number), bound: 2

    relation chosen(key: symbol, pick: pick), prefer: [by: [:key]]
    output chosen

    rule chosen("k", {:pick, x}), do: n(x)
    rule chosen("k", {:pick, x + 100}), tier: 1, do: n(x)
  end

  defmodule Witnessed do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type key :: key(x: symbol), bound: 2

    relation best(key: key, cost: min(number), via: witness(symbol))
    output best

    rule best({:key, a}, 1, b), do: edge(a, b)
  end

  defmodule Levels do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type token :: token(x: number), bound: 2

    relation first(token: token)
    output first
    relation skipped(x: number)
    relation second(token: token)
    output second

    rule first({:token, x}) do
      n(x)
      x < 10
    end

    rule skipped(x) do
      n(x)
      not first({:token, x})
    end

    rule second({:token, x + 1000}), do: skipped(x)
  end

  defmodule Kept do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type shape :: circle(r: number) | square(side: number)

    relation drawn(shape: shape)
    relation sized(x: number)
    relation out(x: number)
    output out

    limit sized, 1

    fact sized(1)
    fact sized(2)

    rule drawn({:circle, x}), do: n(x)
    rule sized(x), do: drawn({:square, x})
    rule out(x), do: sized(x)

    # An engine hosts a program that reads an input, and the rule above
    # is left out with everything it read.
    relation seen(x: number)
    output seen
    rule seen(x), do: n(x)
  end

  defmodule GivenWalk do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type names :: list(symbol, max: 3)

    input from(at: symbol, seen: names)
    relation path(at: symbol, seen: names)
    output path

    rule path(a, seen), do: from(a, seen)

    rule path(b, [a | seen]) do
      path(a, seen)
      edge(a, b)
    end
  end

  defmodule GivenTrail do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type trail :: start(at: symbol) | step(at: symbol, before: trail), bound: 4

    input from(at: symbol, how: trail)
    relation went(at: symbol, how: trail)
    output went

    rule went(a, how), do: from(a, how)

    rule went(b, {:step, b, how}) do
      went(a, how)
      edge(a, b)
    end
  end

  defmodule GivenUnread do
    @moduledoc false
    use Herbrand.Rules

    include Herbrand.Conformance.Bounds.Base

    type names :: list(symbol, max: 2)

    input unread(seen: names)
    relation seen(x: number)
    output seen

    rule seen(x), do: n(x)
  end

  defp c(name, rules, features, module, inputs, expect) do
    %Case{
      name: name,
      rules: rules,
      features: [:values | features],
      program: module,
      inputs: inputs,
      expect: expect
    }
  end

  defp chain(count), do: for(i <- 1..count//1, do: ["n#{i}", "n#{i + 1}"])

  @doc "Every case of bounds."
  @spec all() :: [Case.t()]
  def all do
    [
      c(
        "a list at its bound is built as any other",
        ~w[bound.max],
        [:lists, :recursion],
        Walk,
        %{"n" => [], "edge" => chain(3)},
        {:ok,
         %{
           "path" => [
             ["n1", []],
             ["n2", []],
             ["n2", ["n1"]],
             ["n3", []],
             ["n3", ["n2"]],
             ["n3", ["n2", "n1"]],
             ["n4", ["n3"]],
             ["n4", ["n3", "n2"]],
             ["n4", ["n3", "n2", "n1"]]
           ]
         }}
      ),
      c(
        "a value that holds another twice is one value a round, and its type's bound ends the solve",
        ~w[bound.recursion bound.answer],
        [:recursion],
        Doubled,
        %{"n" => [[1]], "edge" => []},
        {:bound, "tree"}
      ),
      c(
        "a list one past its bound ends the solve, which names the type and answers no output",
        ~w[bound.max bound.answer],
        [:lists, :recursion],
        Walk,
        %{"n" => [], "edge" => chain(4)},
        {:bound, "names"}
      ),
      c(
        "a recursion that would lengthen a list for ever ends at the list's bound",
        ~w[bound.recursion],
        [:lists, :recursion],
        Walk,
        %{"n" => [], "edge" => [["a", "b"], ["b", "a"]]},
        {:bound, "names"}
      ),
      c(
        "a given list at its bound is a value, and a rule that would lengthen it ends the solve",
        ~w[bound.max bound.built value.given],
        [:lists, :recursion, :inputs],
        GivenWalk,
        %{"n" => [], "edge" => [["n3", "n4"]], "from" => [["n3", ["n2", "n1", "n0"]]]},
        {:bound, "names"}
      ),
      c(
        "a given list within its bound is lengthened to it",
        ~w[bound.max value.given],
        [:lists, :recursion, :inputs],
        GivenWalk,
        %{"n" => [], "edge" => [["n3", "n4"]], "from" => [["n3", ["n2", "n1"]]]},
        {:ok, %{"path" => [["n3", ["n2", "n1"]], ["n4", ["n3", "n2", "n1"]]]}}
      ),
      c(
        "a given list past its bound ends the solve as a built one does",
        ~w[bound.max bound.built bound.answer],
        [:lists, :recursion, :inputs],
        GivenWalk,
        %{"n" => [], "edge" => [], "from" => [["n4", ["n3", "n2", "n1", "n0"]]]},
        {:bound, "names"}
      ),
      c(
        "given values count toward their type's limit at every depth, with the values rules build",
        ~w[bound.limit bound.built value.given],
        [:recursion, :inputs],
        GivenTrail,
        %{
          "n" => [],
          "edge" => [["n3", "n4"], ["n4", "n5"]],
          "from" => [["n3", {:step, "n3", {:step, "n2", {:start, "n1"}}}]]
        },
        {:bound, "trail"}
      ),
      c(
        "given values at their type's limit, one of them built again by a rule, are solved",
        ~w[bound.limit bound.built value.given],
        [:recursion, :inputs],
        GivenTrail,
        %{
          "n" => [],
          "edge" => [["n2", "n3"]],
          "from" => [
            ["n2", {:step, "n2", {:start, "n1"}}],
            ["n3", {:step, "n3", {:step, "n2", {:start, "n1"}}}],
            ["n9", {:start, "n9"}]
          ]
        },
        {:ok,
         %{
           "went" => [
             ["n2", {:step, "n2", {:start, "n1"}}],
             ["n3", {:step, "n3", {:step, "n2", {:start, "n1"}}}],
             ["n9", {:start, "n9"}]
           ]
         }}
      ),
      c(
        "an input no output depends on gives the solve no value",
        ~w[bound.built input.unread],
        [:lists, :inputs],
        GivenUnread,
        %{"n" => [[1]], "edge" => [], "unread" => [[["a", "b", "c"]]]},
        {:ok, %{"seen" => [[1]]}}
      ),
      c(
        "a type at its limit is solved as any other",
        ~w[bound.limit],
        [:recursion],
        Trail,
        %{"n" => [], "edge" => chain(3)},
        {:ok,
         %{
           "went" => [
             ["n1", {:start, "n1"}],
             ["n2", {:step, "n2", {:start, "n1"}}],
             ["n3", {:step, "n3", {:step, "n2", {:start, "n1"}}}],
             ["n4", {:step, "n4", {:step, "n3", {:step, "n2", {:start, "n1"}}}}]
           ]
         }}
      ),
      c(
        "one value past a type's limit ends the solve, which names the type",
        ~w[bound.limit bound.answer],
        [:recursion],
        Trail,
        %{"n" => [], "edge" => chain(4)},
        {:bound, "trail"}
      ),
      c(
        "a recursion that would build values for ever ends at their type's limit",
        ~w[bound.recursion],
        [:recursion],
        Trail,
        %{"n" => [], "edge" => [["n1", "n2"], ["n2", "n1"]]},
        {:bound, "trail"}
      ),
      c(
        "a term of constants is built where its rule derives a row, and nowhere else",
        ~w[bound.built],
        [],
        Said,
        %{"n" => [[1]], "edge" => []},
        {:ok, %{"said" => [[1, {:yes}]]}}
      ),
      c(
        "two terms of constants that two rules derive are two values",
        ~w[bound.built bound.limit],
        [],
        Said,
        %{"n" => [[1], [200]], "edge" => []},
        {:bound, "flag"}
      ),
      c(
        "a head with no value for a binding builds no value from it",
        ~w[bound.built partial.no-row],
        [:partial],
        Boxed,
        %{"n" => [], "edge" => [["five", "-"], ["5", "-"]]},
        {:ok, %{"boxed" => [[{:box, "5"}, 5]]}}
      ),
      c(
        "every row a rule derives builds its values",
        ~w[bound.built],
        [:partial],
        Boxed,
        %{"n" => [], "edge" => [["five", "-"], ["5", "-"], ["2", "-"]]},
        {:bound, "box"}
      ),
      c(
        "a list inside a value is held to its own type's bound",
        ~w[bound.max],
        [:lists],
        Tagged,
        %{"n" => [], "edge" => [["x", "p"], ["x", "q"], ["y", "p"]]},
        {:ok, %{"tagged" => [[{:item, "x", ["p", "q"]}]]}}
      ),
      c(
        "a list past its bound inside a value of a type with no bound ends the solve",
        ~w[bound.max],
        [:lists],
        Tagged,
        %{"n" => [], "edge" => [["x", "p"], ["x", "q"], ["x", "r"]]},
        {:bound, "tags"}
      ),
      c(
        "a fact that states a list past its bound ends every solve",
        ~w[bound.built bound.max],
        [:lists, :facts],
        Stated,
        %{"n" => [[1]], "edge" => []},
        {:bound, "duo"}
      ),
      c(
        "the empty list is no value built, and a fact's list is one",
        ~w[bound.built bound.limit],
        [:lists, :facts],
        Counted,
        %{"n" => [[1]], "edge" => []},
        {:ok, %{"spelled" => [[0, ["a"]], [1, []]]}}
      ),
      c(
        "a list is its head and a list, and each list is a value of the type",
        ~w[bound.built],
        [:lists, :facts],
        Counted,
        %{"n" => [[2]], "edge" => []},
        {:ok, %{"spelled" => [[0, ["a"]], [2, []], [2, ["b", "a"]]]}}
      ),
      c(
        "a row that an earlier tier's row displaces built its values",
        ~w[bound.built prefer.keeps],
        [:prefer],
        Preferred,
        %{"n" => [[1]], "edge" => []},
        {:ok, %{"chosen" => [["k", {:pick, 1}]]}}
      ),
      c(
        "values of displaced rows count toward their type's limit",
        ~w[bound.built bound.limit],
        [:prefer],
        Preferred,
        %{"n" => [[1], [2]], "edge" => []},
        {:bound, "pick"}
      ),
      c(
        "a witness relation's keys are values built once each",
        ~w[bound.limit witness.keeps],
        [:witness, :lattice],
        Witnessed,
        %{"n" => [], "edge" => [["p", "y"], ["p", "x"], ["q", "z"]]},
        {:ok, %{"best" => [[{:key, "p"}, 1, "x"], [{:key, "q"}, 1, "z"]]}}
      ),
      c(
        "a witness relation's keys count toward their type's limit",
        ~w[bound.limit],
        [:witness, :lattice],
        Witnessed,
        %{"n" => [], "edge" => [["p", "x"], ["q", "z"], ["r", "z"]]},
        {:bound, "key"}
      ),
      c(
        "values built before a negation and after it are counted together",
        ~w[bound.limit],
        [:negation],
        Levels,
        %{"n" => [[1], [20]], "edge" => []},
        {:ok, %{"first" => [[{:token, 1}]], "second" => [[{:token, 1020}]]}}
      ),
      c(
        "a type's limit is reached by the values of every stratum",
        ~w[bound.limit],
        [:negation],
        Levels,
        %{"n" => [[1], [20], [30]], "edge" => []},
        {:bound, "token"}
      ),
      c(
        "a relation with a rule that can match no value is still held to its limit",
        ~w[limit.derived],
        [:limit, :facts],
        Kept,
        %{"n" => [[1]], "edge" => []},
        {:limit, "sized", 1}
      )
    ]
  end
end
