defmodule Herbrand.Check.Warnings do
  @moduledoc false

  # What the checker says of a program it accepts: a variable named
  # once, a relation nothing reads or no output reaches, an input a rule
  # derives.

  import Herbrand.Check.Report, only: [diagnostic: 4]

  alias Herbrand.IR

  # ---------------------------------------------------------------------------
  # Warnings
  # ---------------------------------------------------------------------------

  # A variable named once reads nothing. Inside a `count` it is one of
  # the bindings counted, so naming it once there means something.
  #
  # A rule of an inline relation may name a head's variable once: the
  # rule holds whatever the reader has there, which is how it leaves a
  # column to its reader, and `_` cannot stand in a head.
  @doc false
  @spec singletons([map()], [map()], Herbrand.Check.Report.ctx()) :: [Herbrand.Diagnostic.t()]
  def singletons(rules, relations, ctx) do
    inline = for %{inline: true, key: key} <- relations, into: %{}, do: {key, true}

    for %{heads: heads, body: body, origin: origin, head: head, outer: outer, counted: counted} <-
          rules,
        inside = Map.from_keys(counted, true),
        left = if(left_to_reader?(heads, inline), do: Map.from_keys(head, true), else: %{}),
        {name, 1} <- Enum.sort(Enum.frequencies(head ++ outer)),
        not is_map_key(inside, name),
        not is_map_key(left, name) do
      fault = %{
        code: :unused_variable,
        message: "the variable `#{name}` is used once in this rule",
        at: {occurrence(name, heads, body), name},
        help: "write `_`, or leave the field out"
      }

      diagnostic(:warning, fault, %{origin | via: []}, ctx)
    end
  end

  # Each rule as written, once however many instances make it, with its
  # variables: those of its heads, those of its body outside any
  # aggregate, and those inside one. Two checks read them.
  defp left_to_reader?(heads, inline),
    do:
      Enum.all?(heads, fn %IR.Atom{relation: name} ->
        is_map_key(inline, Herbrand.Name.key(name))
      end)

  @doc false
  @spec variables([{IR.Rule.t(), map()}]) :: [map()]
  def variables(rules) do
    for {%IR.Rule{heads: heads, body: body}, origin} <- Enum.uniq_by(rules, &elem(&1, 1).id) do
      {outer, counted} = body_vars(body)

      %{
        heads: heads,
        body: body,
        origin: origin,
        head: Enum.flat_map(heads, fn atom -> Enum.flat_map(atom.args, &outer_vars/1) end),
        outer: outer,
        counted: counted
      }
    end
  end

  # The path of the literal a variable stands in, at the body's top.
  @doc false
  @spec occurrence(String.t(), [IR.Atom.t()], [IR.literal()]) :: IR.id()
  def occurrence(name, heads, body) do
    in_head =
      Enum.find_index(heads, fn atom -> Enum.any?(atom.args, &(name in outer_vars(&1))) end)

    in_body =
      Enum.find_index(body, fn literal ->
        {outer, _counted} = body_vars([literal])
        name in outer
      end)

    cond do
      in_head -> [{:head, in_head}]
      in_body -> [{:body, in_body}]
      true -> []
    end
  end

  # Every variable occurrence of a body, split into those outside any
  # aggregate and those inside one.
  defp body_vars(literals) do
    Enum.reduce(literals, {[], []}, fn literal, {outer, counted} ->
      {more_outer, more_counted} = literal_vars(literal)
      {outer ++ more_outer, counted ++ more_counted}
    end)
  end

  defp literal_vars(%IR.Atom{args: args}), do: split_vars(args)
  defp literal_vars(%IR.Not{literal: literal}), do: literal_vars(literal)

  defp literal_vars(%IR.Or{alternatives: alternatives}),
    do: alternatives |> Enum.concat() |> body_vars()

  defp literal_vars(%{left: left, right: right}), do: split_vars([left, right])

  defp split_vars(values),
    do: {Enum.flat_map(values, &outer_vars/1), Enum.flat_map(values, &counted_vars/1)}

  defp outer_vars(%IR.Var{name: name}), do: [name]
  defp outer_vars(%IR.Aggregate{}), do: []
  defp outer_vars(other), do: other |> IR.parts() |> Enum.flat_map(&outer_vars/1)

  defp counted_vars(%IR.Aggregate{target: target, body: body}) do
    {outer, counted} = body_vars(body)
    outer ++ counted ++ if(target, do: outer_vars(target), else: [])
  end

  defp counted_vars(other), do: other |> IR.parts() |> Enum.flat_map(&counted_vars/1)

  # A declaration no output depends on in any instance it is made in. A
  # library relation is declared to be read from outside.
  @doc false
  @spec unreached(map(), [map()], Herbrand.Check.Report.ctx()) :: [Herbrand.Diagnostic.t()]
  def unreached(state, declared, ctx) do
    declared
    |> Enum.reject(& &1.library)
    |> Enum.group_by(& &1.id)
    |> Enum.filter(fn {_id, made} ->
      Enum.all?(made, fn relation ->
        not is_map_key(state.live.relations, relation.key) and
          not is_map_key(state.io.inputs, relation.key) and
          not is_map_key(state.io.outputs, relation.key) and
          not is_map_key(state.inline.read, relation.key)
      end)
    end)
    |> Enum.map(fn {id, [relation | _]} ->
      local = relation.name |> String.split(".") |> List.last()

      fault = %{
        code: :unreached_relation,
        message: "no output depends on relation `#{local}`",
        at: {[], local},
        notes: ["FlowLog drops it and every rule that only it needs"]
      }

      diagnostic(:warning, fault, %{id: id, via: []}, ctx)
    end)
  end

  @doc false
  @spec derived_inputs(map(), Herbrand.Check.Report.ctx()) :: [Herbrand.Diagnostic.t()]
  def derived_inputs(state, ctx) do
    for {_index, %{rule: rule, origin: origin, extends?: false}} <- state.entries,
        is_map_key(state.io.inputs, rule.relation),
        relation = Map.fetch!(state.relations, rule.relation) do
      fault = %{
        code: :derives_input,
        message: "this rule derives `#{relation.name}`, which is an input",
        at: {rule.head, relation.name},
        labels: [{{relation.origin, [], relation.name}, "declared as an input here"}],
        notes: [
          "FlowLog accepts it: the relation holds the rows it is given and the rows derived"
        ],
        help: "if that is meant, say so: `rule #{relation.name}(...), derives_input: true do`"
      }

      diagnostic(:warning, fault, origin, ctx)
    end
  end
end
