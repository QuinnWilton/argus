defmodule Herbrand.Elaborate do
  @moduledoc false

  # The rewrites of a checked program that follow from its types, made
  # once, so that every reader after the checker reads them written out
  # (`Herbrand.Elaborated`).
  #
  # There are two.
  #
  # Negation. `-w` is written `0 - w` (`Herbrand.Rules`), with a whole
  # number's zero. Of a float it is `0.0 - w`: which zero is meant
  # follows from the type of what is negated, and a reader that had to
  # find that out again would each do it its own way. A whole number
  # written out is of the width of what it meets and a float of its
  # precision, and neither is a rewrite: the text is the same at every
  # width.
  #
  # Widening. Two integer types meet at the narrowest type that holds
  # every value of both, where a rule computes with them or compares
  # them, and an integer fills a head's column of a type that holds its
  # own type's values (`Herbrand.Check.Types`). Each is written out as
  # the cast it is, `as(x, int64)`, which names the value's type and
  # changes no value, so that every operation of the elaborated program
  # is of values of one type and a reader need know nothing of widths
  # to say which. A reader that holds numbers by their width writes its
  # own conversion where the cast stands (`Herbrand.FlowLog.Emit`).
  #
  # A range is the one value no cast is written around. It is of its
  # ends' type, and a value of another type held to it is held to a
  # variable that takes the range's numbers (`ranged/6`).
  #
  # ## The types a rule is widened by
  #
  # The checker types a rule in an order, and a widening follows it: a
  # variable is of the column a positive atom binds it in, or of the
  # field a match or a record takes it out of; one that an equality
  # gives a value (`total = price * count`) is of that value's
  # type; and only a variable neither types (a count, a variable an
  # inline relation's reader gives) takes the type of the head's column
  # or the comparison it stands in. `Herbrand.Typing` reads a rule's
  # literals in the order they are given, which says the same of a rule
  # whose every operation is of one type, as an elaborated rule's is,
  # and not of one still to be widened: `big(x) :- small(x)` would make
  # `x` of `big`'s column. So the types are read here in the checker's
  # order (`types/4`).

  alias Herbrand.Check.Types
  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Typing
  alias Herbrand.Values.Schema

  @functions Herbrand.Vocabulary.functions()

  @doc """
  The flat program (`Herbrand.Program.flat/1`) with its types' rewrites
  made.
  """
  @spec program(IR.Program.t()) :: IR.Program.t()
  def program(%IR.Program{statements: statements} = program) do
    widths = widths(program)

    if Enum.any?(statements, &(negates?(&1) or widens?(&1, widths))) do
      ctx = Typing.context(program)

      %{
        program
        | statements:
            Enum.map(statements, fn
              %IR.Rule{} = rule ->
                rule = if negates?(rule), do: rewrite(rule, ctx), else: rule
                if widens?(rule, widths), do: widen(rule, ctx), else: rule

              statement ->
                statement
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

  # ---------------------------------------------------------------------------
  # Widening
  # ---------------------------------------------------------------------------

  # The integer types each relation's columns hold, at any depth of a
  # record, a union's value or a list, by the relation's key, with the
  # types they are read by.
  defp widths(%IR.Program{statements: statements} = program) do
    schema = Schema.new(program)

    held =
      for %IR.Relation{name: name, fields: fields} <- statements, into: %{} do
        {Herbrand.Name.key(name),
         fields |> Enum.flat_map(&integers(&1.type, schema, [])) |> Enum.uniq()}
      end

    %{schema: schema, held: held}
  end

  defp integers(type, schema, seen) do
    case Schema.kind(schema, type) do
      {:scalar, primitive} ->
        if Types.integer?(primitive), do: [primitive], else: []

      {:tuple, fields} ->
        Enum.flat_map(fields, fn {_name, field} -> integers(field, schema, seen) end)

      # A union or a list may hold itself: each is read once.
      {:union, name, constructors} ->
        if name in seen do
          []
        else
          for %{fields: fields} <- constructors,
              {_name, field} <- fields,
              integer <- integers(field, schema, [name | seen]),
              do: integer
        end

      {:list, name, element} ->
        if name in seen, do: [], else: integers(element, schema, [name | seen])

      :unknown ->
        []
    end
  end

  # Whether a rule can hold a widening at all: it names integers of two
  # types, in the columns of the relations it reads and derives, the
  # functions it calls and the casts it writes. Most rules name one,
  # and are not typed here.
  defp widens?(%IR.Rule{heads: heads, body: body}, widths) do
    read =
      for name <-
            Enum.map(heads, & &1.relation) ++
              Enum.map(IR.head_references(heads) ++ IR.body_references(body), &elem(&1, 1)),
          width <- Map.get(widths.held, Herbrand.Name.key(name), []),
          do: width

    written = written_widths(heads, widths.schema) ++ written_widths(body, widths.schema)
    match?([_, _ | _], Enum.uniq(read ++ written))
  end

  defp widens?(_other, _widths), do: false

  # The integer types a rule's own text says: a function's answer and a
  # cast's type.
  defp written_widths(nodes, schema) when is_list(nodes),
    do: Enum.flat_map(nodes, &written_widths(&1, schema))

  defp written_widths(%IR.Atom{args: args}, schema),
    do: args |> IR.values() |> written_widths(schema)

  defp written_widths(%IR.Not{literal: literal}, schema), do: written_widths(literal, schema)

  defp written_widths(%IR.Or{alternatives: alternatives}, schema),
    do: Enum.flat_map(alternatives, &written_widths(&1, schema))

  defp written_widths(%{left: left, right: right}, schema),
    do: written_widths(left, schema) ++ written_widths(right, schema)

  defp written_widths(%IR.Aggregate{target: target, body: body}, schema),
    do: if(target, do: written_widths(target, schema), else: []) ++ written_widths(body, schema)

  defp written_widths(%IR.Call{name: name, args: args}, schema) do
    answered =
      case @functions do
        %{^name => {:variadic, _takes, answers}} -> [answers]
        %{^name => {_takes, answers}} -> [answers]
        _own_type -> []
      end

    Enum.filter(answered, &Types.integer?/1) ++ written_widths(args, schema)
  end

  defp written_widths(%IR.Cast{expr: inner, type: type}, schema),
    do: integers(type, schema, []) ++ written_widths(inner, schema)

  defp written_widths(%_{} = value, schema), do: value |> IR.parts() |> written_widths(schema)

  # The rule with each widening the checker allowed written as a cast.
  defp widen(%IR.Rule{heads: heads, body: body} = rule, ctx) do
    env = types(heads, body, ctx, %{})
    {body, _taken} = conjunction(body, env, ctx, Pass.variables(rule))

    heads =
      for %IR.Atom{relation: relation, args: args} = head <- heads do
        placed = Typing.placed(relation, args, ctx)

        fitted =
          for {arg, type} <- placed do
            arg = widened(arg, env, ctx)
            if type, do: fit(arg, type, env, ctx, false), else: arg
          end

        %{head | args: put_args(args, fitted)}
      end

    %{rule | heads: heads, body: body}
  end

  defp put_args({:named, named}, values),
    do: {:named, Enum.zip_with(named, values, fn {field, _old}, value -> {field, value} end)}

  defp put_args(args, values) when is_list(args), do: values

  # The types of a conjunction's variables, in the checker's order (the
  # moduledoc): what an atom binds, what is taken out of a value, what
  # an equality gives a value, and then whatever else says.
  defp types(heads, body, ctx, env) do
    {atoms, matches} = binders(body)
    env = Typing.variables(atoms, ctx, env)
    env = Typing.variables(matches, ctx, env)
    env = assigned(body, env, ctx)
    Typing.variables(heads ++ body, ctx, env)
  end

  # The literals that bind a variable at a type of their own, those of
  # every aggregate's body among them, whose variables are the rule's:
  # the positive atoms, and then the equalities that take a value
  # apart, a term's match or a record's, which give a variable no atom
  # binds the type of the field it stands in.
  defp binders(literals) do
    literals
    |> Enum.flat_map(fn
      %IR.Atom{args: args} = atom ->
        [{:atom, atom} | args |> IR.values() |> Enum.flat_map(&aggregate_binding/1)]

      %IR.Compare{op: :eq, left: left, right: right} = compare ->
        inner = aggregate_binding(left) ++ aggregate_binding(right)
        if apart?(left) or apart?(right), do: [{:match, compare} | inner], else: inner

      %{left: left, right: right} ->
        aggregate_binding(left) ++ aggregate_binding(right)

      _negation_or_disjunction ->
        []
    end)
    |> Enum.split_with(&match?({:atom, _atom}, &1))
    |> then(fn {atoms, matches} ->
      {Enum.map(atoms, &elem(&1, 1)), Enum.map(matches, &elem(&1, 1))}
    end)
  end

  defp apart?(value), do: is_struct(value, IR.Tuple) or IR.holds_term?(value)

  defp aggregate_binding(%IR.Aggregate{target: target, body: body}) do
    {atoms, matches} = binders(body)

    if(target, do: aggregate_binding(target), else: []) ++
      Enum.map(atoms, &{:atom, &1}) ++ Enum.map(matches, &{:match, &1})
  end

  defp aggregate_binding(%_{} = value),
    do: value |> IR.parts() |> Enum.flat_map(&aggregate_binding/1)

  # A variable nothing binds that an equality holds to a value of
  # variables that are typed is of the value's type, until no more are.
  # An aggregate's variable is the aggregate's: of its target's type,
  # or, for a count, of whatever it first meets, and no other equality
  # it stands in gives it one.
  defp assigned(body, env, ctx) do
    aggregated =
      for %IR.Compare{op: :eq, left: left, right: right} <- body,
          {%IR.Var{name: name}, %IR.Aggregate{}} <- [{left, right}, {right, left}],
          into: %{},
          do: {name, true}

    assigned(body, env, ctx, aggregated)
  end

  defp assigned(body, env, ctx, aggregated) do
    next =
      Enum.reduce(body, env, fn
        %IR.Compare{op: :eq, left: left, right: right}, env ->
          env |> assign(left, right, ctx, aggregated) |> assign(right, left, ctx, aggregated)

        _other, env ->
          env
      end)

    if next == env, do: env, else: assigned(body, next, ctx, aggregated)
  end

  defp assign(env, %IR.Var{name: name}, value, ctx, aggregated)
       when not is_map_key(env, name) do
    type =
      if (is_struct(value, IR.Aggregate) or not is_map_key(aggregated, name)) and
           Enum.all?(read(value), &is_map_key(env, &1)),
         do: Typing.type_of(value, env, ctx)

    if type, do: Map.put(env, name, type), else: env
  end

  defp assign(env, _side, _value, _ctx, _aggregated), do: env

  # The variables a value reads from the rule around it: an aggregate's
  # target is of its own body's.
  defp read(%IR.Var{name: name}), do: [name]
  defp read(%IR.Aggregate{target: nil}), do: []
  defp read(%IR.Aggregate{target: target}), do: read(target)
  defp read(%_{} = value), do: value |> IR.parts() |> Enum.flat_map(&read/1)

  # A conjunction widened, with the names of the rule's variables: a
  # range held to a value of another type is two literals, and the
  # second names a variable the rule has none of (`ranged/6`), in any
  # of its alternatives.
  defp conjunction(literals, env, ctx, taken) do
    Enum.flat_map_reduce(literals, taken, fn
      %IR.Or{alternatives: alternatives} = disjunction, taken ->
        {alternatives, taken} =
          Enum.map_reduce(alternatives, taken, fn alternative, taken ->
            conjunction(alternative, types([], alternative, ctx, env), ctx, taken)
          end)

        {[%{disjunction | alternatives: alternatives}], taken}

      literal, taken ->
        case range(literal) do
          nil -> {[widened_literal(literal, env, ctx)], taken}
          {side, range, value} -> ranged(literal, side, range, value, {env, ctx}, taken)
        end
    end)
  end

  # A literal that holds a value to a range, which stands alone on one
  # side of an `=` (`H0905`): the side the value is on, the range and
  # the value.
  defp range(%IR.Compare{op: :eq, left: value, right: %IR.Call{name: "range"} = range}),
    do: {:left, range, value}

  defp range(%IR.Compare{op: :eq, left: %IR.Call{name: "range"} = range, right: value}),
    do: {:right, range, value}

  defp range(_literal), do: nil

  # A range is of its ends' one type, and is no value a cast can stand
  # around: it is many numbers, and every reader knows it by standing
  # alone on its side of the `=`. Held to a value of another integer
  # type it is written as what it means, a number of the range that
  # equals the value:
  #
  #     wide = range(low, high)
  #
  # with `wide` an `int64` and the ends two `int32`, becomes
  #
  #     number = range(low, high)
  #     wide = as(number, int64)
  #
  # and the second literal is a comparison like any other, of the two
  # at the type they meet at. Nothing is asked of what gives the value:
  # a variable that only the range binds (an inline rule's, typed by
  # its head's column and given by its reader or by the range) is given
  # the number, and one that has a value is tested against it.
  defp ranged(compare, side, range, value, {env, ctx}, taken) do
    range = widened(range, env, ctx)
    value = widened(value, env, ctx)
    type = integer_type(range, env, ctx)

    if type == nil or integer_type(value, env, ctx) in [nil, type] do
      {[%{compare | side => value, other(side) => range}], taken}
    else
      name = Pass.fresh("number", nil, taken)
      number = %IR.Var{name: name}
      {value, number_met} = sides(value, number, Map.put(env, name, type), ctx)

      {[
         %{compare | side => number, other(side) => range},
         %IR.Compare{op: :eq, left: value, right: number_met}
       ], [name | taken]}
    end
  end

  defp other(:left), do: :right
  defp other(:right), do: :left

  # An atom's arguments are of their columns' types as they are: only
  # what they compute is widened.
  defp widened_literal(%IR.Atom{args: args} = atom, env, ctx),
    do: %{atom | args: put_args(args, args |> IR.values() |> Enum.map(&widened(&1, env, ctx)))}

  defp widened_literal(%IR.Not{literal: inner} = negation, env, ctx),
    do: %{negation | literal: widened_literal(inner, env, ctx)}

  defp widened_literal(%IR.Compare{left: left, right: right} = compare, env, ctx) do
    {left, right} = sides(widened(left, env, ctx), widened(right, env, ctx), env, ctx)
    %{compare | left: left, right: right}
  end

  defp widened_literal(%{left: left, right: right} = test, env, ctx),
    do: %{test | left: widened(left, env, ctx), right: widened(right, env, ctx)}

  # The two sides of a comparison, each at the type they meet at. Two
  # records written out are compared component by component, and a
  # record written out beside a value that holds one is of that value's
  # components.
  defp sides(%IR.Tuple{elements: left} = l, %IR.Tuple{elements: right} = r, env, ctx)
       when length(left) == length(right) do
    {left, right} =
      left
      |> Enum.zip_with(right, &sides(&1, &2, env, ctx))
      |> Enum.unzip()

    {%{l | elements: left}, %{r | elements: right}}
  end

  defp sides(%IR.Tuple{} = record, value, env, ctx) do
    case Typing.type_of(value, env, ctx) do
      nil -> {record, value}
      type -> {fit(record, type, env, ctx, true), value}
    end
  end

  defp sides(value, %IR.Tuple{} = record, env, ctx) do
    {record, value} = sides(record, value, env, ctx)
    {value, record}
  end

  defp sides(left, right, env, ctx) do
    [left, right] = together([left, right], env, ctx)
    {left, right}
  end

  # A value with the operands of each of its operations at the type
  # they meet at.
  defp widened(%IR.BinOp{left: left, right: right} = op, env, ctx) do
    [left, right] = together([widened(left, env, ctx), widened(right, env, ctx)], env, ctx)
    %{op | left: left, right: right}
  end

  defp widened(%IR.Call{name: name, args: args} = call, env, ctx) when name in ~w[min max],
    do: %{call | args: together(Enum.map(args, &widened(&1, env, ctx)), env, ctx)}

  defp widened(%IR.Aggregate{body: body, target: target} = aggregate, env, ctx) do
    target = if target, do: widened(target, env, ctx)
    # An aggregate's body holds no range (`H0905`), and names nothing.
    {body, _taken} = conjunction(body, env, ctx, [])
    %{aggregate | body: body, target: target}
  end

  defp widened(%_{} = value, env, ctx), do: IR.map_parts(value, &widened(&1, env, ctx))

  # Values that one operation takes, each cast to the integer type they
  # meet at where it is of a narrower one. Values that are no integers
  # of two types are as they are.
  defp together(values, env, ctx) do
    held = Enum.map(values, &integer_type(&1, env, ctx))

    case held |> Enum.reject(&is_nil/1) |> Enum.uniq() do
      [_, _ | _] = several ->
        case Enum.reduce(several, &(&2 && Types.holding(&1, &2))) do
          nil ->
            values

          wide ->
            Enum.zip_with(values, held, fn value, type ->
              if type in [nil, wide], do: value, else: %IR.Cast{expr: value, type: wide}
            end)
        end

      _one_type ->
        values
    end
  end

  # A value where `type` is held. A record written out is fitted
  # component by component. An integer of a narrower type than the
  # place's is cast to it. One of a type the place's does not hold is
  # the place's fault and none of this rewrite's, but in a record a
  # comparison takes apart (`narrow?`): the comparison is of the two at
  # the wider type, which a record's component cannot be cast to where
  # it stands, so the value is converted to the component's instead,
  # and has no value exactly where the two could not be equal.
  defp fit(%IR.Tuple{elements: elements} = record, type, env, ctx, narrow?) do
    case Schema.kind(ctx.schema, type) do
      {:tuple, fields} when length(fields) == length(elements) ->
        fitted =
          Enum.zip_with(elements, fields, fn element, {_name, field} ->
            fit(element, field, env, ctx, narrow?)
          end)

        %{record | elements: fitted}

      _no_record ->
        record
    end
  end

  defp fit(value, type, env, ctx, narrow?) do
    held = integer_type(value, env, ctx)
    asked = Typing.primitive(Typing.canonical(type, ctx), ctx)

    cond do
      held == nil or held == asked or not Types.integer?(asked) -> value
      Types.holding(held, asked) == asked -> %IR.Cast{expr: value, type: asked}
      narrow? -> %IR.Call{name: "to_#{asked}", args: [value]}
      true -> value
    end
  end

  # The integer type a value says itself, or `nil`: for a value of
  # another type, and for one whose type its place says (a constant, a
  # count).
  defp integer_type(value, env, ctx) do
    type = Typing.primitive(Typing.type_of(value, env, ctx), ctx)
    if Types.integer?(type), do: type
  end
end
