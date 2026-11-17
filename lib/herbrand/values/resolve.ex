defmodule Herbrand.Values.Resolve do
  @moduledoc false

  # Which union a term is of, where two unions declare a constructor of
  # one name.
  #
  # A term names its constructor and not its union (`{:at, site}`), and
  # two unions may each declare an `at`. The union is the one the term's
  # place asks for:
  #
  #   * the column of the atom, head or fact it is an argument of;
  #   * the field of the term around it, the component of the record
  #     around it, the element of the list it stands in;
  #   * the other side of its `=` or `!=`: a variable some place above
  #     gives a type, a term that says its own, a cast;
  #   * `as(term, union)`, which says it outright, and is the term.
  #
  # A variable has one type in a rule, so its type is read off any place
  # it stands in, and a term compared with it is of that type. Each
  # alternative of a disjunction is read with what the rule around it
  # says and what the alternative says itself, as the checker reads a
  # rule an alternative at a time.
  #
  # A term whose constructor one union declares needs no place: it is
  # left as written. A term whose name two unions declare has its
  # union's name written into it (`Herbrand.IR.Construct`, `type`), and
  # every reader after this one looks a constructor up by the term
  # (`Herbrand.Values.Schema.constructor/2`). A term of a shared name
  # that no place gives a union is an *ambiguity*: `Herbrand.Check`
  # reports it (`H107`) from `statement/2`, and `program/1`, which reads
  # a program the checker accepted, raises.
  #
  # A place that asks for a type that does not declare the name is no
  # ambiguity: the term is left as written, and the checker says what
  # the place holds.

  alias Herbrand.IR
  alias Herbrand.Values.Schema

  @typedoc "What terms are resolved against: the types, and each relation's columns by its name in lower case."
  @type ctx :: %{schema: Schema.t(), relations: %{String.t() => [IR.Field.t()]}}

  @typedoc "A constructor's name no place gives a union, and the unions that declare it."
  @type ambiguity :: {constructor :: String.t(), unions :: [String.t(), ...]}

  @doc """
  The context of a program with no component in it: its types and its
  relations.
  """
  @spec context(IR.Program.t()) :: ctx()
  def context(%IR.Program{statements: statements} = program) do
    context(
      Schema.new(program),
      for(%IR.Relation{name: name, fields: fields} <- statements, do: {name, fields})
    )
  end

  @doc "The context of a schema and the relations' columns by name."
  @spec context(Schema.t(), [{String.t(), [IR.Field.t()]}]) :: ctx()
  def context(%Schema{} = schema, relations) do
    %{
      schema: schema,
      relations:
        Enum.reduce(relations, %{}, fn {name, fields}, acc ->
          Map.put_new(acc, String.downcase(name), fields)
        end)
    }
  end

  @doc """
  A program with no component in it, each term of a shared name saying
  its union. A program in which no two unions share a name, and no term
  is cast to its union, is returned as it is. Raises `Herbrand.Pass.Error` for
  an ambiguity: the program does not check.
  """
  @spec program(IR.Program.t()) :: IR.Program.t()
  def program(%IR.Program{statements: statements} = program) do
    ctx = context(program)

    if Schema.any?(ctx.schema) do
      resolved =
        Enum.map(statements, fn statement ->
          case statement(statement, ctx) do
            {statement, []} ->
              statement

            {_statement, [{name, unions} | _]} ->
              raise Herbrand.Pass.Error,
                    "`:#{name}` is a constructor of #{Enum.map_join(unions, " and of ", &"`#{&1}`")}, " <>
                      "and nothing says which a term is of: the program does not check " <>
                      "(`Herbrand.Check`, H107)"
          end
        end)

      %{program | statements: resolved}
    else
      program
    end
  end

  @doc """
  A rule or a fact with its terms resolved, and its ambiguities. An
  ambiguous term is given the first union that declares its name, so
  that what reads the statement next has one to read. Any other
  statement is returned as it is.
  """
  @spec statement(IR.statement(), ctx()) :: {IR.statement(), [ambiguity()]}
  def statement(%IR.Rule{heads: heads, body: body} = rule, ctx) do
    env = settle(heads ++ body, %{}, ctx)
    {heads, found} = Enum.map_reduce(heads, [], &literal(&1, env, ctx, &2))
    {body, found} = Enum.map_reduce(body, found, &literal(&1, env, ctx, &2))
    {%{rule | heads: heads, body: body}, Enum.reverse(found)}
  end

  def statement(%IR.Fact{relation: relation, args: args} = fact, ctx) do
    {args, found} = arguments(relation, args, %{}, ctx, [])
    {%{fact | args: args}, Enum.reverse(found)}
  end

  def statement(statement, _ctx), do: {statement, []}

  # ---------------------------------------------------------------------------
  # Each variable's type
  # ---------------------------------------------------------------------------

  # What the literals of one conjunction say of their variables' types,
  # beside what is known: read until nothing more is learnt, since a
  # term's fields are typed once the term is.
  defp settle(literals, env, ctx) do
    next = Enum.reduce(literals, env, &learn(&1, &2, ctx))
    if next == env, do: env, else: settle(literals, next, ctx)
  end

  defp learn(%IR.Atom{relation: relation, args: args}, env, ctx) do
    Enum.reduce(placed(relation, args, ctx), env, fn
      {arg, nil}, env -> inside(arg, env, ctx)
      {arg, type}, env -> arg |> expect(type, env, ctx) |> then(&inside(arg, &1, ctx))
    end)
  end

  defp learn(%IR.Not{literal: literal}, env, ctx), do: learn(literal, env, ctx)

  defp learn(%IR.StringConstraint{left: left, right: right}, env, ctx),
    do: right |> inside(inside(left, env, ctx), ctx)

  defp learn(%IR.Compare{left: left, right: right}, env, ctx) do
    env = right |> inside(inside(left, env, ctx), ctx)

    case type_of(left, env, ctx) || type_of(right, env, ctx) do
      nil -> env
      type -> right |> expect(type, expect(left, type, env, ctx), ctx)
    end
  end

  # A variable an alternative alone types is of that type outside it
  # where no other alternative says otherwise.
  defp learn(%IR.Or{alternatives: alternatives}, env, ctx) do
    alternatives
    |> Enum.flat_map(fn alternative ->
      alternative |> settle(env, ctx) |> Map.drop(Map.keys(env)) |> Map.to_list()
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.reduce(env, fn
      {var, types}, env ->
        case Enum.uniq(types) do
          [type] -> Map.put(env, var, type)
          _several -> env
        end
    end)
  end

  # The literals of the aggregates a value holds share the rule's
  # variables.
  defp inside(%IR.Aggregate{body: body}, env, ctx),
    do: Enum.reduce(body, env, &learn(&1, &2, ctx))

  defp inside(%IR.Cast{expr: expr}, env, ctx), do: inside(expr, env, ctx)
  defp inside(%_{} = value, env, ctx), do: Enum.reduce(IR.parts(value), env, &inside(&1, &2, ctx))

  # A value where `type` is held: what that says of its variables.
  defp expect(%IR.Var{name: name}, type, env, ctx),
    do: Map.put_new(env, name, canonical(type, ctx))

  defp expect(%IR.Construct{args: args} = term, type, env, ctx) do
    case constructor(term, type, ctx) do
      {:ok, %{fields: fields}, _union} ->
        args
        |> Enum.zip(fields)
        |> Enum.reduce(env, fn {arg, {_name, field}}, env -> expect(arg, field, env, ctx) end)

      :error ->
        env
    end
  end

  defp expect(%IR.Tuple{elements: elements}, type, env, ctx) do
    case Schema.kind(ctx.schema, type) do
      {:tuple, fields} when length(fields) == length(elements) ->
        elements
        |> Enum.zip(fields)
        |> Enum.reduce(env, fn {element, {_name, field}}, env ->
          expect(element, field, env, ctx)
        end)

      _other ->
        env
    end
  end

  defp expect(%IR.Cons{head: head, tail: tail}, type, env, ctx) do
    case Schema.kind(ctx.schema, type) do
      {:list, _name, element} ->
        tail |> expect(type, expect(head, element, env, ctx), ctx)

      _other ->
        env
    end
  end

  defp expect(%IR.Cast{} = cast, _type, env, ctx) do
    case uncast(cast, ctx) do
      %IR.Construct{type: union} = term -> expect(term, {:named, union}, env, ctx)
      %IR.Cast{} -> env
    end
  end

  defp expect(_other, _type, env, _ctx), do: env

  # The type a value says itself: a variable's, a cast's, and a term's
  # where it says its union or one union alone declares its name.
  defp type_of(%IR.Var{name: name}, env, _ctx), do: Map.get(env, name)
  defp type_of(%IR.Cast{type: type}, _env, ctx), do: canonical(type, ctx)

  defp type_of(%IR.Construct{} = term, _env, ctx) do
    case Schema.constructor(ctx.schema, term) do
      {:ok, %{type: union}} -> {:named, union}
      :error -> nil
    end
  end

  defp type_of(_other, _env, _ctx), do: nil

  # A type as two places that hold it agree on it: a union or a list by
  # its declared name, any other as it is written, a lattice's as what
  # it keeps.
  defp canonical({lattice, type}, ctx) when lattice in [:min, :max, :witness],
    do: canonical(type, ctx)

  defp canonical(type, ctx) do
    case Schema.value(ctx.schema, type) do
      nil -> type
      declared -> {:named, declared}
    end
  end

  # The constructor a term names where `type` is held (`nil`: nothing
  # says), and the union to write into the term: `nil` for a name one
  # union declares, which needs none.
  defp constructor(%IR.Construct{constructor: name, args: args, type: said}, type, ctx) do
    held =
      case type && Schema.kind(ctx.schema, type) do
        {:union, union, _constructors} -> union
        _other -> nil
      end

    found =
      case {said, Schema.declaring(ctx.schema, name)} do
        {said, _declaring} when is_binary(said) ->
          with {:ok, found} <- Schema.constructor(ctx.schema, name, said), do: {:ok, found, said}

        {nil, [only]} ->
          {:ok, only, nil}

        {nil, [_, _ | _]} when held != nil ->
          with {:ok, found} <- Schema.constructor(ctx.schema, name, held), do: {:ok, found, held}

        {nil, _none_or_unplaced} ->
          :error
      end

    case found do
      {:ok, %{fields: fields}, _union} when length(fields) != length(args) -> :error
      other -> other
    end
  end

  # ---------------------------------------------------------------------------
  # The terms, resolved
  # ---------------------------------------------------------------------------

  defp literal(%IR.Atom{relation: relation, args: args} = atom, env, ctx, found) do
    {args, found} = arguments(relation, args, env, ctx, found)
    {%{atom | args: args}, found}
  end

  defp literal(%IR.Not{literal: inner} = negation, env, ctx, found) do
    {inner, found} = literal(inner, env, ctx, found)
    {%{negation | literal: inner}, found}
  end

  defp literal(%IR.StringConstraint{left: left, right: right} = constraint, env, ctx, found) do
    {left, found} = value(left, :unasked, env, ctx, found)
    {right, found} = value(right, :unasked, env, ctx, found)
    {%{constraint | left: left, right: right}, found}
  end

  defp literal(%IR.Compare{left: left, right: right} = compare, env, ctx, found) do
    type = type_of(uncast(left, ctx), env, ctx) || type_of(uncast(right, ctx), env, ctx)
    {left, found} = value(left, type, env, ctx, found)
    {right, found} = value(right, type, env, ctx, found)
    {%{compare | left: left, right: right}, found}
  end

  defp literal(%IR.Or{alternatives: alternatives} = disjunction, env, ctx, found) do
    {alternatives, found} =
      Enum.map_reduce(alternatives, found, fn alternative, found ->
        env = settle(alternative, env, ctx)
        Enum.map_reduce(alternative, found, &literal(&1, env, ctx, &2))
      end)

    {%{disjunction | alternatives: alternatives}, found}
  end

  defp arguments(relation, {:named, named}, env, ctx, found) do
    {named, found} =
      named
      |> Enum.zip(placed(relation, {:named, named}, ctx))
      |> Enum.map_reduce(found, fn {{field, arg}, {arg, type}}, found ->
        {arg, found} = value(arg, type || :unasked, env, ctx, found)
        {{field, arg}, found}
      end)

    {{:named, named}, found}
  end

  defp arguments(relation, args, env, ctx, found) when is_list(args) do
    Enum.map_reduce(placed(relation, args, ctx), found, fn {arg, type}, found ->
      # An argument no column is found for is the checker's to report,
      # and says nothing of its terms.
      value(arg, type || :unasked, env, ctx, found)
    end)
  end

  # Each argument beside its column's type, `nil` where the relation or
  # the column is not declared.
  defp placed(relation, args, ctx) do
    fields = Map.get(ctx.relations, String.downcase(relation), [])

    case args do
      {:named, named} ->
        by_name = Map.new(fields, fn %IR.Field{name: name, type: type} -> {key(name), type} end)
        for {field, arg} <- named, do: {arg, Map.get(by_name, key(field))}

      args when is_list(args) ->
        types = Enum.map(fields, & &1.type)
        Enum.zip(args, types ++ List.duplicate(nil, max(length(args) - length(types), 0)))
    end
  end

  defp key(name), do: String.downcase(name)

  # A value where `type` is held. `nil` is a place that asks for
  # nothing, where a term of a shared name is an ambiguity; `:unasked`
  # is a place nothing is known of, which is no fault of the term's.
  defp value(%IR.Cast{expr: %IR.Construct{} = term, type: cast} = written, type, env, ctx, found) do
    case uncast(written, ctx) do
      %IR.Construct{} = said ->
        value(said, canonical(cast, ctx), env, ctx, found)

      %IR.Cast{} ->
        {term, found} = value(term, if(type == :unasked, do: :unasked), env, ctx, found)
        {%{written | expr: term}, found}
    end
  end

  defp value(%IR.Construct{constructor: name, args: args} = term, type, env, ctx, found) do
    asked = if type == :unasked, do: nil, else: type

    case constructor(term, asked, ctx) do
      {:ok, %{fields: fields}, union} ->
        {args, found} = fields(args, fields, env, ctx, found)
        {%{term | args: args, type: union}, found}

      :error ->
        case {type, Schema.declaring(ctx.schema, name)} do
          {nil, [%{type: first} | _] = declaring} when term.type == nil ->
            # Read on as the first union's, so that one fault is said once.
            found = [{name, Enum.map(declaring, & &1.type)} | found]
            value(%{term | type: first}, type, env, ctx, found)

          _placed_or_undeclared ->
            {args, found} =
              Enum.map_reduce(args, found, &value(&1, :unasked, env, ctx, &2))

            {%{term | args: args}, found}
        end
    end
  end

  defp value(%IR.Tuple{elements: elements} = tuple, type, env, ctx, found) do
    case type not in [nil, :unasked] && Schema.kind(ctx.schema, type) do
      {:tuple, fields} when length(fields) == length(elements) ->
        {elements, found} = fields(elements, fields, env, ctx, found)
        {%{tuple | elements: elements}, found}

      _other ->
        parts(tuple, type, env, ctx, found)
    end
  end

  defp value(%IR.Cons{head: head, tail: tail} = cell, type, env, ctx, found) do
    case type not in [nil, :unasked] && Schema.kind(ctx.schema, type) do
      {:list, _name, element} ->
        {head, found} = value(head, element, env, ctx, found)
        {tail, found} = value(tail, type, env, ctx, found)
        {%{cell | head: head, tail: tail}, found}

      _other ->
        parts(cell, type, env, ctx, found)
    end
  end

  defp value(%IR.Aggregate{body: body, target: target} = aggregate, _type, env, ctx, found) do
    {body, found} = Enum.map_reduce(body, found, &literal(&1, env, ctx, &2))

    {target, found} =
      if target == nil, do: {nil, found}, else: value(target, :unasked, env, ctx, found)

    {%{aggregate | body: body, target: target}, found}
  end

  defp value(%IR.Var{} = var, _type, _env, _ctx, found), do: {var, found}

  defp value(%IR.Cast{expr: expr} = cast, _type, env, ctx, found) do
    {expr, found} = value(expr, :unasked, env, ctx, found)
    {%{cast | expr: expr}, found}
  end

  defp value(%_{} = other, type, env, ctx, found), do: parts(other, type, env, ctx, found)

  # The parts of a value that types none of them: each is read as the
  # variable or the term it is. A term there of a shared name is of the
  # union a variable's type or its own cast says, and of none otherwise.
  defp parts(value, type, env, ctx, found) do
    inner = if type == :unasked, do: :unasked, else: nil

    {parts, found} =
      Enum.map_reduce(IR.parts(value), found, &value(&1, inner, env, ctx, &2))

    {put_parts(value, parts), found}
  end

  defp put_parts(%IR.BinOp{} = op, [left, right]), do: %{op | left: left, right: right}
  defp put_parts(%IR.Call{} = call, args), do: %{call | args: args}
  defp put_parts(%IR.Tuple{} = tuple, elements), do: %{tuple | elements: elements}
  defp put_parts(%IR.Construct{} = term, args), do: %{term | args: args}
  defp put_parts(%IR.Cons{} = cell, [head, tail]), do: %{cell | head: head, tail: tail}
  defp put_parts(%IR.Cast{} = cast, [inner]), do: %{cast | expr: inner}
  defp put_parts(leaf, []), do: leaf

  defp fields(args, fields, env, ctx, found) do
    args
    |> Enum.zip(fields)
    |> Enum.map_reduce(found, fn {arg, {_name, field}}, found ->
      value(arg, field, env, ctx, found)
    end)
  end

  # `as(term, union)` is the term, of that union, where the union
  # declares the term's constructor. Any other cast is left for the
  # checker to read.
  defp uncast(%IR.Cast{expr: %IR.Construct{constructor: name} = term, type: type} = cast, ctx) do
    with {:union, union, _constructors} <- Schema.kind(ctx.schema, type),
         {:ok, _found} <- Schema.constructor(ctx.schema, name, union) do
      %{term | type: union}
    else
      _other -> cast
    end
  end

  defp uncast(other, _ctx), do: other
end
