defmodule Herbrand.Test.LimitCases do
  @moduledoc """
  Programs in which two values under one id make a solve pass a limit
  the definition stays within, one for each place the limit sits: on
  the relation a recursion builds a limited type's values into, with
  the two values met below the recursion (`Below`) and built by it
  (`Within`), and on a relation of the program's own (`Budget`).

  Each has inputs for which the definition answers rows (`rows/1`), an
  id width and a salt at which exactly the two values that matter share
  an id (`values/1`), and inputs for which the definition passes the
  limit itself (`past/1`). `Herbrand.ValuesLimitsTest` holds the
  reference engine to them, and where there is a FlowLog engine it is
  held to the same.
  """

  alias Herbrand.Link
  alias Herbrand.Reference
  alias Herbrand.Values

  defmodule Below do
    @moduledoc false
    use Herbrand.Rules

    type where :: at(site: symbol)
    type chain :: stop() | link(next: chain), limit: 2

    relation held(where: where), mode: :mutable
    input held
    relation seen(site: symbol), mode: :mutable
    input seen
    relation deep(depth: number), mode: :mutable
    input deep

    relation made(where: where)
    rule made({:at, s}), do: seen(s)

    # Joined on the value, below the recursion: a built value under a
    # given one's id starts a recursion the definition never enters.
    relation start(depth: number)

    rule start(d) do
      made(w)
      held(w)
      deep(d)
    end

    relation grown(chain: chain, depth: number)
    output grown
    rule grown({:stop}, d), do: start(d)

    rule grown({:link, c}, d - 1) do
      grown(c, d)
      d > 0
    end
  end

  defmodule Within do
    @moduledoc false
    use Herbrand.Rules

    type path :: empty() | via(site: symbol, rest: path), limit: 3

    relation edge(from: symbol, to: symbol), mode: :mutable
    input edge
    relation extra(site: symbol), mode: :mutable
    input extra

    relation walk(node: symbol, path: path)
    output walk
    relation meet(path: path)

    rule walk("a", {:empty}), do: edge("a", _)

    rule walk(b, {:via, b, {:empty}}) do
      walk(a, {:empty})
      edge(a, b)
    end

    # Joined on the value, inside the recursion that builds it: no path
    # ends at two nodes, and two paths under one id do.
    rule meet(p) do
      walk(a, p)
      walk(b, p)
      a != b
    end

    rule walk("x", {:via, s, p}) do
      meet(p)
      extra(s)
    end
  end

  defmodule Budget do
    @moduledoc false
    use Herbrand.Rules

    type where :: at(site: symbol)

    relation held(func: symbol, where: where), mode: :mutable
    input held
    relation seen(func: symbol, site: symbol), mode: :mutable
    input seen

    relation made(func: symbol, where: where)
    rule made(f, {:at, s}), do: seen(f, s)

    relation pairs(func: symbol, other: symbol)
    output pairs
    limit pairs, 1

    rule pairs(f, g) do
      made(f, w)
      held(g, w)
    end
  end

  @typedoc "Which program: where its limit sits, and where the two values meet."
  @type name :: :below | :within | :budget

  @doc "Every case."
  @spec names() :: [name(), ...]
  def names, do: [:below, :within, :budget]

  @doc "The case's program, linked."
  @spec program(name()) :: Herbrand.IR.Program.t()
  def program(:below), do: Link.link!(Below)
  def program(:within), do: Link.link!(Within)
  def program(:budget), do: Link.link!(Budget)

  @doc "Inputs for which the definition answers rows, within the limit."
  @spec rows(name()) :: Reference.rows()
  def rows(:below),
    do: %{"held" => [[{:at, "s2"}]], "seen" => [["s1"]], "deep" => [[3]]}

  def rows(:within),
    do: %{"edge" => [["a", "b"], ["a", "c"]], "extra" => [["s1"], ["s2"]]}

  def rows(:budget),
    do: %{"held" => [["g1", {:at, "s2"}], ["g2", {:at, "s2"}]], "seen" => [["f", "s1"]]}

  @doc "Inputs for which the definition passes the limit itself."
  @spec past(name()) :: Reference.rows()
  def past(:below),
    do: %{"held" => [[{:at, "s1"}]], "seen" => [["s1"]], "deep" => [[3]]}

  def past(:within) do
    %{"edge" => [["a", "b"], ["a", "c"], ["a", "d"]], "extra" => []}
  end

  def past(:budget) do
    %{"held" => [["g0", {:at, "s1"}], ["g1", {:at, "s1"}]], "seen" => [["f", "s1"]]}
  end

  @doc "What the definition answers for `past/1`."
  @spec passed(name()) :: {:bound, String.t()} | {:limit, map()}
  def passed(:below), do: {:bound, "chain"}
  def passed(:within), do: {:bound, "path"}
  def passed(:budget), do: {:limit, %{relation: "pairs", limit: 1}}

  @doc "The type in which `rows/1`'s two values share an id at `values/1`."
  @spec collides(name()) :: String.t()
  def collides(:below), do: "where"
  def collides(:within), do: "path"
  def collides(:budget), do: "where"

  @doc """
  An id width and a salt at which the case's two values share an id and
  no other values of the solve do.
  """
  @spec values(name()) :: [Values.id_option()]
  def values(:below) do
    salted(:below, 3, [{"where", [{:at, "s1"}, {:at, "s2"}]}], [
      {"chain", [{:stop}, {:link, {:stop}}, {:link, {:link, {:stop}}}]}
    ])
  end

  def values(:within) do
    empty = {:empty}

    salted(:within, 3, [{"path", [{:via, "b", empty}, {:via, "c", empty}]}], [
      {"path", [empty, {:via, "b", empty}]}
    ])
  end

  def values(:budget),
    do: salted(:budget, 2, [{"where", [{:at, "s1"}, {:at, "s2"}]}], [])

  defp salted(name, bits, together, apart) do
    program = program(name)

    ids = fn type, values, salt ->
      Enum.map(values, &Values.id(&1, Values.type(program, type, salt: salt, bits: bits)))
    end

    salt =
      Enum.find(0..10_000, fn salt ->
        Enum.all?(together, fn {type, values} ->
          length(Enum.uniq(ids.(type, values, salt))) == 1
        end) and
          Enum.all?(apart, fn {type, values} ->
            ids = ids.(type, values, salt)
            length(Enum.uniq(ids)) == length(ids)
          end)
      end)

    [bits: bits, salt: salt]
  end
end
