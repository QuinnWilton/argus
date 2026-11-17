defmodule Herbrand.Graph do
  @moduledoc false

  # A graph of anything by what each node reads: the strongly connected
  # components, and what is reached from where. The checker's
  # recursions, the reference engine's strata and the constructor
  # pass's levels are all the components of the relations' graph, and
  # are found here once.

  @typedoc "Each node's successors. A node with none may be left out."
  @type edges(node) :: %{optional(node) => [node]}

  @doc """
  The strongly connected components of `nodes` and what they reach
  (Tarjan's algorithm), each after every component it reads. Nodes are
  taken in their order, so the answer is the same for the same graph.
  A component's members are in no order of note.
  """
  @spec components([node], edges(node)) :: [[node, ...]] when node: term()
  def components(nodes, edges) when is_list(nodes) and is_map(edges) do
    state = %{next: 0, stack: [], on: %{}, index: %{}, low: %{}, found: []}

    nodes
    |> Enum.sort()
    |> Enum.reduce(state, fn node, state ->
      if is_map_key(state.index, node), do: state, else: connect(node, edges, state)
    end)
    |> Map.fetch!(:found)
    |> Enum.reverse()
  end

  defp connect(node, edges, state) do
    at = state.next

    state = %{
      state
      | next: at + 1,
        index: Map.put(state.index, node, at),
        low: Map.put(state.low, node, at),
        stack: [node | state.stack],
        on: Map.put(state.on, node, true)
    }

    state =
      edges
      |> Map.get(node, [])
      |> Enum.reduce(state, fn read, state ->
        cond do
          not is_map_key(state.index, read) ->
            state = connect(read, edges, state)
            lower(state, node, state.low[read])

          is_map_key(state.on, read) ->
            lower(state, node, state.index[read])

          true ->
            state
        end
      end)

    if state.low[node] == at do
      {members, [^node | stack]} = Enum.split_while(state.stack, &(&1 != node))
      members = [node | members]
      %{state | stack: stack, on: Map.drop(state.on, members), found: [members | state.found]}
    else
      state
    end
  end

  defp lower(state, node, low), do: %{state | low: Map.update!(state.low, node, &min(&1, low))}

  @doc """
  Whether a component is a recursion: it has several members, or its
  one member reads itself.
  """
  @spec recursive?([node, ...], edges(node)) :: boolean() when node: term()
  def recursive?([node], edges), do: node in Map.get(edges, node, [])
  def recursive?([_, _ | _], _edges), do: true

  @doc "Every node among `from` and what they reach, at any depth."
  @spec reachable([node], edges(node)) :: %{node => true} when node: term()
  def reachable(from, edges) when is_list(from) and is_map(edges), do: reach(from, edges, %{})

  defp reach([], _edges, seen), do: seen
  defp reach([node | rest], edges, seen) when is_map_key(seen, node), do: reach(rest, edges, seen)

  defp reach([node | rest], edges, seen),
    do: reach(Map.get(edges, node, []) ++ rest, edges, Map.put(seen, node, true))

  @doc "Whether `target` is among `from` or what they reach."
  @spec reaches?([node], node, edges(node)) :: boolean() when node: term()
  def reaches?(from, target, edges), do: is_map_key(reachable(from, edges), target)
end
