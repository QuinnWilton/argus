defmodule Herbrand.Typing do
  @moduledoc false

  # The type of each variable and each value of a rule, read off the
  # rule and the program's declarations.
  #
  # This is the one inference every reader after the checker shares: the
  # elaboration (`Herbrand.Elaborate`), the resolution of terms
  # (`Herbrand.Values.Resolve`), the passes that make relations for a
  # rule's values (`Herbrand.Pass.Range`, `Herbrand.Pass.Constructors`)
  # and the reference engine's plan (`Herbrand.Reference.Plan`). The
  # checker (`Herbrand.Check.Types`) decides whether a rule is typed at
  # all, and says why not where it is not. In a rule it accepts, a type
  # is a function of the rule and the declarations, which is what is
  # computed here, so a rule a pass makes is typed as a written one is
  # and nothing has to carry a table from pass to pass.
  #
  # A variable has one type in a conjunction:
  #
  #   * the type of the column it stands in, in an atom, a head or a
  #     negated atom, and of the field it stands in where the argument
  #     is a term, a record or a list;
  #   * the type of the other side of a comparison it is a side of, and
  #     of an arithmetic expression it is an operand of.
  #
  # Each alternative of a disjunction is read with what the rule around
  # it says and what the alternative says itself. A variable an
  # alternative alone types is of that type outside it where no other
  # alternative says otherwise.
  #
  # Types are as declarations spell them (`t:Herbrand.IR.type/0`), a
  # union or a list type by its declared name and a lattice column's as
  # what it keeps, so that a relation made for a variable declares it
  # as the program does.

  alias Herbrand.Check.Types
  alias Herbrand.IR
  alias Herbrand.Values.Schema

  @functions Herbrand.Vocabulary.functions()

  @typedoc "What a rule is typed against: the types, and each relation's columns by its name in lower case."
  @type ctx :: %{schema: Schema.t(), relations: %{String.t() => [IR.Field.t()]}}

  @typedoc "Each variable's type by its name."
  @type env :: %{String.t() => IR.type()}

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
          Map.put_new(acc, Herbrand.Name.key(name), fields)
        end)
    }
  end

  @doc """
  What the literals of one conjunction (a rule's heads among them) say
  of their variables' types, beside what is known: read until nothing
  more is learnt, since a term's fields are typed once the term is.
  """
  @spec variables([IR.literal() | IR.Atom.t()], ctx(), env()) :: env()
  def variables(literals, ctx, env \\ %{}) when is_list(literals) do
    next = Enum.reduce(literals, env, &learn(&1, &2, ctx))
    if next == env, do: env, else: variables(literals, ctx, next)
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
      alternative |> variables(ctx, env) |> Map.drop(Map.keys(env)) |> Map.to_list()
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

  # A component of a record (`Herbrand.Check.Normal`) holds what the record does.
  defp inside({:proj, inner, _index}, env, ctx), do: inside(inner, env, ctx)
  defp inside(%_{} = value, env, ctx), do: Enum.reduce(IR.parts(value), env, &inside(&1, &2, ctx))

  @doc "What a value says of its variables where `type` is held."
  @spec expect(IR.expr(), IR.column_type(), env(), ctx()) :: env()
  def expect(%IR.Var{name: name}, type, env, ctx),
    do: Map.put_new(env, name, canonical(type, ctx))

  def expect(%IR.Construct{args: args} = term, type, env, ctx) do
    case constructor(term, type, ctx) do
      {:ok, %{fields: fields}, _union} ->
        args
        |> Enum.zip(fields)
        |> Enum.reduce(env, fn {arg, {_name, field}}, env -> expect(arg, field, env, ctx) end)

      :error ->
        env
    end
  end

  def expect(%IR.Tuple{elements: elements}, type, env, ctx) do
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

  def expect(%IR.Cons{head: head, tail: tail}, type, env, ctx) do
    case Schema.kind(ctx.schema, type) do
      {:list, _name, element} ->
        tail |> expect(type, expect(head, element, env, ctx), ctx)

      _other ->
        env
    end
  end

  def expect(%IR.Cast{} = cast, _type, env, ctx) do
    case uncast(cast, ctx) do
      %IR.Construct{type: union} = term -> expect(term, {:named, union}, env, ctx)
      %IR.Cast{} -> env
    end
  end

  # Arithmetic's operands are of its type, and so are the arguments of
  # the functions that answer one of them.
  def expect(%IR.BinOp{left: left, right: right}, type, env, ctx),
    do: right |> expect(type, expect(left, type, env, ctx), ctx)

  def expect(%IR.Call{name: name, args: args}, type, env, ctx) when name in ~w[min max range],
    do: Enum.reduce(args, env, &expect(&1, type, &2, ctx))

  def expect(_other, _type, env, _ctx), do: env

  @doc """
  The type a value says itself, or `nil` where only its place says: a
  variable's, a cast's, a term's where it says its union or one union
  alone declares its name, a function's value, and arithmetic's as its
  operands'. A number written out is of the type of what it meets.
  """
  @spec type_of(IR.expr(), env(), ctx()) :: IR.type() | nil
  def type_of(%IR.Var{name: name}, env, _ctx), do: Map.get(env, name)
  def type_of(%IR.Cast{type: type}, _env, ctx), do: canonical(type, ctx)

  def type_of(%IR.Construct{} = term, _env, ctx) do
    case Schema.constructor(ctx.schema, term) do
      {:ok, %{type: union}} -> {:named, union}
      :error -> nil
    end
  end

  def type_of(%IR.Str{}, _env, _ctx), do: :symbol
  def type_of(%IR.Bool{}, _env, _ctx), do: :bool

  def type_of(%IR.BinOp{left: left, right: right}, env, ctx),
    do: meeting(type_of(left, env, ctx), type_of(right, env, ctx), ctx)

  # `min`, `max` and `range` are of their arguments' one type.
  def type_of(%IR.Call{name: name, args: args}, env, ctx) when name in ~w[min max range] do
    Enum.reduce(args, nil, &meeting(&2, type_of(&1, env, ctx), ctx))
  end

  # Any other function answers the type the language gives it.
  def type_of(%IR.Call{name: name}, _env, _ctx) do
    case @functions do
      %{^name => {:variadic, _takes, answers}} -> answers
      %{^name => {_takes, answers}} -> answers
      _external -> :symbol
    end
  end

  # A count is a number of whatever width it meets, and a mean a float
  # of whatever width, whatever it is the mean of.
  def type_of(%IR.Aggregate{op: op}, _env, _ctx) when op in [:count, :mean], do: nil
  def type_of(%IR.Aggregate{target: target}, env, ctx), do: type_of(target, env, ctx)
  def type_of(_other, _env, _ctx), do: nil

  # The type two operands of one operation have together: the type of
  # either where they are of one, which a checked program's are but
  # for two integer types as its author wrote them. Those meet at the
  # narrowest integer type that holds every value of both
  # (`Herbrand.Check.Types.holding/2`), and the elaboration writes the
  # widening out (`Herbrand.Elaborate`), so only it reads a rule where
  # this is not the first operand's type.
  defp meeting(nil, type, _ctx), do: type
  defp meeting(type, nil, _ctx), do: type

  defp meeting(left, right, ctx) do
    with one when one != nil <- primitive(left, ctx),
         other when other != nil and other != one <- primitive(right, ctx),
         true <- Types.integer?(one) and Types.integer?(other),
         wide when wide != nil <- Types.holding(one, other) do
      cond do
        wide == one -> left
        wide == other -> right
        true -> wide
      end
    else
      _one_type -> left
    end
  end

  @doc """
  The primitive a type is held as: its own, or the one a subtype or an
  alias comes to. `nil` for a record, a union or a list.
  """
  @spec primitive(IR.type() | nil, ctx()) :: IR.primitive() | nil
  def primitive(nil, _ctx), do: nil

  def primitive(type, ctx) do
    case Schema.kind(ctx.schema, type) do
      {:scalar, primitive} -> primitive
      _other -> nil
    end
  end

  @doc """
  A type as two places that hold it agree on it: a union or a list by
  its declared name, any other as it is written, a lattice's as what
  it keeps.
  """
  @spec canonical(IR.column_type(), ctx()) :: IR.type()
  def canonical({lattice, type}, ctx) when lattice in [:min, :max, :witness],
    do: canonical(type, ctx)

  def canonical(type, ctx) do
    case Schema.value(ctx.schema, type) do
      nil -> type
      declared -> {:named, declared}
    end
  end

  @doc """
  The constructor a term names where `type` is held (`nil`: nothing
  says), and the union to write into the term: `nil` for a name one
  union declares, which needs none.
  """
  @spec constructor(IR.Construct.t(), IR.column_type() | nil, ctx()) ::
          {:ok, Schema.constructor(), String.t() | nil} | :error
  def constructor(%IR.Construct{constructor: name, args: args, type: said}, type, ctx) do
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

  @doc """
  Each argument beside its column's type, `nil` where the relation or
  the column is not declared.
  """
  @spec placed(String.t(), IR.arguments(), ctx()) :: [{IR.expr(), IR.column_type() | nil}]
  def placed(relation, args, ctx) do
    fields = Map.get(ctx.relations, Herbrand.Name.key(relation), [])

    case args do
      {:named, named} ->
        by_name =
          Map.new(fields, fn %IR.Field{name: name, type: type} ->
            {Herbrand.Name.key(name), type}
          end)

        for {field, arg} <- named, do: {arg, Map.get(by_name, Herbrand.Name.key(field))}

      args when is_list(args) ->
        types = Enum.map(fields, & &1.type)
        Enum.zip(args, types ++ List.duplicate(nil, max(length(args) - length(types), 0)))
    end
  end

  @doc """
  `as(term, union)` as the term, of that union, where the union
  declares the term's constructor. Any other value is itself.
  """
  @spec uncast(IR.expr(), ctx()) :: IR.expr()
  def uncast(%IR.Cast{expr: %IR.Construct{constructor: name} = term, type: type} = cast, ctx) do
    with {:union, union, _constructors} <- Schema.kind(ctx.schema, type),
         {:ok, _found} <- Schema.constructor(ctx.schema, name, union) do
      %{term | type: union}
    else
      _other -> cast
    end
  end

  def uncast(other, _ctx), do: other
end
