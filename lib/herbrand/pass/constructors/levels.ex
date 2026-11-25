defmodule Herbrand.Pass.Constructors.Levels do
  @moduledoc false

  # The level of each relation an output depends on, and which relations
  # are in a recursion (`Herbrand.Pass.Constructors`, "Constructor
  # relations are split by level").

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.Graph
  alias Herbrand.IR

  # The relations an output depends on, and each one's level.
  @doc false
  @spec levels(IR.Program.t(), %{String.t() => IR.Relation.t()}) ::
          {live :: %{String.t() => true}, level :: %{String.t() => non_neg_integer()},
           recursive :: %{String.t() => non_neg_integer()}}
  def levels(%IR.Program{statements: statements}, relations) do
    edges =
      for %IR.Rule{heads: heads, body: body} <- statements,
          reads = body |> IR.body_references() |> Enum.map(fn {how, r} -> {how, key(r)} end),
          %IR.Atom{relation: head} <- heads,
          reduce: %{} do
        acc -> Map.update(acc, key(head), reads, &(reads ++ &1))
      end

    read = Map.new(edges, fn {relation, reads} -> {relation, Enum.map(reads, &elem(&1, 1))} end)
    live = Graph.reachable(for(%IR.Output{relation: name} <- statements, do: key(name)), read)
    components = Graph.components(Map.keys(live), read)

    of =
      for {members, at} <- Enum.with_index(components),
          member <- members,
          into: %{},
          do: {member, at}

    complete? = fn read -> settles?(relations[read]) end

    # Components come dependencies first, so a read's level is known.
    level =
      Enum.reduce(components, %{}, fn members, level ->
        own = of[hd(members)]

        steps =
          for member <- members,
              {how, read} <- Map.get(edges, member, []),
              is_map_key(of, read) do
            outside? = of[read] != own
            step? = how != :positive or (outside? and complete?.(read))

            if step? and not outside? do
              raise Herbrand.Pass.Error,
                    "`#{member}` reads `#{read}` in a negation or an aggregate inside its own " <>
                      "recursion: the program does not check (`Herbrand.Check`)"
            end

            if outside?, do: Map.fetch!(level, read) + if(step?, do: 1, else: 0), else: 0
          end

        at = Enum.max([0 | steps])
        Enum.reduce(members, level, &Map.put(&2, &1, at))
      end)

    {live, level, recursions(components, edges, of)}
  end

  # The relations in a recursion, each with its component: one that
  # reads itself, at once or through others.
  defp recursions(components, edges, of) do
    for members <- components,
        match?([_, _ | _], members) or
          Enum.any?(Map.get(edges, hd(members), []), fn {_how, read} -> read == hd(members) end),
        member <- members,
        into: %{},
        do: {member, of[member]}
  end

  # Whether a relation's rows are final only once its recursion is
  # done: a lattice, or one with a preference. A rule that reads one
  # from outside its recursion is a level later (`levels/2`), and no
  # value is built from one's rows at its own level.
  @doc false
  @spec settles?(IR.Relation.t() | nil) :: boolean()
  def settles?(%IR.Relation{prefer: by}) when by != nil, do: true

  def settles?(%IR.Relation{fields: fields}),
    do: Enum.any?(fields, &match?({kind, _} when kind in [:min, :max], &1.type))

  def settles?(nil), do: false
end
