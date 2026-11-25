defmodule Herbrand.Check.Bindings do
  @moduledoc false

  # What an instance gives its members (`Herbrand.IR.Init`), checked.

  alias Herbrand.Check.Report
  alias Herbrand.Check.Types
  alias Herbrand.Diagnostic
  alias Herbrand.IR
  alias Herbrand.Program

  # A binding of an instance is the rule it stands for
  # (`Herbrand.IR.Init`), and that rule is checked as any other, at the
  # instance. What is wrong with the binding itself is said of the
  # binding: a member the component does not declare, a relation that
  # is not declared, the two of different widths, and a member the
  # component derives itself. The rule of a binding at fault in one of
  # the first three ways is not checked: it would say the same again as
  # a fault of a rule nobody wrote.
  @spec check(Program.read(), %{String.t() => map()}, map()) ::
          {Program.read(), [Diagnostic.t()]}
  def check(%{bindings: []} = flat, _relations, _ctx), do: {flat, []}

  def check(flat, relations, ctx) do
    derived = derived_inside(flat)

    {skipped, faults} =
      Enum.reduce(flat.bindings, {MapSet.new(), []}, fn binding, {skipped, faults} ->
        origin = %{id: binding.id, via: binding.via}

        case binding_fault(binding, relations, derived) do
          nil ->
            {skipped, faults}

          %{code: :binding_derived_member} = fault ->
            {skipped, [Report.diagnostic(:error, fault, origin, ctx) | faults]}

          fault ->
            {MapSet.put(skipped, origin),
             [Report.diagnostic(:error, fault, origin, ctx) | faults]}
        end
      end)

    rules = Enum.reject(flat.rules, fn {_rule, origin} -> MapSet.member?(skipped, origin) end)
    {%{flat | rules: rules}, Enum.reverse(faults)}
  end

  defp binding_fault(binding, relations, derived) do
    %{instance: instance, component: component, member: member, relation: relation} = binding
    bound = relations[Herbrand.Name.key(binding.bound)]
    to = relations[Herbrand.Name.key(binding.to)]

    cond do
      bound == nil ->
        prefix = Herbrand.Name.key(String.replace_suffix(binding.bound, member, ""))

        members =
          for {key, %{name: name}} <- relations,
              String.starts_with?(key, prefix),
              local = String.slice(name, String.length(prefix)..-1//1),
              not String.contains?(local, "."),
              do: local

        %{
          code: :binding_unknown_member,
          message: "the component `#{component}` declares no relation `#{member}`",
          at: {[], member},
          label: "the instance `#{instance}` gives `#{member}` a relation",
          help: Types.nearest(member, members)
        }

      to == nil ->
        %{
          code: :unknown_relation,
          message: "no relation is named `#{relation}`",
          at: {[], relation},
          label: "the instance `#{instance}` gives its `#{member}` this relation",
          help: Types.nearest(relation, for({_key, %{name: declared}} <- relations, do: declared))
        }

      length(bound.columns) != length(to.columns) ->
        %{
          code: :binding_width,
          message:
            "`#{member}` of the component `#{component}` has #{width(length(bound.columns))} " <>
              "and `#{relation}` has #{width(length(to.columns))}",
          at: {[], relation},
          label: "the instance `#{instance}` gives its `#{member}` this relation",
          notes: [
            "a member takes a relation column for column; a rule " <>
              "`#{instance}.#{member}(...)` says which columns it takes otherwise"
          ]
        }

      is_map_key(derived, {Herbrand.Name.key(binding.bound), binding.inside}) ->
        %{
          code: :binding_derived_member,
          message: "the component `#{component}` derives its `#{member}` itself",
          at: {[], member},
          label: "the instance `#{instance}` gives `#{member}` a relation",
          notes: [
            "an instance gives a relation to a member its component only reads; a rule " <>
              "`#{instance}.#{member}(...)` adds rows to one the component derives"
          ]
        }

      true ->
        nil
    end
  end

  defp width(1), do: "1 column"
  defp width(count), do: "#{count} columns"

  # Each relation a component's own statement derives or reads as an
  # input, with every chain of instances such a statement is made in.
  defp derived_inside(flat) do
    heads =
      for {%IR.Rule{heads: heads}, origin} <- flat.rules,
          %IR.Atom{relation: relation} <- heads,
          do: {relation, origin}

    stated =
      for {%{relation: relation}, origin} <- flat.facts ++ flat.inputs, do: {relation, origin}

    for {relation, %{via: via}} <- heads ++ stated,
        depth <- 1..length(via)//1,
        into: %{},
        do: {{Herbrand.Name.key(relation), Enum.take(via, depth)}, true}
  end
end
