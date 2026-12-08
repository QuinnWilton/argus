defmodule Herbrand.Pass.Widen do
  @moduledoc false

  # Writes each cast that widens an integer as the conversion an engine
  # of widths computes.
  #
  # An integer of one type is one of any type that holds its type's
  # every value: `as(x, int64)` of a `number` names the value's type
  # and changes no value, and the elaboration writes the same cast
  # wherever two integer types meet (`Herbrand.Elaborate`). An engine
  # that holds numbers as numbers reads such a cast as it reads any
  # other, by doing nothing. FlowLog holds each integer type at its own
  # width, and its `as` is within one: for it
  #
  #     rule total(item, 1000 * as(count, int64) * price) do
  #       stock(item, count)
  #       priced(item, price)
  #     end
  #
  # becomes
  #
  #     rule total(item, 1000 * to_int64(count) * price) do
  #       stock(item, count)
  #       priced(item, price)
  #     end
  #
  # `to_int64` has a value for every `number`, so the rule derives what
  # it did. A cast to a named type of another width keeps its name
  # around the conversion: `as(to_int64(x), big_id)`.
  #
  # The pass runs after the others, in a program whose inline relations
  # are written in: a cast is a value that always has one, which is what
  # lets an inline test that widens be negated (`Herbrand.Pass.Inline`),
  # and the conversion in its place is a function that, for all its name
  # says, may have none.
  #
  # A cast within one width is left as it is, and so is a cast of a
  # value whose type its place says (a constant, a count), which is
  # computed at the cast's type to begin with. The types are read off
  # the rule (`Herbrand.Typing`): the pass is given an elaborated
  # program, each operation of which is of values of one type.

  @behaviour Herbrand.Pass

  alias Herbrand.Check.Types
  alias Herbrand.IR
  alias Herbrand.Typing
  alias Herbrand.Values.Schema

  @impl true
  def feature, do: :widening

  @impl true
  def used?(%IR.Program{} = program), do: map_size(widened(program)) > 0

  @impl true
  def lower(%IR.Program{} = program) do
    widened = widened(program)

    Herbrand.Pass.rewrite(program, fn statement, [index] ->
      [Map.get(widened, index, statement)]
    end)
  end

  # The rules the pass rewrites, each by its index in the program. Only
  # a rule that casts to an integer type is typed at all.
  defp widened(%IR.Program{statements: statements} = program) do
    schema = Schema.new(program)

    case for {%IR.Rule{} = rule, index} <- Enum.with_index(statements),
             casts?(rule, schema),
             do: {rule, index} do
      [] ->
        %{}

      casting ->
        ctx = Typing.context(program)

        for {rule, index} <- casting, lowered = rule(rule, ctx), lowered != rule, into: %{} do
          {index, lowered}
        end
    end
  end

  defp casts?(%IR.Rule{heads: heads, body: body}, schema),
    do: Enum.any?(heads, &casts?(&1, schema)) or Enum.any?(body, &casts?(&1, schema))

  defp casts?(%IR.Atom{args: args}, schema),
    do: args |> IR.values() |> Enum.any?(&casts?(&1, schema))

  defp casts?(%IR.Not{literal: literal}, schema), do: casts?(literal, schema)

  defp casts?(%IR.Or{alternatives: alternatives}, schema),
    do: Enum.any?(alternatives, fn all -> Enum.any?(all, &casts?(&1, schema)) end)

  defp casts?(%{left: left, right: right}, schema),
    do: casts?(left, schema) or casts?(right, schema)

  defp casts?(%IR.Aggregate{target: target, body: body}, schema),
    do: (target != nil and casts?(target, schema)) or Enum.any?(body, &casts?(&1, schema))

  defp casts?(%IR.Cast{expr: inner, type: type}, schema) do
    case Schema.kind(schema, type) do
      {:scalar, primitive} -> Types.integer?(primitive) or casts?(inner, schema)
      _no_integer -> casts?(inner, schema)
    end
  end

  defp casts?(%_{} = value, schema),
    do: value |> IR.parts() |> Enum.any?(&casts?(&1, schema))

  defp rule(%IR.Rule{heads: heads, body: body} = rule, ctx) do
    env = Typing.variables(heads ++ body, ctx)

    %{
      rule
      | heads: Enum.map(heads, &literal(&1, env, ctx)),
        body: Enum.map(body, &literal(&1, env, ctx))
    }
  end

  defp literal(%IR.Atom{args: {:named, named}} = atom, env, ctx) do
    named = for {field, value} <- named, do: {field, value(value, env, ctx)}
    %{atom | args: {:named, named}}
  end

  defp literal(%IR.Atom{args: args} = atom, env, ctx),
    do: %{atom | args: Enum.map(args, &value(&1, env, ctx))}

  defp literal(%IR.Not{literal: inner} = negation, env, ctx),
    do: %{negation | literal: literal(inner, env, ctx)}

  defp literal(%IR.Or{alternatives: alternatives} = disjunction, env, ctx) do
    alternatives =
      for alternative <- alternatives do
        env = Typing.variables(alternative, ctx, env)
        Enum.map(alternative, &literal(&1, env, ctx))
      end

    %{disjunction | alternatives: alternatives}
  end

  defp literal(%{left: left, right: right} = compare, env, ctx),
    do: %{compare | left: value(left, env, ctx), right: value(right, env, ctx)}

  defp value(%IR.Cast{expr: inner, type: type} = cast, env, ctx) do
    inner = value(inner, env, ctx)
    held = Typing.primitive(Typing.type_of(inner, env, ctx), ctx)
    asked = Typing.primitive(Typing.canonical(type, ctx), ctx)

    cond do
      held == asked or not (Types.integer?(held) and Types.integer?(asked)) ->
        %{cast | expr: inner}

      type == asked ->
        conversion(inner, asked)

      true ->
        %{cast | expr: conversion(inner, asked)}
    end
  end

  defp value(%IR.Aggregate{target: target, body: body} = aggregate, env, ctx) do
    target = if target, do: value(target, env, ctx)
    %{aggregate | target: target, body: Enum.map(body, &literal(&1, env, ctx))}
  end

  defp value(%_{} = value, env, ctx), do: IR.map_parts(value, &value(&1, env, ctx))

  defp conversion(value, type), do: %IR.Call{name: "to_#{type}", args: [value]}
end
