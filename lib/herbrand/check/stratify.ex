defmodule Herbrand.Check.Stratify do
  @moduledoc false

  # Stratification of a program's rules, as FlowLog's planner decides it:
  # no rule negates, and no aggregate reads, a relation that the rule's own
  # recursion derives.
  #
  # Rules depend on the rules that derive what they read. Rules that
  # depend on each other in a circle are evaluated together, to a
  # fixpoint, and inside such a circle a relation is still growing: its
  # absence cannot be read, nor its rows counted. A lattice column is how
  # a value is merged across a recursion, and a lattice relation may be
  # recursive.
  #
  # The graph here has a node for each rule and each relation (a rule
  # reads relations; a relation is derived by rules), which has the same
  # circles as the graph of rules alone and far fewer edges.

  alias Herbrand.Check.Normal

  @typedoc "A rule with the index it is known by."
  @type entry :: {non_neg_integer(), Normal.rule()}

  @typedoc """
  A fault: the rule at `rule` reads `relation` at `path`, negated or in
  an aggregate, inside the recursion that `chain` walks: each step is a
  rule and the relation it reads to reach the next, the last reaching
  the first rule's head.
  """
  @type fault :: %{
          kind: :negation | :aggregate,
          rule: non_neg_integer(),
          relation: String.t(),
          path: Normal.path(),
          chain: [{non_neg_integer(), String.t()}]
        }

  @typedoc """
  The rules' dependency graph: each node's edges (a rule reads
  relations, a relation is derived by rules), and the recursion each
  node on a circle belongs to, by a number. A node on no circle has no
  entry there.
  """
  @type graph :: %{
          edges: %{optional(graph_node()) => [graph_node()]},
          component: %{optional(graph_node()) => non_neg_integer()}
        }

  @type graph_node :: String.t() | {:rule, non_neg_integer()}

  @doc "The rules' dependency graph and its recursions."
  @spec graph([entry()]) :: graph()
  def graph(entries) do
    derived_by = derived_by(entries)

    edges =
      for {index, rule} <- entries, into: derived_by do
        {{:rule, index}, rule.body |> reads() |> Enum.map(&elem(&1, 1)) |> Enum.uniq()}
      end

    %{edges: edges, component: components(edges)}
  end

  @doc """
  Every rule that negates or aggregates over its own recursion, in rule
  order. `graph` is `graph/1` of the same rules, for a caller that has it.
  """
  @spec check([entry()], graph() | nil) :: [fault()]
  def check(entries, graph \\ nil) do
    %{edges: edges, component: component} = graph || graph(entries)

    for {index, rule} <- entries,
        {how, relation, path} <- reads(rule.body),
        how != :positive,
        inside = component[relation],
        inside != nil and component[{:rule, index}] == inside,
        uniq: true do
      %{
        kind: how,
        rule: index,
        relation: relation,
        path: path,
        chain: chain(index, relation, edges, component)
      }
    end
  end

  # A relation's node leads to the rules that derive it.
  defp derived_by(entries) do
    Enum.reduce(entries, %{}, fn {index, rule}, acc ->
      Map.update(acc, rule.relation, [{:rule, index}], &[{:rule, index} | &1])
    end)
  end

  # Each relation a body reads, with how: an aggregate's atoms count as
  # the aggregate's, negated or not.
  defp reads(body, inside \\ nil) do
    Enum.flat_map(body, fn
      {:atom, :positive, relation, _args, path} -> [{inside || :positive, relation, path}]
      {:atom, :negative, relation, _args, path} -> [{inside || :negation, relation, path}]
      {:aggregate, _var, _op, _target, inner, _path} -> reads(inner, :aggregate)
      {:compare, _op, _left, _right, _path} -> []
    end)
  end

  # ---------------------------------------------------------------------------
  # The circle a fault closes
  # ---------------------------------------------------------------------------

  # From the faulty rule through the relation it reads and back to the
  # rule, by the shortest way that stays in the recursion.
  defp chain(index, relation, edges, component) do
    start = {:rule, index}
    inside = component[start]

    path =
      search([[relation]], start, %{relation => true}, fn node ->
        for next <- Map.get(edges, node, []), component[next] == inside, do: next
      end)

    steps(path, index, relation)
  end

  # A breadth-first search over paths held newest node first.
  defp search([], _goal, _seen, _next), do: []

  defp search([[node | _] = path | rest], goal, seen, next) do
    if node == goal do
      Enum.reverse(path)
    else
      {paths, seen} =
        Enum.reduce(next.(node), {[], seen}, fn neighbor, {paths, seen} ->
          if is_map_key(seen, neighbor),
            do: {paths, seen},
            else: {[[neighbor | path] | paths], Map.put(seen, neighbor, true)}
        end)

      search(rest ++ Enum.reverse(paths), goal, seen, next)
    end
  end

  # The path alternates relation, rule, relation, ... and ends on the
  # faulty rule: each rule on the way derives the relation before it and
  # reads the one after it, the last of which the faulty rule derives.
  defp steps([_read | rest], index, relation) do
    middle =
      rest
      |> Enum.drop(-1)
      |> Enum.chunk_every(2)
      |> Enum.map(fn [{:rule, rule}, read] -> {rule, read} end)

    [{index, relation} | middle]
  end

  defp steps([], index, relation), do: [{index, relation}]

  # ---------------------------------------------------------------------------
  # Strongly connected components (Tarjan)
  # ---------------------------------------------------------------------------

  # The component of every node that is on a circle, by a number; a node
  # on none has no entry, so two such nodes are never "the same".
  defp components(edges) do
    state = %{index: %{}, low: %{}, stack: [], on: %{}, next: 0, component: %{}}

    edges
    |> Map.keys()
    |> Enum.reduce(state, fn node, state ->
      if is_map_key(state.index, node), do: state, else: visit(node, edges, state)
    end)
    |> Map.fetch!(:component)
  end

  defp visit(node, edges, state) do
    at = state.next

    state = %{
      state
      | index: Map.put(state.index, node, at),
        low: Map.put(state.low, node, at),
        stack: [node | state.stack],
        on: Map.put(state.on, node, true),
        next: at + 1
    }

    state =
      edges
      |> Map.get(node, [])
      |> Enum.reduce(state, fn next, state ->
        cond do
          not is_map_key(state.index, next) ->
            state = visit(next, edges, state)
            lower(state, node, state.low[next])

          is_map_key(state.on, next) ->
            lower(state, node, state.index[next])

          true ->
            state
        end
      end)

    if state.low[node] == at, do: close(node, edges, state), else: state
  end

  defp lower(state, node, value) do
    if value < state.low[node], do: put_in(state.low[node], value), else: state
  end

  # A component of one node is a circle only if the node reads itself.
  defp close(node, edges, state) do
    {members, [^node | stack]} = Enum.split_while(state.stack, &(&1 != node))
    members = [node | members]
    on = Map.drop(state.on, members)
    circle? = members != [node] or node in Map.get(edges, node, [])

    component =
      if circle?,
        do: Enum.reduce(members, state.component, &Map.put(&2, &1, state.index[node])),
        else: state.component

    %{state | stack: stack, on: on, component: component}
  end
end
