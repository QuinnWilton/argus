defmodule Herbrand.Pass.Bind do
  @moduledoc false

  # Reads a member that a binding alone fills as the relation it is
  # given.
  #
  # `instance walk = Reach, edge: calls` gives the component's `edge`
  # the rows of `calls`: it means the rule
  #
  #     rule walk.edge(from, to), do: calls(from, to)
  #
  # (`docs/herbrand/semantics.md`, "Programs"), and an elaborated
  # program holds that rule (`Herbrand.Elaborated`). Any engine can
  # solve it as it stands. Solved so, each binding costs a relation
  # that copies another, so for an engine that does not ask for the
  # rules the pass has the instance read `calls` itself wherever the
  # rule is all `walk.edge` has: no other rule and no fact derives it,
  # it is no input, no output and has no limit, and neither relation
  # has a lattice or witness column or a preference. `walk.edge` then
  # holds exactly the rows of `calls` in every solve, so an atom of one
  # is an atom of the other wherever it stands, under `not` and in an
  # aggregate too. The rule and the member's declaration are gone from
  # such a program, and nothing can ask for `walk.edge` by name. Any
  # other binding keeps its rule.

  alias Herbrand.Elaborated
  alias Herbrand.IR
  alias Herbrand.Program

  import Herbrand.Name, only: [key: 1]

  @doc "The feature the pass lowers."
  @spec feature() :: :bindings
  def feature, do: :bindings

  @doc """
  The program with each member that a binding alone fills read as the
  relation it is given, and where each of its statements came from.
  `bindings` are the elaborated program's.
  """
  @spec lower(IR.Program.t(), [Elaborated.binding()]) :: {IR.Program.t(), Herbrand.Pass.sources()}
  def lower(%IR.Program{statements: statements} = program, bindings) do
    given = given(statements, bindings)

    if given == %{} do
      {program, Enum.to_list(0..(length(statements) - 1)//1)}
    else
      # A member may be given a member that is given a relation in turn.
      target = fn name -> follow(name, given) end
      gone? = fn name -> is_map_key(given, key(name)) end

      {statements, sources} =
        statements
        |> Enum.with_index()
        |> Enum.flat_map(fn
          {%IR.Relation{name: name, demand: demand} = relation, index} ->
            cond do
              gone?.(name) -> []
              demand == nil -> [{relation, index}]
              true -> [{%{relation | demand: {target.(elem(demand, 0)), elem(demand, 1)}}, index}]
            end

          {%IR.Rule{heads: heads} = rule, index} ->
            if Enum.any?(heads, &gone?.(&1.relation)),
              do: [],
              else: [{Program.rename(rule, target), index}]

          entry ->
            [entry]
        end)
        |> Enum.unzip()

      {%IR.Program{statements: statements}, sources}
    end
  end

  defp follow(name, given) do
    case given[key(name)] do
      nil -> name
      next -> follow(next, given)
    end
  end

  # The members a binding alone fills, each by its key with the
  # relation it is given.
  defp given(_statements, []), do: %{}

  defp given(statements, bindings) do
    plain =
      for %IR.Relation{name: name} = relation <- statements,
          into: %{},
          do: {key(name), plain?(relation)}

    derived =
      Enum.frequencies(
        for %IR.Rule{heads: heads} <- statements,
            %IR.Atom{relation: relation} <- heads,
            do: key(relation)
      )

    stated =
      for %struct{relation: relation} <- statements,
          struct in [IR.Fact, IR.Input, IR.Output, IR.Limit],
          into: %{},
          do: {key(relation), true}

    given =
      for {bound, to} <- bindings,
          key = key(bound),
          plain[key] == true,
          plain[key(to)] == true,
          derived[key] == 1,
          not is_map_key(stated, key),
          into: %{},
          do: {key, to}

    # Members given one another in a ring hold no row and keep their
    # rules, which say so.
    Map.reject(given, fn {key, _to} -> ring?(key, given, []) end)
  end

  defp ring?(key, given, seen) do
    case given do
      %{^key => to} -> key in seen or ring?(key(to), given, [key | seen])
      _ -> false
    end
  end

  defp plain?(%IR.Relation{fields: fields, prefer: prefer}) do
    prefer == nil and
      Enum.all?(fields, fn
        %IR.Field{type: {lattice, _type}} when lattice in [:min, :max, :witness] -> false
        %IR.Field{} -> true
      end)
  end
end
