defmodule Herbrand.Pass.Bind do
  @moduledoc false

  # Writes each binding of an instance as the rule it stands for.
  #
  # `instance walk = Reach, edge: calls` gives the component's `edge`
  # the rows of `calls`: it means the rule
  #
  #     rule walk.edge(from, to), do: calls(from, to)
  #
  # with a variable for each of the member's columns, named as the
  # column is
  # (`docs/herbrand/semantics.md`, "Programs"). An engine that holds
  # components and is given them as written holds no bindings, so the
  # pass leaves the instance without them and the rules after it, in
  # the scope the instance is made in: the top level, or the body of
  # the component that makes it.
  #
  # A program whose components a pass instantiates never comes here
  # with a binding: `Herbrand.Pass.Instantiate` reads them, and where a
  # binding's rule is all a member has it has the instance read the
  # relation itself and keeps no rule at all.

  @behaviour Herbrand.Pass

  alias Herbrand.IR
  alias Herbrand.Program

  @impl true
  def feature, do: :bindings

  @impl true
  def used?(%IR.Program{statements: statements}), do: Enum.any?(statements, &uses?/1)

  defp uses?(%IR.Init{bindings: [_ | _]}), do: true
  defp uses?(%IR.Component{body: body}), do: Enum.any?(body, &uses?/1)
  defp uses?(_other), do: false

  @impl true
  def lower(%IR.Program{} = program) do
    if used?(program) do
      members = Program.component_members(program)

      Herbrand.Pass.rewrite(program, fn
        %IR.Init{bindings: [_ | _], component: component} = init, _id ->
          rules = Program.binding_rules(init, Map.get(members, component, []))
          [%{init | bindings: []} | Enum.map(rules, &elem(&1, 0))]

        statement, _id ->
          [statement]
      end)
    else
      {program, Enum.to_list(0..(length(program.statements) - 1)//1)}
    end
  end
end
