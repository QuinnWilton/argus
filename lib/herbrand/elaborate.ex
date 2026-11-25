defmodule Herbrand.Elaborate do
  @moduledoc false

  # The rewrites of a checked program that follow from its types, made
  # once, so that every reader after the checker reads them written out
  # (`Herbrand.Elaborated`).
  #
  # There is one: negation. `-w` is written `0 - w` (`Herbrand.Rules`),
  # with a whole number's zero, and nothing converts between types. Of
  # a float it is `0.0 - w`: which zero is meant follows from the type
  # of what is negated, and a reader that had to find that out again
  # would each do it its own way. A whole number written out is of the
  # width of what it meets and a float of its precision, and neither is
  # a rewrite: the text is the same at every width.

  alias Herbrand.IR
  alias Herbrand.Typing

  @doc """
  The flat program (`Herbrand.Program.flat/1`) with its types' rewrites
  made.
  """
  @spec program(IR.Program.t()) :: IR.Program.t()
  def program(%IR.Program{statements: statements} = program) do
    if Enum.any?(statements, &negates?/1) do
      ctx = Typing.context(program)

      %{
        program
        | statements:
            Enum.map(statements, fn
              %IR.Rule{} = rule -> if negates?(rule), do: rewrite(rule, ctx), else: rule
              statement -> statement
            end)
      }
    else
      program
    end
  end

  defp negates?(%IR.Rule{} = rule) do
    {_rule, found} = walk(rule, false, nil, fn zero, _value, _env, _found -> {zero, true} end)
    found
  end

  defp negates?(_other), do: false

  # The rule with the zero of each negation of a float written `0.0`.
  defp rewrite(rule, ctx) do
    {rule, nil} =
      walk(rule, nil, ctx, fn zero, value, env, nil ->
        if Typing.primitive(Typing.type_of(value, env, ctx), ctx) in [:f32, :f64],
          do: {%IR.Float{text: "0.0"}, nil},
          else: {zero, nil}
      end)

    rule
  end

  # A rule with `fun` applied to the zero of each `0 - value` in it, in
  # the order they are written: the heads, then the body, a value's
  # parts after the value. With a context, each conjunction is read
  # with its variables' types.
  defp walk(%IR.Rule{heads: heads, body: body} = rule, acc, ctx, fun) do
    env = if ctx, do: Typing.variables(heads ++ body, ctx)
    {heads, acc} = Enum.map_reduce(heads, acc, &literal(&1, &2, env, ctx, fun))
    {body, acc} = Enum.map_reduce(body, acc, &literal(&1, &2, env, ctx, fun))
    {%{rule | heads: heads, body: body}, acc}
  end

  defp literal(%IR.Atom{args: args} = atom, acc, env, ctx, fun) when is_list(args) do
    {args, acc} = Enum.map_reduce(args, acc, &value(&1, &2, env, ctx, fun))
    {%{atom | args: args}, acc}
  end

  defp literal(%IR.Not{literal: inner} = negation, acc, env, ctx, fun) do
    {inner, acc} = literal(inner, acc, env, ctx, fun)
    {%{negation | literal: inner}, acc}
  end

  defp literal(%IR.Or{alternatives: alternatives} = disjunction, acc, env, ctx, fun) do
    {alternatives, acc} =
      Enum.map_reduce(alternatives, acc, fn alternative, acc ->
        env = if ctx, do: Typing.variables(alternative, ctx, env)
        Enum.map_reduce(alternative, acc, &literal(&1, &2, env, ctx, fun))
      end)

    {%{disjunction | alternatives: alternatives}, acc}
  end

  defp literal(%{left: left, right: right} = compare, acc, env, ctx, fun) do
    {left, acc} = value(left, acc, env, ctx, fun)
    {right, acc} = value(right, acc, env, ctx, fun)
    {%{compare | left: left, right: right}, acc}
  end

  defp value(
         %IR.BinOp{op: :sub, left: %IR.Int{value: 0} = zero, right: right} = op,
         acc,
         env,
         ctx,
         fun
       ) do
    {zero, acc} = fun.(zero, right, env, acc)
    {right, acc} = value(right, acc, env, ctx, fun)
    {%{op | left: zero, right: right}, acc}
  end

  defp value(%IR.Aggregate{body: body, target: target} = aggregate, acc, env, ctx, fun) do
    {target, acc} = if target, do: value(target, acc, env, ctx, fun), else: {nil, acc}
    {body, acc} = Enum.map_reduce(body, acc, &literal(&1, &2, env, ctx, fun))
    {%{aggregate | body: body, target: target}, acc}
  end

  defp value(%_{} = value, acc, env, ctx, fun) do
    {parts, acc} = Enum.map_reduce(IR.parts(value), acc, &value(&1, &2, env, ctx, fun))
    {IR.put_parts(value, parts), acc}
  end
end
