defmodule Herbrand.Check.Types do
  @moduledoc """
  The type check of one rewritten rule (`Herbrand.Check.Normal`) or one
  fact against the program's declarations, as FlowLog makes it.

  A value's type is a primitive, a tuple of types, or the kind of a
  constant no context has given a width yet (`:int_lit`, `:float_lit`).
  An integer constant fits any integer type, and takes the width of the
  column, comparison or argument it is written in, which it must fit.
  Nothing else converts: `number` and `int64` do not mix.

  The check runs twice over a rule, as FlowLog's does:

    * by structure, where a named tuple type is the tuple it names;
    * by name, where two named tuple types of one structure are two
      types, and a subtype is its parent's but not the reverse.

  ## Nominal subtypes

  `type func_id :: subtype(symbol)` is a `symbol` to the first pass and a
  type of its own to the second, which holds FlowLog's rules:

    * a variable's type is the most specific of the columns its positive
      atoms put it in, so a `func_id` column joins a `symbol` column and
      the variable is a `func_id`; two subtypes neither of which is the
      other's ancestor do not meet (`H026`), in a positive atom, a
      negated one, or a comparison of two variables (`H027`);
    * a head column takes its own type or a subtype of it, never its
      parent's (`H028`);
    * a constant, arithmetic and a function's value have no nominal
      type, and fill any column of their representation;
    * `as(value, type)` gives a value the type named, between types of
      one representation only (`H029`).

  A rule's first fault ends its check, and is returned as a
  `t:fault/0`, a diagnostic still in the rule's own terms: places are
  paths below the rule, and the caller knows where the rule is.
  """

  alias Herbrand.Check.Normal
  alias Herbrand.IR

  @typedoc "A type by structure."
  @type data :: IR.primitive() | {:tuple, [data()]}

  @typedoc "A type by structure, or the kind of an unpinned constant."
  @type kind :: data() | :int_lit | :float_lit

  @typedoc "A type by name: a primitive, a declared tuple type or subtype, or a tuple written in place."
  @type tid :: IR.primitive() | {:type, String.t()} | {:inline, [tid()]}

  @type column :: %{name: String.t(), data: data(), tid: tid()}

  @typedoc """
  What a rule is checked against: each relation's columns by its key,
  each named tuple type's component types, and each subtype's parent.
  """
  @type env :: %{
          required(:relations) => %{String.t() => %{name: String.t(), columns: [column()]}},
          required(:tuples) => %{tid() => [tid()]},
          required(:parents) => %{tid() => tid()},
          optional(:names) => %{String.t() => %{name: String.t(), data: data(), tid: tid()}}
        }

  @typedoc "A place in a rule: a path below it, and the text at fault there."
  @type at :: {Normal.path(), String.t() | nil}

  @type fault :: %{
          required(:code) => String.t(),
          required(:message) => String.t(),
          required(:at) => at(),
          optional(:label) => String.t(),
          optional(:labels) => [{at(), String.t()}],
          optional(:notes) => [String.t()],
          optional(:help) => String.t()
        }

  @integers %{
    int8: -0x80..0x7F,
    int16: -0x8000..0x7FFF,
    int32: -0x8000_0000..0x7FFF_FFFF,
    int64: -0x8000_0000_0000_0000..0x7FFF_FFFF_FFFF_FFFF,
    uint8: 0..0xFF,
    uint16: 0..0xFFFF,
    uint32: 0..0xFFFF_FFFF,
    uint64: 0..0xFFFF_FFFF_FFFF_FFFF
  }

  @numeric_or_bool [:int8, :int16, :int32, :int64, :uint8, :uint16, :uint32, :uint64] ++
                     [:f32, :f64, :bool]

  # Each built-in function: the types each argument may have, and the
  # type of its value. `hash` takes one argument or more.
  @builtins %{
    "strlen" => {[[:symbol]], :int32},
    "substr" => {[[:symbol], [:int32], [:int32]], :symbol},
    "ord" => {[[:symbol]], :int32},
    "to_string" => {[@numeric_or_bool], :symbol},
    "to_number" => {[[:symbol]], :int32},
    "cat" => {[[:symbol], [:symbol]], :symbol},
    "hash" => {:variadic, [:symbol | @numeric_or_bool], :uint64}
  }

  @doc "The name a type is written by."
  @spec name(kind() | tid()) :: String.t()
  def name(:symbol), do: "symbol"
  def name(:int32), do: "number"
  def name(:int_lit), do: "an integer"
  def name(:float_lit), do: "a float"
  def name({:tuple, types}), do: "{" <> Enum.map_join(types, ", ", &name/1) <> "}"
  def name({:inline, types}), do: "{" <> Enum.map_join(types, ", ", &name/1) <> "}"
  def name({:type, name}), do: name
  def name(primitive) when is_atom(primitive), do: Atom.to_string(primitive)

  @doc "Whether a type is an integer type."
  @spec integer?(kind()) :: boolean()
  def integer?(type), do: is_map_key(@integers, type)

  @doc "Whether a type is a number type."
  @spec numeric?(kind()) :: boolean()
  def numeric?(type), do: integer?(type) or type in [:f32, :f64]

  # ---------------------------------------------------------------------------
  # Facts
  # ---------------------------------------------------------------------------

  @doc "Checks a fact: constants only, one per column, each of its column's type and width."
  @spec check_fact(IR.Fact.t(), env()) :: :ok | {:error, fault()}
  def check_fact(%IR.Fact{relation: relation, args: args}, env) do
    key = String.downcase(relation)
    %{name: name, columns: columns} = Map.fetch!(env.relations, key)

    with :ok <- plain_constants(args, name) do
      catch_fault(fn ->
        arity!(name, columns, args, [], "the fact")

        for {arg, column} <- Enum.zip(args, columns) do
          constant!(arg, column, name, [])
          pin_column!(arg, column, name, %{}, [])
        end
      end)
    end
  end

  # FlowLog reads a fact's arguments as constants and nothing else, a
  # tuple of constants included.
  defp plain_constants(args, name) do
    case Enum.find(args, &(not constant?(&1))) do
      nil ->
        :ok

      _value ->
        {:error,
         %{
           code: "H024",
           message: "a fact of `#{name}` holds a value that is not a plain constant",
           at: {[], name},
           notes: [
             "a fact's arguments are strings, numbers and booleans; a rule can build a tuple"
           ]
         }}
    end
  end

  # ---------------------------------------------------------------------------
  # Rules
  # ---------------------------------------------------------------------------

  @doc "Checks a rewritten rule by structure, then by name."
  @spec check_rule(Normal.rule(), env()) :: :ok | {:error, fault()}
  def check_rule(rule, env) do
    catch_fault(fn ->
      %{name: name, columns: columns} = columns!(rule.relation, env)
      arity!(name, columns, rule.args, rule.head, "the head")
      rule = resolve_casts(Map.merge(rule, %{name: name, columns: columns}), env)

      bindings = bind_atoms(rule.body, env, %{})
      bindings = bind_aggregates(rule.body, rule, env, bindings)
      check_body(rule.body, env, bindings)
      check_head(rule, bindings)
      by_name(rule, env)
    end)
  end

  # ---------------------------------------------------------------------------
  # Casts name their types
  # ---------------------------------------------------------------------------

  # Every cast of a rule with its type looked up, so that a value's type
  # can be read without the declarations: `{:resolved, type}` in place of
  # the type as written.
  defp resolve_casts(%{args: args, body: body, head: head} = rule, env) do
    %{rule | args: Enum.map(args, &resolve_cast(&1, env, head)), body: resolve_body(body, env)}
  end

  defp resolve_body(body, env) do
    Enum.map(body, fn
      {:compare, op, left, right, path} ->
        {:compare, op, resolve_cast(left, env, path), resolve_cast(right, env, path), path}

      {:aggregate, var, op, target, inner, path} ->
        target = target && resolve_cast(target, env, path)
        {:aggregate, var, op, target, resolve_body(inner, env), path}

      atom ->
        atom
    end)
  end

  defp resolve_cast(%IR.Cast{expr: inner, type: type}, env, path) do
    case named(type, env) do
      {:ok, resolved} ->
        %IR.Cast{expr: resolve_cast(inner, env, path), type: {:resolved, resolved}}

      {:error, unknown} ->
        fault(%{
          code: "H011",
          message: "no type is named `#{unknown}`",
          at: {path, "as"},
          label: "the type this cast gives",
          help: nearest(unknown, declared_types(env))
        })
    end
  end

  defp resolve_cast(%IR.BinOp{left: left, right: right} = op, env, path),
    do: %{op | left: resolve_cast(left, env, path), right: resolve_cast(right, env, path)}

  defp resolve_cast(%IR.Call{args: args} = call, env, path),
    do: %{call | args: Enum.map(args, &resolve_cast(&1, env, path))}

  defp resolve_cast(%IR.Tuple{elements: elements} = tuple, env, path),
    do: %{tuple | elements: Enum.map(elements, &resolve_cast(&1, env, path))}

  defp resolve_cast({:proj, tuple, index}, env, path),
    do: {:proj, resolve_cast(tuple, env, path), index}

  defp resolve_cast(other, _env, _path), do: other

  defp declared_types(env),
    do: for({_key, %{name: name}} <- Map.get(env, :names, %{}), do: name)

  # A type as a cast names it, by structure and by name.
  defp named({:named, name}, env) do
    with :error <- Map.fetch(Map.get(env, :names, %{}), String.downcase(name)),
         do: {:error, name}
  end

  defp named({:tuple, fields}, env) do
    fields
    |> Enum.reduce_while({:ok, []}, fn {_field, type}, {:ok, acc} ->
      case named(type, env) do
        {:ok, resolved} -> {:cont, {:ok, [resolved | acc]}}
        {:error, _unknown} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, resolved} ->
        resolved = Enum.reverse(resolved)
        data = {:tuple, Enum.map(resolved, & &1.data)}
        tid = {:inline, Enum.map(resolved, & &1.tid)}
        {:ok, %{name: name(tid), data: data, tid: tid}}

      error ->
        error
    end
  end

  defp named(primitive, _env) when is_atom(primitive),
    do: {:ok, %{name: name(primitive), data: primitive, tid: primitive}}

  defp catch_fault(check) do
    check.()
    :ok
  catch
    {:fault, fault} -> {:error, fault}
  end

  @spec fault(map()) :: no_return()
  defp fault(fault), do: throw({:fault, fault})

  defp columns!(relation, env), do: Map.fetch!(env.relations, String.downcase(relation))

  defp arity!(name, columns, args, path, what) do
    if length(args) != length(columns) do
      fault(%{
        code: "H003",
        message:
          "#{what} `#{name}` gives #{count(length(args), "argument")} and the relation has #{count(length(columns), "column")}",
        at: {path, name},
        label: "its columns are #{Enum.map_join(columns, ", ", &"`#{&1.name}`")}"
      })
    end
  end

  defp count(1, noun), do: "1 #{noun}"
  defp count(n, noun), do: "#{n} #{noun}s"

  # Positive atoms bind: a variable takes the type of the first column it
  # fills, and every other column it fills has that type.
  defp bind_atoms(body, env, bindings) do
    Enum.reduce(body, bindings, fn
      {:atom, :positive, relation, args, path}, bindings ->
        %{name: name, columns: columns} = columns!(relation, env)
        arity!(name, columns, args, path, "the atom")

        args
        |> Enum.zip(columns)
        |> Enum.reduce(bindings, &bind_arg(&1, name, path, &2))

      {:aggregate, _var, _op, _target, inner, _path}, bindings ->
        bind_atoms(inner, env, bindings)

      _other, bindings ->
        bindings
    end)
  end

  defp bind_arg({%IR.Var{name: var}, column}, relation, path, bindings) do
    use = %{type: column.data, path: path, relation: relation, column: column.name}

    case bindings do
      %{^var => %{type: type} = first} when type != column.data -> disagree!(var, first, use)
      %{^var => _same} -> bindings
      _unbound -> Map.put(bindings, var, use)
    end
  end

  defp bind_arg({arg, column}, relation, path, bindings) do
    constant!(arg, column, relation, path)
    bindings
  end

  @spec disagree!(String.t(), map(), map()) :: no_return()
  defp disagree!(var, first, later) do
    fault(%{
      code: "H012",
      message: "field types disagree",
      at: {later.path, var},
      label: "`#{var}` is #{article(later.type)} here (`#{later.relation}.#{later.column}`)",
      labels: [
        {{first.path, var},
         "`#{var}` is #{article(first.type)} here (`#{first.relation}.#{first.column}`)"}
      ],
      notes: [
        "a variable has one type in a rule: a `#{name(first.type)}` is never a `#{name(later.type)}`"
      ]
    })
  end

  defp article(type), do: "a `#{name(type)}`"

  # A constant in an atom or a fact: of the column's kind.
  defp constant!(%IR.Wildcard{}, _column, _relation, _path), do: :ok

  defp constant!(arg, column, relation, path) do
    kind = literal_kind(arg)

    if kind != nil and not fits?(kind, column.data) do
      fault(%{
        code: "H013",
        message:
          "a #{written(kind)} is given where `#{relation}.#{column.name}` holds a `#{name(column.data)}`",
        at: {path, spelled(arg)},
        label: "`#{relation}.#{column.name}` is a `#{name(column.data)}`"
      })
    end
  end

  defp written(:symbol), do: "string"
  defp written(:int_lit), do: "number"
  defp written(:float_lit), do: "float"
  defp written(:bool), do: "boolean"

  defp literal_kind(%IR.Int{}), do: :int_lit
  defp literal_kind(%IR.Float{}), do: :float_lit
  defp literal_kind(%IR.Str{}), do: :symbol
  defp literal_kind(%IR.Bool{}), do: :bool
  defp literal_kind(_other), do: nil

  defp constant?(value), do: literal_kind(value) != nil

  @doc "A constant as a rule module spells it, for finding it in the source."
  @spec spelled(Normal.value()) :: String.t() | nil
  def spelled(%IR.Int{value: value}), do: Integer.to_string(value)
  def spelled(%IR.Str{value: value}), do: inspect(value)
  def spelled(%IR.Bool{value: value}), do: to_string(value)
  def spelled(%IR.Float{text: text}), do: text
  def spelled(%IR.Var{name: name}), do: if(Normal.made?(name), do: nil, else: name)
  def spelled(%IR.Call{name: "cat"}), do: "<>"
  def spelled(%IR.Call{name: name}), do: name
  def spelled(%IR.Cast{}), do: "as"
  def spelled(_other), do: nil

  # ---------------------------------------------------------------------------
  # Aggregates
  # ---------------------------------------------------------------------------

  # An aggregate's variable has the type of its value: a count's is an
  # integer of the width its first use asks, `number` when none does.
  defp bind_aggregates(body, rule, env, bindings) do
    Enum.reduce(body, bindings, fn
      {:aggregate, var, op, target, inner, path}, bindings ->
        bindings = bind_aggregates(inner, nil, env, bindings)

        case aggregate_kind(op, target, bindings, path) do
          nil ->
            bindings

          kind when kind in [:int_lit, :float_lit] ->
            literal = Map.put(bindings, var, %{type: kind, path: path})
            asked = first_use(rule, body, var, kind, literal)
            type = asked || if(rule, do: default(op, kind), else: kind)
            Map.put(bindings, var, %{type: type, path: path})

          kind ->
            Map.put(bindings, var, %{type: kind, path: path})
        end

      _other, bindings ->
        bindings
    end)
  end

  defp aggregate_kind(:count, _target, _bindings, _path), do: :int_lit

  defp aggregate_kind(op, target, bindings, path) do
    case infer(target, bindings, path) do
      nil ->
        nil

      kind ->
        if not numeric?(defaulted(kind)) do
          fault(%{
            code: "H025",
            message: "`#{op}` is taken of a `#{name(defaulted(kind))}`, which is not a number",
            at: {path, Atom.to_string(op)}
          })
        end

        if op == :mean, do: :float_lit, else: kind
    end
  end

  defp default(:mean, _kind), do: :f64
  defp default(_op, kind), do: defaulted(kind)

  # The first width a use of `var` asks: a head column it fills, then a
  # comparison it takes part in.
  defp first_use(rule, body, var, kind, bindings) do
    from_head(rule, var, kind, bindings) || from_body(body, var, kind, bindings)
  end

  defp from_head(nil, _var, _kind, _bindings), do: nil

  defp from_head(%{args: args, head: path, columns: columns}, var, kind, b) do
    args
    |> Enum.zip(columns)
    |> Enum.find_value(fn
      {%IR.Var{name: ^var}, column} ->
        fitting(kind, column.data)

      {%IR.Var{}, _column} ->
        nil

      {arg, column} ->
        if var in Normal.vars(arg) do
          found = infer(arg, b, path)
          fitting(kind, if(found in [nil, :int_lit, :float_lit], do: column.data, else: found))
        end
    end)
  end

  defp from_body(body, var, kind, bindings) do
    Enum.find_value(body, fn
      {:compare, op, left, right, path} when is_atom(op) ->
        if var in Normal.vars(left) or var in Normal.vars(right) do
          asked = merged(infer(left, bindings, path), infer(right, bindings, path))
          concrete(kind, asked)
        end

      {:aggregate, _var, _op, target, inner, path} ->
        from_target = if target && var in Normal.vars(target), do: infer(target, bindings, path)
        concrete(kind, from_target) || from_body(inner, var, kind, bindings)

      _other ->
        nil
    end)
  end

  defp merged(nil, right), do: right
  defp merged(left, nil), do: left
  defp merged(left, right), do: merge(left, right)

  defp concrete(_kind, asked) when asked in [nil, :int_lit, :float_lit], do: nil
  defp concrete(kind, asked), do: fitting(kind, asked)

  defp fitting(kind, asked), do: if(fits?(kind, asked), do: asked)

  # ---------------------------------------------------------------------------
  # The body, literal by literal
  # ---------------------------------------------------------------------------

  defp check_body(body, env, bindings) do
    Enum.each(body, fn
      {:atom, :positive, relation, args, path} ->
        pin_atom(relation, args, path, env, bindings)

      {:atom, :negative, relation, args, path} ->
        %{name: name, columns: columns} = columns!(relation, env)
        arity!(name, columns, args, path, "the atom")

        for {arg, column} <- Enum.zip(args, columns),
            do: negated_arg(arg, column, name, path, bindings)

        pin_atom(relation, args, path, env, bindings)

      {:compare, op, left, right, path} ->
        compare(op, left, right, path, bindings)

      {:aggregate, var, op, target, inner, path} ->
        with %{type: type} <- bindings[var], target when target != nil <- target do
          wanted =
            if op == :mean, do: defaulted(infer(target, bindings, path) || type), else: type

          pin!(target, wanted, bindings, path)
        end

        check_body(inner, env, bindings)
    end)
  end

  defp pin_atom(relation, args, path, env, bindings) do
    %{name: name, columns: columns} = columns!(relation, env)

    for {arg, column} <- Enum.zip(args, columns),
        do: pin_column!(arg, column, name, bindings, path)
  end

  # A constant too wide for a column is said to be too wide for that column.
  defp pin_column!(arg, column, relation, bindings, path) do
    pin!(arg, column.data, bindings, path)
  catch
    {:fault, %{code: "H014", label: label} = fault} ->
      fault(%{fault | label: "`#{relation}.#{column.name}` is #{label}"})
  end

  # A negated atom binds nothing: a variable something else bound has the
  # column's type, and one nothing bound is the safety check's.
  defp negated_arg(%IR.Var{name: var}, column, relation, path, bindings) do
    use = %{type: column.data, path: path, relation: relation, column: column.name}

    case bindings do
      %{^var => %{type: type} = first} when type != column.data ->
        disagree!(var, with_place(first, var), use)

      _same_or_unbound ->
        :ok
    end
  end

  defp negated_arg(arg, column, relation, path, _bindings),
    do: constant!(arg, column, relation, path)

  # An aggregate's variable was bound by no column.
  defp with_place(%{relation: _relation} = first, _var), do: first
  defp with_place(first, _var), do: Map.merge(first, %{relation: "count", column: "value"})

  defp compare({constraint, _negated}, left, right, path, bindings) do
    for side <- [left, right], kind = infer(side, bindings, path), kind != :symbol do
      fault(%{
        code: "H015",
        message: "`#{constraint}` tests strings, and is given a `#{name(defaulted(kind))}`",
        at: {path, spelled(side) || Atom.to_string(constraint)}
      })
    end

    pin!(left, :symbol, bindings, path)
    pin!(right, :symbol, bindings, path)
  end

  defp compare(op, left, right, path, bindings) do
    l = infer(left, bindings, path)
    r = infer(right, bindings, path)

    if l != nil and r != nil and merge(l, r) == nil do
      fault(%{
        code: "H015",
        message: "a `#{name(defaulted(l))}` is compared with a `#{name(defaulted(r))}`",
        at: {path, spelled(left) || spelled(right)},
        label: "this is a `#{name(defaulted(l))}`",
        labels:
          if(spelled(right) && spelled(left),
            do: [{{path, spelled(right)}, "and this a `#{name(defaulted(r))}`"}],
            else: []
          ),
        notes: ["values of different types are never equal, and have no order"]
      })
    end

    kind = l || r

    if op not in [:eq, :ne] and kind != nil and not ordered?(defaulted(kind)) do
      fault(%{
        code: "H015",
        message: "a `#{name(defaulted(kind))}` has no order to compare by",
        at: {path, spelled(left) || spelled(right)}
      })
    end

    case merged(l, r) do
      nil ->
        :ok

      target ->
        pin!(left, defaulted(target), bindings, path)
        pin!(right, defaulted(target), bindings, path)
    end
  end

  defp ordered?(type), do: numeric?(type) or type == :symbol

  # ---------------------------------------------------------------------------
  # The head
  # ---------------------------------------------------------------------------

  defp check_head(%{args: args, head: path, columns: columns, name: relation}, b) do
    for {arg, column} <- Enum.zip(args, columns), do: head_arg(arg, column, relation, path, b)
  end

  defp head_arg(%IR.Var{name: var}, column, relation, path, bindings) do
    case bindings do
      %{^var => %{type: type}} when type != column.data ->
        head_fault(var, type, column, relation, path)

      _same_or_unbound ->
        :ok
    end
  end

  defp head_arg(
         %IR.Tuple{elements: elements},
         %{data: {:tuple, types}} = column,
         relation,
         path,
         b
       ) do
    tuple!(elements, types, "`#{relation}.#{column.name}`", path, b)
  end

  defp head_arg(arg, column, relation, path, bindings) do
    kind = infer(arg, bindings, path)

    cond do
      kind == nil or fits?(kind, column.data) ->
        pin_column!(arg, column, relation, bindings, path)

      constant?(arg) ->
        constant!(arg, column, relation, path)

      true ->
        head_fault(spelled(arg), defaulted(kind), column, relation, path)
    end
  end

  @spec head_fault(String.t() | nil, kind(), column(), String.t(), Normal.path()) :: no_return()
  defp head_fault(token, type, column, relation, path) do
    fault(%{
      code: "H019",
      message:
        "a `#{name(type)}` is derived where `#{relation}.#{column.name}` holds a `#{name(column.data)}`",
      at: {path, token},
      label: "this is a `#{name(type)}`"
    })
  end

  # A tuple written in a head, component by component, so that a constant
  # takes the width of its own component.
  defp tuple!(elements, types, what, path, bindings) do
    if length(elements) != length(types) do
      fault(%{
        code: "H018",
        message:
          "a tuple of #{count(length(elements), "value")} is given where #{what} holds #{count(length(types), "component")}",
        at: {path, nil}
      })
    end

    for {element, type} <- Enum.zip(elements, types) do
      case {element, type} do
        {%IR.Tuple{elements: inner}, {:tuple, inner_types}} ->
          tuple!(inner, inner_types, "a component of #{what}", path, bindings)

        {%IR.Tuple{}, _scalar} ->
          fault(%{
            code: "H018",
            message: "a tuple is given where a component of #{what} holds a `#{name(type)}`",
            at: {path, nil}
          })

        _value ->
          kind = infer(element, bindings, path)

          if kind != nil and not fits?(kind, type) do
            fault(%{
              code: "H018",
              message:
                "a `#{name(defaulted(kind))}` is given where a component of #{what} holds a `#{name(type)}`",
              at: {path, spelled(element)}
            })
          end

          pin!(element, type, bindings, path)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Values
  # ---------------------------------------------------------------------------

  @doc "The kind two kinds make together, or `nil` when they do not mix."
  @spec merge(kind(), kind()) :: kind() | nil
  def merge(same, same), do: same
  def merge(:int_lit, other), do: if(integer?(other), do: other)
  def merge(other, :int_lit), do: if(integer?(other), do: other)
  def merge(:float_lit, other) when other in [:f32, :f64], do: other
  def merge(other, :float_lit) when other in [:f32, :f64], do: other
  def merge(_one, _other), do: nil

  @doc "Whether a value of `kind` can stand where `expected` is held."
  @spec fits?(kind(), data()) :: boolean()
  def fits?(:int_lit, expected), do: integer?(expected)
  def fits?(:float_lit, expected), do: expected in [:f32, :f64]
  def fits?(kind, expected), do: kind == expected

  defp defaulted(:int_lit), do: :int32
  defp defaulted(:float_lit), do: :f32
  defp defaulted(kind), do: kind

  # The kind of a value, or `nil` when nothing it reads is bound (which
  # the safety check reports).
  defp infer(%IR.Var{name: name}, bindings, _path) do
    case bindings do
      %{^name => %{type: type}} -> type
      _unbound -> nil
    end
  end

  defp infer(%IR.BinOp{op: op, left: left, right: right} = whole, bindings, path) do
    l = infer(left, bindings, path)
    r = infer(right, bindings, path)

    if l != nil and r != nil and merge(l, r) == nil do
      fault(%{
        code: "H016",
        message: "arithmetic mixes a `#{name(defaulted(l))}` and a `#{name(defaulted(r))}`",
        at: {path, spelled(left) || spelled(right)},
        notes: ["nothing converts between types: `number` and `int64` do not add"]
      })
    end

    kind = merged(l, r)

    if kind != nil and not arithmetic?(op, defaulted(kind)) do
      fault(%{
        code: "H016",
        message: "`#{operator(op)}` is applied to a `#{name(defaulted(kind))}`",
        at: {path, spelled(left) || spelled(whole)},
        help: if(kind == :symbol, do: "`a <> b` joins two strings")
      })
    end

    kind
  end

  defp infer(%IR.Call{name: name, args: args}, bindings, path) do
    case @builtins do
      %{^name => {:variadic, allowed, result}} when args != [] ->
        Enum.each(args, &argument!(&1, allowed, name, bindings, path))
        result

      %{^name => {params, result}} when is_list(params) and length(params) == length(args) ->
        for {arg, allowed} <- Enum.zip(args, params),
            do: argument!(arg, allowed, name, bindings, path)

        result

      %{^name => signature} ->
        takes =
          case signature do
            {:variadic, _allowed, _result} -> "one argument or more"
            {params, _result} -> count(length(params), "argument")
          end

        fault(%{
          code: "H017",
          message: "`#{name}` takes #{takes} and is given #{length(args)}",
          at: {path, name}
        })

      _unknown ->
        fault(%{
          code: "H017",
          message: "no function is named `#{name}`",
          at: {path, name},
          help: nearest(name, Map.keys(@builtins))
        })
    end
  end

  defp infer(%IR.Tuple{elements: elements}, bindings, path) do
    kinds = Enum.map(elements, &infer(&1, bindings, path))
    if nil in kinds, do: nil, else: {:tuple, Enum.map(kinds, &defaulted/1)}
  end

  defp infer({:proj, tuple, index}, bindings, path) do
    case infer(tuple, bindings, path) do
      nil ->
        nil

      {:tuple, types} when index < length(types) ->
        Enum.at(types, index)

      {:tuple, types} ->
        fault(%{
          code: "H018",
          message: "a tuple of #{count(length(types), "component")} is taken apart into more",
          at: {path, spelled(tuple)}
        })

      other ->
        fault(%{
          code: "H018",
          message: "a `#{name(defaulted(other))}` is taken apart as a tuple",
          at: {path, spelled(tuple)}
        })
    end
  end

  # A cast names a value's type and converts nothing, so its operand is
  # of the type's representation already. A constant takes the width the
  # cast names.
  defp infer(%IR.Cast{expr: inner, type: {:resolved, target}} = cast, bindings, path) do
    case infer(inner, bindings, path) do
      nil ->
        nil

      {:tuple, _components} = kind ->
        # FlowLog compares a tuple's representation only when the operand
        # is a variable or a cast: a tuple written in place is checked
        # where it is used.
        given =
          case inner do
            %IR.Var{} -> kind
            %IR.Cast{type: {:resolved, %{data: data}}} -> data
            _built -> target.data
          end

        if given != target.data, do: cast_fault(cast, given, target, path)
        kind

      kind ->
        if not fits?(kind, target.data), do: cast_fault(cast, defaulted(kind), target, path)
        target.data
    end
  end

  # A cast whose type was never looked up is a value outside a rule.
  defp infer(%IR.Cast{expr: inner}, bindings, path), do: infer(inner, bindings, path)
  defp infer(%IR.Wildcard{}, _bindings, _path), do: nil
  defp infer(constant, _bindings, _path), do: literal_kind(constant)

  @spec cast_fault(IR.Cast.t(), kind(), map(), Normal.path()) :: no_return()
  defp cast_fault(%IR.Cast{expr: inner}, given, target, path) do
    held =
      if name(target.data) == target.name,
        do: "`#{target.name}`",
        else: "`#{target.name}`, which is a `#{name(target.data)}`"

    fault(%{
      code: "H029",
      message: "`as` reads a `#{name(given)}` as #{held}",
      at: {path, spelled(inner) || "as"},
      label: "this is a `#{name(given)}`",
      notes: [
        "a cast names a value's type and converts nothing: it is between types of one representation"
      ],
      help:
        if(target.data == :symbol and numeric?(given),
          do: "`to_string(n)` makes a string of a number"
        )
    })
  end

  defp argument!(arg, allowed, function, bindings, path) do
    kind = infer(arg, bindings, path)

    if kind != nil and not Enum.any?(allowed, &fits?(kind, &1)) do
      fault(%{
        code: "H017",
        message:
          "`#{shown(function)}` is given a `#{name(defaulted(kind))}` and takes #{one_of(allowed)}",
        at: {path, spelled(arg) || shown(function)},
        label: "this is a `#{name(defaulted(kind))}`",
        help:
          if(function == "cat" and numeric?(defaulted(kind)),
            do: "`to_string(n)` makes a string of a number"
          )
      })
    end
  end

  defp shown("cat"), do: "<>"
  defp shown(function), do: function

  defp one_of([type]), do: "a `#{name(type)}`"
  defp one_of([:symbol | _rest]), do: "a string, a number or a boolean"
  defp one_of(_types), do: "a number or a boolean"

  defp arithmetic?(op, type) when op in [:band, :bor, :bxor, :bshl, :bshr, :bshru],
    do: integer?(type)

  defp arithmetic?(_op, type), do: numeric?(type)

  defp operator(:add), do: "+"
  defp operator(:sub), do: "-"
  defp operator(:mul), do: "*"
  defp operator(:div), do: "/"
  defp operator(:mod), do: "%"
  defp operator(:pow), do: "^"
  defp operator(op), do: Atom.to_string(op)

  # Gives every integer constant of a value the width `target` asks, which
  # it must fit. A function's arguments take their own types' widths.
  defp pin!(%IR.Int{value: value} = constant, target, _bindings, path) do
    case @integers do
      %{^target => range} ->
        if value not in range do
          first..last//_ = range

          fault(%{
            code: "H014",
            message: "#{value} does not fit a `#{name(target)}`",
            at: {path, spelled(constant)},
            label: "a `#{name(target)}`, which holds #{first} to #{last}",
            help: if(target == :int32, do: "an `int64` column holds it")
          })
        end

      _not_an_integer_type ->
        :ok
    end
  end

  defp pin!(%IR.BinOp{left: left, right: right}, target, bindings, path) do
    pin!(left, target, bindings, path)
    pin!(right, target, bindings, path)
  end

  defp pin!(%IR.Call{args: args}, _target, bindings, path) do
    for arg <- args,
        kind = infer(arg, bindings, path),
        do: pin!(arg, defaulted(kind), bindings, path)

    :ok
  end

  defp pin!(%IR.Tuple{elements: elements}, {:tuple, types}, bindings, path) do
    for {element, type} <- Enum.zip(elements, types), do: pin!(element, type, bindings, path)
    :ok
  end

  defp pin!(%IR.Cast{expr: inner}, target, bindings, path),
    do: pin!(inner, target, bindings, path)

  defp pin!(_other, _target, _bindings, _path), do: :ok

  # ---------------------------------------------------------------------------
  # By name
  # ---------------------------------------------------------------------------

  # Structure has been checked: what is left is two names for one
  # structure meeting at a variable, a comparison or a head column.
  defp by_name(rule, env) do
    bindings = name_atoms(rule.body, env, %{})
    bindings = name_extremes(rule.body, env, bindings)
    name_body(rule.body, env, bindings)

    for {arg, column} <- Enum.zip(rule.args, rule.columns) do
      case widening(arg, column.tid, env, bindings) do
        nil ->
          :ok

        {found, expected} ->
          if nominal?(found, env) or nominal?(expected, env),
            do: narrowing!(arg, found, expected, rule, column, env)

          fault(%{
            code: "H019",
            message:
              "a `#{name(found)}` is derived where `#{rule.name}.#{column.name}` holds a `#{name(expected)}`",
            at: {rule.head, spelled(arg)},
            notes: ["two named types are two types, even when they hold the same fields"]
          })
      end
    end
  end

  defp name_atoms(body, env, bindings) do
    Enum.reduce(body, bindings, fn
      {:atom, :positive, relation, args, path}, bindings ->
        %{name: name, columns: columns} = columns!(relation, env)

        args
        |> Enum.zip(columns)
        |> Enum.reduce(bindings, &name_arg(&1, name, path, env, true, &2))

      {:aggregate, _var, _op, _target, inner, _path}, bindings ->
        name_atoms(inner, env, bindings)

      _other, bindings ->
        bindings
    end)
  end

  defp name_arg({%IR.Var{name: var}, column}, relation, path, env, bind?, bindings) do
    use = %{type: column.tid, path: path, relation: relation, column: column.name}

    case bindings do
      %{^var => first} ->
        case meet(first.type, column.tid, env) do
          nil ->
            if nominal?(first.type, env) or nominal?(column.tid, env),
              do: siblings!(var, first, use, env),
              else: disagree!(var, first, use)

          type when bind? ->
            Map.put(bindings, var, %{first | type: type})

          _type ->
            bindings
        end

      _unbound when bind? ->
        Map.put(bindings, var, use)

      _unbound ->
        bindings
    end
  end

  defp name_arg(_constant, _relation, _path, _env, _bind?, bindings), do: bindings

  defp name_body(body, env, bindings) do
    Enum.each(body, fn
      {:atom, :negative, relation, args, path} ->
        %{name: name, columns: columns} = columns!(relation, env)

        args
        |> Enum.zip(columns)
        |> Enum.reduce(bindings, &name_arg(&1, name, path, env, false, &2))

      {:compare, _op, left, right, path} ->
        l = single(left, env, bindings)
        r = single(right, env, bindings)

        if l != nil and r != nil and meet(l, r, env) == nil do
          if nominal?(l, env) or nominal?(r, env), do: compared!(left, right, l, r, path, env)

          fault(%{
            code: "H015",
            message: "a `#{name(l)}` is compared with a `#{name(r)}`",
            at: {path, spelled(left) || spelled(right)},
            notes: ["two named types are two types, even when they hold the same fields"]
          })
        end

      {:aggregate, _var, _op, _target, inner, _path} ->
        name_body(inner, env, bindings)

      _positive_atom ->
        :ok
    end)
  end

  # The least or greatest of one value is one of the values, and has its
  # type; a count or a sum is a new number, of no nominal type. An
  # aggregate inside another is named first, since a target may read it.
  defp name_extremes(body, env, bindings) do
    Enum.reduce(body, bindings, fn
      {:aggregate, var, op, target, inner, path}, bindings ->
        bindings = name_extremes(inner, env, bindings)

        with true <- op in [:min, :max] and target != nil,
             type when type != nil <- single(target, env, bindings) do
          Map.put(bindings, var, %{type: type, path: path, relation: "#{op}", column: "value"})
        else
          _no_identity -> bindings
        end

      _other, bindings ->
        bindings
    end)
  end

  # ---------------------------------------------------------------------------
  # Nominal subtypes
  # ---------------------------------------------------------------------------

  defp nominal?(tid, env), do: is_map_key(env.parents, tid)

  defp root(tid, env) do
    case env.parents do
      %{^tid => parent} -> root(parent, env)
      _root -> tid
    end
  end

  @spec siblings!(String.t(), map(), map(), env()) :: no_return()
  defp siblings!(var, first, later, env) do
    fault(%{
      code: "H026",
      message:
        "two nominal types meet in `#{var}`: `#{name(first.type)}` and `#{name(later.type)}`",
      at: {later.path, var},
      label: "`#{var}` is `#{name(later.type)}` here (`#{later.relation}.#{later.column}`)",
      labels: [
        {{first.path, var},
         "`#{var}` is `#{name(first.type)}` here (`#{first.relation}.#{first.column}`)"}
      ],
      notes: [same_representation(first.type, later.type, env)],
      help: relate(first.type, later.type, var, env)
    })
  end

  @spec compared!(Normal.value(), Normal.value(), tid(), tid(), Normal.path(), env()) ::
          no_return()
  defp compared!(left, right, l, r, path, env) do
    fault(%{
      code: "H027",
      message: "`#{name(l)}` is compared with `#{name(r)}`",
      at: {path, spelled(left) || spelled(right)},
      label: "this is `#{name(l)}`",
      labels:
        if(spelled(left) && spelled(right),
          do: [{{path, spelled(right)}, "and this `#{name(r)}`"}],
          else: []
        ),
      notes: [same_representation(l, r, env)],
      help: relate(l, r, spelled(left) || "x", env)
    })
  end

  @spec narrowing!(Normal.value(), tid(), tid(), map(), column(), env()) :: no_return()
  defp narrowing!(arg, found, expected, rule, column, env) do
    token = spelled(arg)
    value = if is_struct(arg, IR.Var), do: token, else: "x"

    {notes, help} =
      if widens?(expected, found, env) do
        {[
           "every `#{name(expected)}` is a `#{name(found)}`, and not every `#{name(found)}` is a `#{name(expected)}`"
         ],
         "read `#{value}` from a column that is `#{name(expected)}`, or write " <>
           "`as(#{value}, #{name(expected)})` if it is one"}
      else
        {[same_representation(found, expected, env)], relate(found, expected, value, env)}
      end

    fault(%{
      code: "H028",
      message:
        "`#{name(found)}` is derived where `#{rule.name}.#{column.name}` holds `#{name(expected)}`",
      at: {rule.head, token},
      label: "this is `#{name(found)}`",
      notes: notes,
      help: help
    })
  end

  defp same_representation(a, b, env) do
    case {root(a, env), root(b, env)} do
      {same, same} ->
        "`#{name(a)}` and `#{name(b)}` are both `#{name(same)}` values and are different " <>
          "types: a column of one never joins a column of the other"

      {_one, _other} ->
        "`#{name(a)}` and `#{name(b)}` are different types"
    end
  end

  # How to go from one nominal type to the other: through a relation the
  # program declares with a column of each, when there is one (which of
  # them is meant is the author's to say), or by a cast.
  defp relate(a, b, value, env) do
    cast = "or, if the one value is meant as both, write `as(#{value}, #{name(b)})`"
    both = "a column of `#{name(a)}` and a column of `#{name(b)}`"

    case relating(a, b, env) do
      [] ->
        "join through a relation that has #{both} to go from one to the other; #{cast}"

      [relation] ->
        "`#{relation}` has #{both}: join through it to go from one to the other; #{cast}"

      relations ->
        "#{listed(relations)} each have #{both}: join through the one that relates them " <>
          "as you mean; #{cast}"
    end
  end

  defp listed(relations) do
    {last, first} = List.pop_at(Enum.map(relations, &"`#{&1}`"), -1)
    Enum.join(first, ", ") <> " and " <> last
  end

  # A few relations holding both types, the narrowest first: a small
  # relation is the likelier to say how the two relate.
  defp relating(a, b, env) do
    candidates =
      for {_key, %{name: relation, columns: columns}} <- env.relations,
          Enum.any?(columns, &(&1.tid == a)) and Enum.any?(columns, &(&1.tid == b)),
          do: {length(columns), relation}

    candidates |> Enum.sort() |> Enum.take(3) |> Enum.map(&elem(&1, 1))
  end

  # The named type of a value that is one variable, cast or component.
  defp single(%IR.Cast{type: {:resolved, %{tid: tid}}}, _env, _bindings), do: tid

  defp single(%IR.Var{name: name}, _env, bindings) do
    case bindings do
      %{^name => %{type: type}} -> type
      _unbound -> nil
    end
  end

  defp single({:proj, tuple, index}, env, bindings) do
    with type when type != nil <- single(tuple, env, bindings),
         %{^type => components} <- env.tuples do
      Enum.at(components, index)
    else
      _no_components -> nil
    end
  end

  defp single(_other, _env, _bindings), do: nil

  # `{found, expected}` when a head value's named type is not the
  # column's nor a subtype of it.
  defp widening(%IR.Tuple{elements: elements} = tuple, expected, env, bindings) do
    case env.tuples do
      %{^expected => components} ->
        elements
        |> Enum.zip(components)
        |> Enum.find_value(fn {element, component} ->
          widening(element, component, env, bindings)
        end)

      _not_a_tuple ->
        widening_single(tuple, expected, env, bindings)
    end
  end

  defp widening(arg, expected, env, bindings), do: widening_single(arg, expected, env, bindings)

  defp widening_single(arg, expected, env, bindings) do
    case single(arg, env, bindings) do
      nil -> nil
      found -> if widens?(found, expected, env), do: nil, else: {found, expected}
    end
  end

  defp widens?(same, same, _env), do: true

  defp widens?(sub, sup, env) do
    case env.parents do
      %{^sub => parent} -> widens?(parent, sup, env)
      _root -> false
    end
  end

  defp meet(a, b, env) do
    cond do
      widens?(a, b, env) -> a
      widens?(b, a, env) -> b
      true -> nil
    end
  end

  # ---------------------------------------------------------------------------
  # Suggestions
  # ---------------------------------------------------------------------------

  @doc """
  A `help` line naming the candidate nearest to `name` by edit distance,
  or `nil` when none is near enough to be what was meant.
  """
  @spec nearest(String.t(), [String.t()]) :: String.t() | nil
  def nearest(name, candidates) do
    length = String.length(name)
    limit = if length <= 3, do: 1, else: max(2, div(length, 3))

    candidates
    |> Enum.uniq()
    |> Enum.map(&{distance(name, &1), &1})
    |> Enum.filter(fn {distance, candidate} -> distance <= limit and candidate != name end)
    |> Enum.min(fn -> nil end)
    |> case do
      nil -> nil
      {_distance, candidate} -> "did you mean `#{candidate}`?"
    end
  end

  # Levenshtein's distance, a row at a time.
  defp distance(a, b) do
    b = String.graphemes(b)

    a
    |> String.graphemes()
    |> Enum.reduce(Enum.to_list(0..length(b)), fn char, [first | _] = row ->
      {next, _diagonal} =
        b
        |> Enum.zip(Enum.zip(row, tl(row)))
        |> Enum.reduce({[first + 1], nil}, fn {other, {diagonal, above}}, {[left | _] = acc, _} ->
          cost = if char == other, do: 0, else: 1
          {[Enum.min([left + 1, above + 1, diagonal + cost]) | acc], nil}
        end)

      Enum.reverse(next)
    end)
    |> List.last()
  end
end
