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
  #
  # A component's rule is typed in each instance, and is rewritten where
  # every instance agrees. One a rule negates as a float in one
  # instance and as a whole number in another has no one text, and is
  # a fault (`H0409`).

  alias Herbrand.IR
  alias Herbrand.Program
  alias Herbrand.Typing
  alias Herbrand.Values.Schema

  @typedoc "A rule at fault: its id, and the instances it is made through."
  @type fault :: %{id: IR.id(), via: [IR.id()]}

  @doc """
  The program with its types' rewrites made, given the program
  instantiated (`Herbrand.Program.instantiate/1`), or the rules that
  have no one rewriting.
  """
  @spec program(IR.Program.t(), Program.instantiated()) ::
          {:ok, IR.Program.t()} | {:error, [fault()]}
  def program(%IR.Program{statements: statements} = program, flat) do
    if Enum.any?(statements, &negates?/1) do
      ctx =
        Typing.context(
          Schema.new(for({decl, _origin} <- flat.types, do: decl)),
          for(relation <- flat.relations, do: {relation.name, relation.fields})
        )

      # What each instance of each rule says of its negations, in the
      # order they are written.
      said =
        for {%IR.Rule{} = rule, %{id: id} = origin} <- flat.rules,
            negates?(rule),
            reduce: %{} do
          acc ->
            floats = rule |> negations(ctx) |> Enum.reverse()
            Map.update(acc, id, [{floats, origin}], &[{floats, origin} | &1])
        end

      case for(
             {_id, [{floats, _} | rest]} <- said,
             {other, origin} <- rest,
             other != floats,
             do: origin
           ) do
        [] ->
          floats = Map.new(said, fn {id, [{floats, _origin} | _]} -> {id, floats} end)
          {:ok, %{program | statements: rewritten(statements, [], floats)}}

        faults ->
          {:error, Enum.uniq(faults)}
      end
    else
      {:ok, program}
    end
  end

  defp rewritten(statements, prefix, floats) do
    statements
    |> Enum.with_index()
    |> Enum.map(fn
      {%IR.Component{body: body} = component, index} ->
        %{component | body: rewritten(body, prefix ++ [index], floats)}

      {%IR.Rule{} = rule, index} ->
        case Map.fetch(floats, prefix ++ [index]) do
          {:ok, said} -> rewrite(rule, said)
          :error -> rule
        end

      {statement, _index} ->
        statement
    end)
  end

  defp negates?(%IR.Component{body: body}), do: Enum.any?(body, &negates?/1)

  defp negates?(%IR.Rule{} = rule) do
    {_rule, found} = walk(rule, false, nil, fn zero, _value, _env, _found -> {zero, true} end)
    found
  end

  defp negates?(_other), do: false

  # Whether each negation of a rule is of a float, last first.
  defp negations(rule, ctx) do
    {_rule, floats} =
      walk(rule, [], ctx, fn zero, value, env, floats ->
        float? = Typing.primitive(Typing.type_of(value, env, ctx), ctx) in [:f32, :f64]
        {zero, [float? | floats]}
      end)

    floats
  end

  defp rewrite(rule, said) do
    {rule, []} =
      walk(rule, said, nil, fn
        _zero, _value, _env, [true | rest] -> {%IR.Float{text: "0.0"}, rest}
        zero, _value, _env, [false | rest] -> {zero, rest}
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
