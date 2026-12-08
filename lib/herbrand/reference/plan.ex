defmodule Herbrand.Reference.Plan do
  @moduledoc false

  # A program made ready for `Herbrand.Reference` to evaluate: its
  # components instantiated, its demanded relations' rules read with
  # their guards (here, from the declarations), its inline relations read
  # as their definition says (`Herbrand.Reference.Inline`), its rules
  # rewritten to one head and one conjunction each
  # (`Herbrand.Check.Normal`), its relations put in strata, and each
  # rule's body put in an order in which every literal can be evaluated.
  #
  # No pass that lowers a feature is run on the way: the plan is of the
  # program as written, and each pass is held to its answer.
  #
  # ## Strata
  #
  # Relations depend on the relations their rules read. Relations that
  # depend on each other in a circle form one stratum and are solved
  # together; the strata are listed dependencies first. Only relations an
  # output depends on are kept, as FlowLog keeps them.
  #
  # ## The order of a body
  #
  # A body is evaluated left to right over a binding of its variables.
  # The order is chosen once, from which variables each literal needs and
  # gives:
  #
  #   * a comparison, a string test or a negated atom runs as soon as its
  #     variables are bound;
  #   * an equality with one side unbound gives that side its value, and
  #     takes a tuple apart;
  #   * a positive atom binds its variables; of several, the one with
  #     most columns already known goes first;
  #   * an aggregate runs once every variable it shares with the rest of
  #     the rule is bound.
  #
  # A recursive rule has one more order for each atom of its own
  # stratum, with that atom first, reading only the rows the last round
  # added.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.Check.Normal
  alias Herbrand.Graph
  alias Herbrand.IR
  alias Herbrand.Reference.Error
  alias Herbrand.Reference.Inline
  alias Herbrand.Reference.Value
  alias Herbrand.Typing
  alias Herbrand.Values.Resolve
  alias Herbrand.Values.Rows
  alias Herbrand.Values.Schema

  @typedoc "A relation's name in lower case, which is what references are matched on."
  @type key :: String.t()

  @typedoc """
  A column's type with every name resolved. A union or a list type is
  its declared name: it may hold itself, and the plan's schema says
  what it holds.
  """
  @type type :: IR.primitive() | {:tuple, [type()]} | {:union, String.t()} | {:list, String.t()}

  @type relation :: %{
          key: key(),
          name: String.t(),
          types: [type()],
          lattice: nil | {non_neg_integer(), :min | :max},
          witnesses: [non_neg_integer()],
          prefer: nil | [non_neg_integer()],
          limit: nil | non_neg_integer(),
          input: boolean()
        }

  @typedoc "An expression ready to evaluate."
  @type expr ::
          {:const, Value.t()}
          | {:var, String.t()}
          | {:arith, IR.arith_op(), Value.int_type() | Value.float_type(), expr(), expr()}
          | {:call, String.t(), [expr()]}
          | {:convert, String.t(), type() | nil, expr()}
          | {:to_integer, IR.primitive(), expr()}
          | {:extremum, :min | :max, [expr()]}
          | {:tuple, [expr()]}
          | {:construct, atom(), [expr()]}
          | {:cons, expr(), expr()}

  @typedoc """
  One column of an atom, read against a row: skipped, held to a
  constant, bound to a variable, checked against a variable bound
  before the atom, or against one the atom's own earlier column bound,
  or, in a negated atom, matched against a term that binds nothing.
  """
  @type column ::
          :skip
          | {:const, Value.t()}
          | {:bind, String.t()}
          | {:check, String.t()}
          | {:same, String.t()}
          | {:match, pattern()}

  @typedoc """
  What an equality's unbound side is matched as: a union value by its
  constructor and fields, a list's cell by its head and tail.
  """
  @type pattern ::
          :skip
          | {:bind, String.t()}
          | {:value, expr()}
          | {:tuple, [pattern()]}
          | {:union, atom(), [pattern()]}
          | {:cons, pattern(), pattern()}

  @type step ::
          {:scan, key(), :full | :delta, [column()], [non_neg_integer()]}
          | {:absent, key(), [column()], [non_neg_integer()]}
          | {:test, IR.compare_op(), expr(), expr()}
          | {:string, :contains, boolean(), expr(), expr()}
          | {:string, :match, boolean(), Value.pattern() | expr(), expr()}
          | {:unify, pattern(), expr()}
          | {:apart, pattern(), expr()}
          | {:range, {:bind, String.t()} | {:test, expr()}, expr(), expr(), Value.int_type()}
          | {:aggregate, String.t(), IR.aggregate_op(), expr() | nil, [step()], [String.t()],
             Value.int_type() | Value.float_type()}

  @type rule :: %{
          head: key(),
          args: [expr()],
          full: [step()],
          deltas: [[step()]],
          tier: non_neg_integer()
        }

  @typedoc """
  One stratum. `prefer` is the relations of the stratum that have a
  preference.
  """
  @type stratum :: %{
          relations: [key()],
          rules: [rule()],
          recursive: boolean(),
          prefer: [key()]
        }

  @type t :: %__MODULE__{
          relations: %{key() => relation()},
          strata: [stratum()],
          outputs: [{String.t(), key()}],
          inputs: [key()],
          facts: %{key() => [[Value.t()]]},
          indexes: %{key() => [[non_neg_integer()]]},
          schema: Schema.t(),
          types: %{String.t() => type()},
          bounds: %{String.t() => bound()},
          columns: Rows.t()
        }

  @typedoc """
  What a union or list type bounds, by the type's declared name: the
  greatest length of a list of it, and how many distinct values of it a
  solve may build. Only a type that bounds either is held.
  """
  @type bound :: %{max: integer() | nil, limit: integer() | nil}

  # The conversion to each integer type, by its name.
  @integer_conversions for type <- ~w[int8 int16 int32 int64 uint8 uint16 uint32 uint64]a,
                           into: %{},
                           do: {"to_#{type}", type}

  @enforce_keys [
    :relations,
    :strata,
    :outputs,
    :inputs,
    :facts,
    :indexes,
    :schema,
    :types,
    :columns
  ]
  defstruct [
    :relations,
    :strata,
    :outputs,
    :inputs,
    :facts,
    :indexes,
    :schema,
    :types,
    :columns,
    bounds: %{}
  ]

  @doc """
  The plan of a whole program. Raises `Herbrand.Reference.Error` for a
  program the reference cannot evaluate, and `ArgumentError` for one
  that is not whole (an include, or an atom with named arguments).
  """
  @spec build(IR.Program.t()) :: t()
  def build(%IR.Program{} = program) do
    for %IR.Include{unit: unit} <- program.statements do
      raise ArgumentError,
            "the program still includes #{inspect(unit)}; the reference evaluates a whole program"
    end

    %IR.Program{statements: statements} =
      instantiated =
      program |> demanded() |> Resolve.program() |> Inline.read()

    schema = Schema.new(instantiated)
    typing = Typing.context(instantiated)
    types = types(statements, schema)
    relations = relations(statements, types)

    rules = for %IR.Rule{} = rule <- statements, normal <- normal(rule, relations), do: normal

    # An output is named as its relation is declared, however the
    # directive spells it.
    outputs =
      for %IR.Output{relation: name} <- statements do
        key = bound!(name, relations)
        {Map.fetch!(relations, key).name, key}
      end

    needed = needed(outputs, rules)
    rules = Enum.filter(rules, &is_map_key(needed, &1.relation))

    strata =
      for members <- strata(Map.keys(needed), rules) do
        inside = Map.from_keys(members, true)
        own = Enum.filter(rules, &is_map_key(inside, &1.relation))
        planned = Enum.map(own, &rule(&1, relations, {{types, schema}, typing}, inside))

        %{
          relations: members,
          rules: planned,
          recursive: Enum.any?(planned, &(&1.deltas != [])),
          prefer: Enum.filter(members, &(relations[&1].prefer != nil))
        }
      end

    %__MODULE__{
      relations: Map.take(relations, Map.keys(needed)),
      strata: strata,
      outputs: outputs,
      inputs: for(%IR.Input{relation: name} <- statements, do: key(name)),
      facts:
        facts(statements, relations, needed, %{
          declared: {types, schema},
          env: %{},
          typing: typing
        }),
      indexes: indexes(strata),
      schema: schema,
      types: types,
      bounds: bounds(schema),
      columns: columns(statements, schema)
    }
  end

  # The inputs' columns, which the rows an input is given are held to
  # (`Herbrand.Values.Rows`).
  defp columns(statements, schema) do
    inputs = for %IR.Input{relation: name} <- statements, into: %{}, do: {key(name), true}

    Rows.new(
      schema,
      for(
        %IR.Relation{name: name, fields: fields} <- statements,
        is_map_key(inputs, key(name)),
        do: {name, fields}
      )
    )
  end

  defp bounds(schema) do
    for name <- Schema.declared(schema),
        bound = %{max: Schema.max(schema, name), limit: Schema.bound(schema, name)},
        bound.max != nil or bound.limit != nil,
        into: %{},
        do: {name, bound}
  end

  # ---------------------------------------------------------------------------
  # Demand
  # ---------------------------------------------------------------------------

  # A demanded relation is derived only for the keys its demand relation
  # holds (`docs/herbrand/semantics.md`, "Demand"): a rule of it holds
  # where its body does and the demand relation holds the head's values
  # in the key's columns. That is evaluated here from the declaration,
  # and not by `Herbrand.Pass.Demand`, so that the pass is held to it.

  # The program with each rule and fact of a demanded relation read so:
  # the demand relation's atom ahead of the body, over the head's values
  # in the key's columns. A head's value that is no variable and no
  # constant is held in a variable of its own, equal to it; a fact is a
  # rule with nothing else in its body; and a rule of several heads is
  # one for each demanded head. The declarations say no demand after.
  defp demanded(%IR.Program{statements: statements} = program) do
    demands =
      for %IR.Relation{name: name, fields: fields, demand: {demand, columns}} <- statements,
          into: %{} do
        places =
          for column <- columns do
            Enum.find_index(fields, &(key(&1.name) == key(column))) ||
              raise Error,
                kind: :unresolved,
                message: "`#{name}` is demanded by a column `#{column}` it does not have"
          end

        {key(name), {demand, places}}
      end

    if demands == %{} do
      program
    else
      %{program | statements: Enum.flat_map(statements, &demanded(&1, demands))}
    end
  end

  defp demanded(%IR.Relation{} = relation, _demands), do: [%{relation | demand: nil}]

  defp demanded(%IR.Fact{relation: relation, args: args} = fact, demands) do
    if is_map_key(demands, key(relation)),
      do: [
        guarded(
          %IR.Atom{relation: relation, args: args},
          [],
          %IR.Rule{heads: [], body: []},
          demands
        )
      ],
      else: [fact]
  end

  defp demanded(%IR.Rule{heads: heads, body: body} = rule, demands) do
    case Enum.split_with(heads, &is_map_key(demands, key(&1.relation))) do
      {[], _free} -> [rule]
      {held, []} -> Enum.map(held, &guarded(&1, body, rule, demands))
      {held, free} -> [%{rule | heads: free} | Enum.map(held, &guarded(&1, body, rule, demands))]
    end
  end

  defp demanded(other, _demands), do: [other]

  defp guarded(%IR.Atom{relation: relation, args: args} = head, body, rule, demands) do
    {demand, places} = Map.fetch!(demands, key(relation))

    {key, held} =
      places
      |> Enum.map(fn place ->
        case Enum.at(args, place) do
          %struct{} = value when struct in [IR.Var, IR.Int, IR.Str, IR.Bool, IR.Float] ->
            {value, []}

          value ->
            var = %IR.Var{name: "@demand_#{place}"}
            {var, [%IR.Compare{op: :eq, left: var, right: value}]}
        end
      end)
      |> Enum.unzip()

    guard = %IR.Atom{relation: demand, args: key}
    %{rule | heads: [head], body: [guard | Enum.concat(held)] ++ body}
  end

  # ---------------------------------------------------------------------------
  # Types and relations
  # ---------------------------------------------------------------------------

  defp types(statements, schema) do
    declared =
      for %IR.TypeDecl{name: name, type: type} = decl <- statements, into: %{} do
        # A union or a list type is its name, wherever it is held.
        type =
          case {Schema.declares?(decl), type} do
            {true, {:union, _constructors}} -> {:union, name}
            {true, {:list, _element, _max}} -> {:list, name}
            {false, type} -> type
          end

        {Herbrand.Name.key(name), type}
      end

    for %IR.TypeDecl{name: name} = decl <- statements,
        Schema.declares?(decl),
        %{fields: fields} <- Schema.constructors(schema, name),
        {_field, type} <- fields,
        do: resolve(type, declared, [])

    Map.new(declared, fn {name, type} -> {name, resolve(type, declared, [name])} end)
  end

  @doc "A type as a declaration of the plan's program names it, resolved."
  @spec type(t(), IR.type()) :: type()
  def type(%__MODULE__{types: types}, type), do: named(type, types)

  defp resolve({kind, name}, _declared, _seen) when kind in [:union, :list] and is_binary(name),
    do: {kind, name}

  defp resolve({kind, _}, _declared, _seen) when kind in [:union],
    do: raise(Error, kind: :unknown_type, message: "a union type is written in place")

  defp resolve({:list, _element, _max}, _declared, _seen),
    do: raise(Error, kind: :unknown_type, message: "a list type is written in place")

  defp resolve({:tuple, fields}, declared, seen),
    do: {:tuple, for({_name, type} <- fields, do: resolve(type, declared, seen))}

  defp resolve({:named, name}, declared, seen) do
    key = Herbrand.Name.key(name)

    cond do
      key in seen ->
        raise Error, kind: :unknown_type, message: "type `#{name}` is defined by itself"

      type = declared[key] ->
        resolve(type, declared, [key | seen])

      true ->
        raise Error, kind: :unknown_type, message: "no type is named `#{name}`"
    end
  end

  defp resolve(primitive, _declared, _seen) when is_atom(primitive), do: primitive

  defp column_type({lattice, type}, types) when lattice in [:min, :max, :witness],
    do: named(type, types)

  defp column_type(type, types), do: named(type, types)

  # A type as a column or a cast names it, resolved.
  defp named({:named, name}, types) do
    case Map.fetch(types, Herbrand.Name.key(name)) do
      {:ok, type} -> type
      :error -> raise Error, kind: :unknown_type, message: "no type is named `#{name}`"
    end
  end

  defp named({:tuple, fields}, types),
    do: {:tuple, for({_name, type} <- fields, do: named(type, types))}

  defp named(primitive, _types), do: resolve(primitive, %{}, [])

  defp relations(statements, types) do
    inputs = for %IR.Input{relation: name} <- statements, into: %{}, do: {key(name), true}

    limits =
      for %IR.Limit{relation: name, rows: rows} <- statements, into: %{}, do: {key(name), rows}

    relations =
      for %IR.Relation{name: name, fields: fields, prefer: by} <- statements do
        lattices =
          for {%IR.Field{type: {lattice, _type}}, index} <- Enum.with_index(fields),
              lattice in [:min, :max],
              do: {index, lattice}

        if length(lattices) > 1 do
          raise Error,
            kind: :unsupported,
            message: "relation `#{name}` has more than one lattice column"
        end

        %{
          key: key(name),
          name: name,
          types: Enum.map(fields, &column_type(&1.type, types)),
          lattice: List.first(lattices),
          witnesses:
            for(
              {%IR.Field{type: {:witness, _type}}, index} <- Enum.with_index(fields),
              do: index
            ),
          prefer:
            by && for({field, index} <- Enum.with_index(fields), field.name in by, do: index),
          limit: limits[key(name)],
          input: is_map_key(inputs, key(name))
        }
      end

    for {key, [_one, _other | _]} <- Enum.group_by(relations, & &1.key) do
      raise Error, kind: :unresolved, message: "relation `#{key}` is declared twice"
    end

    for name <- Map.keys(inputs) ++ Map.keys(limits),
        do: bound!(name, Map.new(relations, &{&1.key, &1}))

    Map.new(relations, &{&1.key, &1})
  end

  defp bound!(name, relations) do
    key = key(name)

    if not is_map_key(relations, key) do
      raise Error,
        kind: :unresolved,
        message: "relation `#{name}` is used and never declared"
    end

    key
  end

  # ---------------------------------------------------------------------------
  # Rules, one head and one conjunction each
  # ---------------------------------------------------------------------------

  defp normal(%IR.Rule{heads: heads, body: body} = rule, relations) do
    for %IR.Atom{args: {:named, _}} <- heads ++ atoms(body) do
      raise ArgumentError, "an atom names its arguments; the reference evaluates a linked program"
    end

    for %{relation: relation, args: args, body: body} <- Normal.expand(rule) do
      %{
        relation: arity!(relation, args, relations),
        args: args,
        body: keyed(body, relations),
        tier: rule.tier
      }
    end
  end

  defp atoms(literals) do
    Enum.flat_map(literals, fn
      %IR.Atom{} = atom -> [atom]
      %IR.Not{literal: %IR.Atom{} = atom} -> [atom]
      %IR.Or{alternatives: alternatives} -> Enum.flat_map(alternatives, &atoms/1)
      _other -> []
    end)
  end

  defp keyed(body, relations) do
    Enum.map(body, fn
      {:atom, sign, relation, args, path} ->
        {:atom, sign, arity!(relation, args, relations), args, path}

      {:aggregate, var, op, target, inner, path} ->
        {:aggregate, var, op, target, keyed(inner, relations), path}

      compare ->
        compare
    end)
  end

  defp arity!(name, args, relations) do
    key = bound!(name, relations)

    if length(args) != length(relations[key].types) do
      raise Error,
        kind: :unresolved,
        message:
          "relation `#{name}` has #{length(relations[key].types)} columns and is given #{length(args)}"
    end

    key
  end

  defp facts(statements, relations, needed, typing) do
    facts =
      for %IR.Fact{relation: name, args: args} <- statements,
          key = fact_key!(name, args, relations),
          is_map_key(needed, key) do
        row =
          args
          |> Enum.zip(relations[key].types)
          |> Enum.map(fn {arg, type} -> constant!(arg, name, type, typing) end)

        {key, row}
      end

    Enum.group_by(facts, &elem(&1, 0), &elem(&1, 1))
  end

  defp fact_key!(_name, {:named, _}, _relations),
    do:
      raise(ArgumentError, "a fact names its arguments; the reference evaluates a linked program")

  defp fact_key!(name, args, relations), do: arity!(name, args, relations)

  # A constant as the value it spells at `type`, which says how wide a
  # float is and what a term's fields hold.
  defp constant!(%IR.Int{value: value}, _name, _type, _typing), do: value
  defp constant!(%IR.Str{value: value}, _name, _type, _typing), do: value
  defp constant!(%IR.Bool{value: value}, _name, _type, _typing), do: value
  defp constant!(%IR.Float{text: text}, _name, type, _typing), do: float!(text, type)

  defp constant!(%IR.Tuple{elements: elements}, name, type, typing) do
    types =
      case type do
        {:tuple, types} when length(types) == length(elements) -> types
        _unknown -> Enum.map(elements, fn _ -> nil end)
      end

    elements
    |> Enum.zip(types)
    |> Enum.map(fn {element, type} -> constant!(element, name, type, typing) end)
    |> List.to_tuple()
  end

  defp constant!(%IR.Construct{args: args} = term, name, _type, typing) do
    types =
      case fields(term, typing) do
        types when is_list(types) and length(types) == length(args) -> types
        _unknown -> Enum.map(args, fn _ -> nil end)
      end

    values =
      args
      |> Enum.zip(types)
      |> Enum.map(fn {arg, type} -> constant!(arg, name, type, typing) end)

    List.to_tuple([tag(term, typing) | values])
  end

  defp constant!(%IR.Cons{head: head, tail: tail}, name, type, typing) do
    [constant!(head, name, element(type, typing), typing) | constant!(tail, name, type, typing)]
  end

  defp constant!(%IR.Nil{}, _name, _type, _typing), do: []

  defp constant!(_other, name, _type, _typing),
    do: raise(Error, kind: :unsupported, message: "a fact of `#{name}` is not constants")

  # A float constant at its type. One that nothing gives a width is an
  # `f32`, as an integer constant is an `int32`.
  defp float!(text, type) do
    type = if Value.float_type?(type), do: type, else: :f32
    {:ok, value} = Value.float_of_decimal(text, type)
    value
  end

  # ---------------------------------------------------------------------------
  # What an output depends on, and in what order
  # ---------------------------------------------------------------------------

  defp reads(body) do
    Enum.flat_map(body, fn
      {:atom, :positive, relation, _args, _path} ->
        [{:positive, relation}]

      {:atom, :negative, relation, _args, _path} ->
        [{:negation, relation}]

      {:aggregate, _var, _op, _target, inner, _path} ->
        for {_how, r} <- reads(inner), do: {:aggregate, r}

      {:compare, _op, _left, _right, _path} ->
        []
    end)
  end

  defp needed(outputs, rules) do
    read =
      Enum.reduce(rules, %{}, fn rule, acc ->
        read = for {_how, relation} <- reads(rule.body), do: relation
        Map.update(acc, rule.relation, read, &(read ++ &1))
      end)

    Graph.reachable(Enum.map(outputs, &elem(&1, 1)), read)
  end

  # The strongly connected components of the graph of relations, each
  # after every component it reads (`Herbrand.Graph`).
  defp strata(relations, rules) do
    edges =
      rules
      |> Enum.group_by(& &1.relation, fn rule -> reads(rule.body) end)
      |> Map.new(fn {relation, reads} -> {relation, reads |> List.flatten() |> Enum.uniq()} end)

    read = Map.new(edges, fn {relation, reads} -> {relation, Enum.map(reads, &elem(&1, 1))} end)
    components = relations |> Graph.components(read) |> Enum.map(&Enum.sort/1)
    component_of = for members <- components, member <- members, into: %{}, do: {member, members}

    for {relation, reads} <- edges,
        {how, read} <- reads,
        how != :positive,
        component_of[read] == component_of[relation] do
      raise Error,
        kind: :unstratified,
        message:
          "`#{relation}` reads `#{read}` in #{if how == :negation, do: "a negation", else: "an aggregate"} inside its own recursion"
    end

    components
  end

  # ---------------------------------------------------------------------------
  # One rule: its variables' types, its body's order, its expressions
  # ---------------------------------------------------------------------------

  defp rule(
         %{relation: head, args: args, body: body, tier: tier},
         relations,
         {{declared, schema}, typing},
         inside
       ) do
    ctx = %{
      types: infer(head, args, body, {declared, schema}, typing),
      declared: declared,
      schema: schema,
      head: head,
      relations: relations
    }

    everywhere = Enum.flat_map(args, &Normal.vars/1) ++ body_vars(body)

    recursive =
      for {{:atom, :positive, relation, _, _}, at} <- Enum.with_index(body),
          is_map_key(inside, relation),
          do: at

    full = order(body, %{}, nil, everywhere, ctx)

    case Enum.uniq(Enum.flat_map(args, &Normal.vars/1)) -- binds(full) do
      [] ->
        :ok

      unbound ->
        raise Error,
          kind: :unsafe,
          message:
            "a rule of `#{head}` has a head variable no literal binds: " <>
              Enum.map_join(unbound, ", ", &"`#{&1}`")
    end

    %{
      head: head,
      args:
        args
        |> Enum.zip(relations[head].types)
        |> Enum.map(fn {arg, type} -> expr(arg, ctx, type) end),
      full: full,
      deltas: Enum.map(recursive, &order(body, %{}, &1, everywhere, ctx)),
      tier: tier
    }
  end

  # The variables a rule's steps give a value.
  defp binds(steps) do
    Enum.flat_map(steps, fn
      {:scan, _relation, _source, columns, _positions} -> for {:bind, name} <- columns, do: name
      {:unify, pattern, _expr} -> pattern_binds(pattern)
      {:range, {:bind, var}, _low, _high, _type} -> [var]
      {:aggregate, var, _op, _target, _steps, _locals, _type} -> [var]
      _test -> []
    end)
  end

  defp pattern_binds({:bind, name}), do: [name]
  defp pattern_binds({:tuple, patterns}), do: Enum.flat_map(patterns, &pattern_binds/1)
  defp pattern_binds({:union, _tag, patterns}), do: Enum.flat_map(patterns, &pattern_binds/1)
  defp pattern_binds({:cons, head, tail}), do: pattern_binds(head) ++ pattern_binds(tail)
  defp pattern_binds(_other), do: []

  defp body_vars(body) do
    Enum.flat_map(body, fn
      {:atom, _sign, _relation, args, _path} ->
        Enum.flat_map(args, &Normal.vars/1)

      {:compare, _op, left, right, _path} ->
        Normal.vars(left) ++ Normal.vars(right)

      {:aggregate, var, _op, target, inner, _path} ->
        [var | Normal.vars(target)] ++ body_vars(inner)
    end)
  end

  # Each variable's type, as the rule's places declare it
  # (`Herbrand.Typing`) and resolved. A variable nothing types is an
  # integer literal's, read at the default width.
  defp infer(head, args, body, {declared, schema}, typing) do
    # The body's columns say a variable's type ahead of the head's.
    literals = Enum.flat_map(body, &literal/1) ++ [%IR.Atom{relation: head, args: args}]

    # A mean that nothing gives a width is an `f64`, and so is what is
    # held equal to it and what reads it (`to_string(m)`).
    sized =
      Enum.reduce(means(body), Typing.variables(literals, typing), &Map.put_new(&2, &1, :f64))

    env = Typing.variables(literals, typing, sized)

    # The declarations ride with the variables' types, under keys no
    # variable has, for the values that are typed by them.
    for {name, type} <- env,
        into: %{declared: {declared, schema}, env: env, typing: typing},
        do: {name, named(type, declared)}
  end

  # The variables a rule's means are held in, an aggregate's own among
  # them.
  defp means(body) do
    Enum.flat_map(body, fn
      {:aggregate, var, :mean, _target, inner, _path} -> [var | means(inner)]
      {:aggregate, _var, _op, _target, inner, _path} -> means(inner)
      _other -> []
    end)
  end

  # A literal of a rewritten rule as the literal that types the same
  # variables: every comparison holds its two sides to one type.
  defp literal({:atom, :positive, relation, args, _path}),
    do: [%IR.Atom{relation: relation, args: args}]

  defp literal({:atom, :negative, relation, args, _path}),
    do: [%IR.Not{literal: %IR.Atom{relation: relation, args: args}}]

  defp literal({:compare, op, left, right, _path}) when is_atom(op),
    do: [%IR.Compare{op: :eq, left: left, right: right}]

  defp literal({:compare, _string_test, _left, _right, _path}), do: []

  defp literal({:aggregate, var, op, target, inner, _path}) do
    aggregate = %IR.Aggregate{op: op, target: target, body: Enum.flat_map(inner, &literal/1)}
    [%IR.Compare{op: :eq, left: %IR.Var{name: var}, right: aggregate}]
  end

  # The types of a constructor's fields, resolved, or `nil` for a name
  # that is no constructor.
  defp fields(%IR.Construct{} = term, %{declared: {declared, schema}}) do
    case Schema.constructor(schema, term) do
      {:ok, %{fields: fields}} -> for {_name, type} <- fields, do: named(type, declared)
      :error -> nil
    end
  end

  # The atom a union value of a term's constructor is tagged with: the
  # constructor's name as its union declares it, however the term spells
  # it, since names are matched without regard to case and a value has
  # one spelling.
  defp tag(%IR.Construct{constructor: written} = term, %{declared: {_declared, schema}}) do
    case Schema.constructor(schema, term) do
      {:ok, %{name: declared}} -> String.to_atom(declared)
      :error -> String.to_atom(written)
    end
  end

  defp element({:list, name}, %{declared: {declared, schema}}) when is_binary(name) do
    case Schema.kind(schema, {:named, name}) do
      {:list, _name, element} -> named(element, declared)
      _other -> nil
    end
  end

  defp element(_type, _types), do: nil

  # A value's type, resolved: what the rule's declarations say of it
  # (`Herbrand.Typing.type_of/3`), a record written in place as its
  # components', and a component of a record as its field's.
  defp type_of({:proj, inner, index}, types) do
    case type_of(inner, types) do
      {:tuple, fields} -> Enum.at(fields, index)
      _other -> nil
    end
  end

  defp type_of(%IR.Tuple{elements: elements}, types) do
    fields = Enum.map(elements, &type_of(&1, types))
    if Enum.all?(fields), do: {:tuple, fields}
  end

  defp type_of(value, %{declared: {declared, _schema}, env: env, typing: typing}) do
    case Typing.type_of(value, env, typing) do
      nil -> nil
      type -> named(type, declared)
    end
  end

  # The body's steps in an order that binds before it reads. `first` is
  # the index of the atom that reads the last round's rows, if any.
  defp order(body, bound, first, everywhere, ctx) do
    indexed = Enum.with_index(body)

    {steps, bound, rest} =
      case first do
        nil ->
          {[], bound, indexed}

        at ->
          {{:atom, :positive, relation, args, _path}, ^at} = Enum.at(indexed, at)
          {columns, bound} = columns(args, relation, bound, ctx)
          {[{:scan, relation, :delta, columns, []}], bound, List.delete_at(indexed, at)}
      end

    schedule(rest, bound, Enum.reverse(steps), everywhere, ctx)
  end

  defp schedule([], _bound, steps, _everywhere, _ctx), do: Enum.reverse(steps)

  defp schedule(rest, bound, steps, everywhere, ctx) do
    choice =
      Enum.find(rest, &ready_test?(&1, bound)) ||
        best_atom(rest, bound) ||
        Enum.find(rest, &ready_range?(&1, bound)) ||
        Enum.find(rest, &ready_aggregate?(&1, bound, everywhere))

    case choice do
      nil ->
        raise Error,
          kind: :unsafe,
          message:
            "a rule of `#{ctx.head}` has a literal whose variables nothing binds: " <>
              Enum.map_join(unbound(rest, bound), ", ", &"`#{&1}`")

      {pred, _at} = chosen ->
        {step, bound} = step(pred, bound, everywhere, ctx)
        schedule(List.delete(rest, chosen), bound, [step | steps], everywhere, ctx)
    end
  end

  defp unbound(rest, bound) do
    rest
    |> Enum.map(&elem(&1, 0))
    |> body_vars()
    |> Enum.uniq()
    |> Enum.reject(&is_map_key(bound, &1))
  end

  defp bound?(value, bound), do: Enum.all?(Normal.vars(value), &is_map_key(bound, &1))

  defp ready_test?({{:atom, :negative, _relation, args, _path}, _at}, bound),
    do: Enum.all?(args, &bound?(&1, bound))

  # A range whose variable has a value already only tests it. One that
  # gives the variable its values waits for the atoms that might.
  defp ready_test?({{:compare, :range, value, range, _path}, _at}, bound),
    do: bound?(value, bound) and bound?(range, bound)

  defp ready_test?({{:compare, :eq, left, right, _path}, _at}, bound) do
    case {bound?(left, bound), bound?(right, bound)} do
      {true, true} -> true
      {true, false} -> pattern?(right, bound)
      {false, true} -> pattern?(left, bound)
      {false, false} -> false
    end
  end

  defp ready_test?({{:compare, _op, left, right, _path}, _at}, bound),
    do: bound?(left, bound) and bound?(right, bound)

  defp ready_test?(_other, _bound), do: false

  # What an equality can give a value to: a variable, or a tuple of such
  # and of values already known.
  # An aggregate's variable has the aggregate's value and no other.
  defp pattern?(%IR.Var{name: name}, _bound),
    do: Normal.anonymous?(name) or not Normal.made?(name)

  defp pattern?(%IR.Tuple{elements: elements}, bound),
    do: Enum.all?(elements, &pattern?(&1, bound))

  defp pattern?(%struct{} = term, bound) when struct in [IR.Construct, IR.Cons],
    do: term |> IR.parts() |> Enum.all?(&pattern?(&1, bound))

  defp pattern?(value, bound), do: bound?(value, bound)

  defp ready_range?({{:compare, :range, %IR.Var{}, range, _path}, _at}, bound),
    do: bound?(range, bound)

  defp ready_range?(_other, _bound), do: false

  defp best_atom(rest, bound) do
    atoms =
      for {{:atom, :positive, _relation, args, _path}, _at} = entry <- rest,
          do: {known(args, bound), entry}

    case atoms do
      [] -> nil
      atoms -> atoms |> Enum.max_by(&elem(&1, 0)) |> elem(1)
    end
  end

  defp known(args, bound) do
    Enum.count(args, fn
      %IR.Var{name: name} -> is_map_key(bound, name)
      %IR.Wildcard{} -> false
      _constant -> true
    end)
  end

  defp ready_aggregate?({{:aggregate, var, _op, target, inner, _path}, _at}, bound, everywhere) do
    own = Normal.vars(target) ++ body_vars(inner)
    Enum.all?(shared(own, var, everywhere), &is_map_key(bound, &1))
  end

  defp ready_aggregate?(_other, _bound, _everywhere), do: false

  # The variables an aggregate shares with the rest of its rule: those
  # the rule names more often than the aggregate does.
  defp shared(own, var, everywhere) do
    inside = Enum.frequencies(own)
    outside = Enum.frequencies(everywhere)

    for {name, count} <- inside,
        name != var,
        not Normal.made?(name),
        outside[name] > count,
        do: name
  end

  defp step({:atom, :positive, relation, args, _path}, bound, _everywhere, ctx) do
    {columns, after_atom} = columns(args, relation, bound, ctx)
    {{:scan, relation, :full, columns, positions(columns)}, after_atom}
  end

  defp step({:atom, :negative, relation, args, _path}, bound, _everywhere, ctx) do
    {columns, _bound} = columns(args, relation, bound, ctx)
    {{:absent, relation, columns, positions(columns)}, bound}
  end

  defp step({:compare, {constraint, negated}, left, right, _path}, bound, _everywhere, ctx) do
    step =
      case {constraint, left} do
        {:match, %IR.Str{value: source}} ->
          {:string, :match, negated, Value.pattern(source), expr(right, ctx, :symbol)}

        _other ->
          {:string, constraint, negated, expr(left, ctx, :symbol), expr(right, ctx, :symbol)}
      end

    {step, bound}
  end

  defp step(
         {:compare, :range, value, %IR.Call{args: [low, high]}, _path},
         bound,
         _everywhere,
         ctx
       ) do
    type =
      integer(type_of(value, ctx.types) || type_of(low, ctx.types) || type_of(high, ctx.types))

    {target, bound} =
      case value do
        %IR.Var{name: var} when not is_map_key(bound, var) ->
          {{:bind, var}, Map.put(bound, var, true)}

        value ->
          {{:test, expr(value, ctx, type)}, bound}
      end

    {{:range, target, expr(low, ctx, type), expr(high, ctx, type), type}, bound}
  end

  defp step({:compare, :range, _left, range, _path}, _bound, _everywhere, ctx) do
    raise Error,
      kind: :unsupported,
      message:
        "a rule of `#{ctx.head}` holds a range that is not `x = range(a, b)`: #{inspect(range)}"
  end

  defp step({:compare, op, left, right, _path}, bound, _everywhere, ctx) do
    type = type_of(left, ctx.types) || type_of(right, ctx.types)

    case {op, bound?(left, bound), bound?(right, bound)} do
      # A value held apart from a term with `_` in it: none the term spells.
      {:ne, true, true} when is_struct(right, IR.Construct) or is_struct(left, IR.Construct) ->
        cond do
          Normal.apart?(left, right) ->
            {pattern, bound} = pattern(right, bound, ctx, type)
            {{:apart, pattern, expr(left, ctx, type)}, bound}

          Normal.apart?(right, left) ->
            {pattern, bound} = pattern(left, bound, ctx, type)
            {{:apart, pattern, expr(right, ctx, type)}, bound}

          true ->
            {{:test, op, expr(left, ctx, type), expr(right, ctx, type)}, bound}
        end

      {_op, true, true} ->
        {{:test, op, expr(left, ctx, type), expr(right, ctx, type)}, bound}

      {:eq, true, false} ->
        {pattern, bound} = pattern(right, bound, ctx, type)
        {{:unify, pattern, expr(left, ctx, type)}, bound}

      {:eq, false, true} ->
        {pattern, bound} = pattern(left, bound, ctx, type)
        {{:unify, pattern, expr(right, ctx, type)}, bound}
    end
  end

  defp step({:aggregate, var, op, target, inner, _path}, bound, everywhere, ctx) do
    steps = schedule(Enum.with_index(inner), bound, [], everywhere, ctx)

    # A mean is a float whatever it is of: its target is computed at
    # the target's own type, and the mean at the type of what it meets,
    # an `f64` where nothing says.
    {type, of} =
      case op do
        :mean ->
          held = ctx.types[var]

          {if(Value.float_type?(held), do: held, else: :f64),
           number(type_of(target, ctx.types) || literal_type(target))}

        :count ->
          type = integer(number(ctx.types[var]))
          {type, type}

        _sum_or_extreme ->
          type = number(ctx.types[var] || (target && type_of(target, ctx.types)))
          {type, type}
      end

    # What tells two matches apart: the variables the aggregate's body
    # names and binds. A `_` is no variable.
    locals =
      for name <- Enum.uniq(body_vars(inner)),
          not is_map_key(bound, name),
          not Normal.made?(name),
          do: name

    target = target && expr(target, ctx, of)
    {{:aggregate, var, op, target, steps, Enum.sort(locals), type}, Map.put(bound, var, true)}
  end

  defp integer(type), do: if(Value.integer_type?(type), do: type, else: :int32)

  defp number(type),
    do: if(Value.integer_type?(type) or Value.float_type?(type), do: type, else: :int32)

  # An atom's columns against the variables bound before it. A variable
  # the atom itself binds twice is bound at its first column and checked
  # at its second, which no index can know.
  defp columns(args, relation, bound, ctx) do
    args
    |> Enum.zip(ctx.relations[relation].types)
    |> Enum.map_reduce(bound, fn {arg, type}, seen -> column(arg, type, bound, seen, ctx) end)
  end

  # A term in an atom: a constant when it names nothing, and otherwise
  # (in a negated atom) a pattern over what is bound, where `_` skips.
  defp column(%struct{} = term, type, _bound, seen, ctx)
       when struct in [IR.Construct, IR.Cons, IR.Nil] do
    if Normal.ground?(term) do
      {{:const, constant!(term, ctx.head, type, ctx.types)}, seen}
    else
      {pattern, _bound} = pattern(term, seen, ctx, type)
      {{:match, pattern}, seen}
    end
  end

  defp column(arg, type, bound, seen, _ctx) do
    case {arg, seen} do
      {%IR.Wildcard{}, seen} ->
        {:skip, seen}

      {%IR.Int{value: value}, seen} ->
        {{:const, value}, seen}

      {%IR.Str{value: value}, seen} ->
        {{:const, value}, seen}

      {%IR.Bool{value: value}, seen} ->
        {{:const, value}, seen}

      {%IR.Float{text: text}, seen} ->
        {{:const, float!(text, type)}, seen}

      {%IR.Var{name: name}, seen} when is_map_key(bound, name) ->
        {{:check, name}, seen}

      {%IR.Var{name: name}, seen} when is_map_key(seen, name) ->
        {{:same, name}, seen}

      {%IR.Var{name: name}, seen} ->
        {{:bind, name}, Map.put(seen, name, true)}

      {other, _seen} ->
        raise Error,
          kind: :unsupported,
          message: "an atom's argument is computed: #{inspect(other)}"
    end
  end

  # The columns an index can find rows by: constants, and variables bound
  # before the atom.
  defp positions(columns) do
    for {column, at} <- Enum.with_index(columns),
        match?({:const, _}, column) or match?({:check, _}, column),
        do: at
  end

  defp pattern(%IR.Var{name: name} = var, bound, ctx, type) do
    cond do
      is_map_key(bound, name) -> {{:value, expr(var, ctx, type)}, bound}
      Normal.anonymous?(name) -> {:skip, bound}
      true -> {{:bind, name}, Map.put(bound, name, true)}
    end
  end

  defp pattern(%IR.Tuple{elements: elements} = tuple, bound, ctx, type) do
    if whole?(tuple, bound) do
      {{:value, expr(tuple, ctx, type)}, bound}
    else
      fields =
        case type do
          {:tuple, fields} when length(fields) == length(elements) -> fields
          _unknown -> Enum.map(elements, fn _ -> nil end)
        end

      {patterns, bound} =
        elements
        |> Enum.zip(fields)
        |> Enum.map_reduce(bound, fn {element, field}, bound ->
          pattern(element, bound, ctx, field)
        end)

      {{:tuple, patterns}, bound}
    end
  end

  defp pattern(%IR.Wildcard{}, bound, _ctx, _type), do: {:skip, bound}

  defp pattern(%IR.Construct{args: args} = term, bound, ctx, type) do
    fields = fields(term, ctx.types)

    if whole?(term, bound) or not is_list(fields) or length(fields) != length(args) do
      {{:value, expr(term, ctx, type)}, bound}
    else
      {patterns, bound} =
        args
        |> Enum.zip(fields)
        |> Enum.map_reduce(bound, fn {arg, field}, bound -> pattern(arg, bound, ctx, field) end)

      {{:union, tag(term, ctx.types), patterns}, bound}
    end
  end

  defp pattern(%IR.Cons{head: head, tail: tail} = cell, bound, ctx, type) do
    if whole?(cell, bound) do
      {{:value, expr(cell, ctx, type)}, bound}
    else
      {head, bound} = pattern(head, bound, ctx, element(type, ctx.types))
      {tail, bound} = pattern(tail, bound, ctx, type)
      {{:cons, head, tail}, bound}
    end
  end

  defp pattern(value, bound, ctx, type), do: {{:value, expr(value, ctx, type)}, bound}

  # A term every part of which has a value is a value to compare with.
  defp whole?(term, bound), do: bound?(term, bound) and not wild?(term)

  defp wild?(%IR.Wildcard{}), do: true
  defp wild?(value), do: value |> IR.parts() |> Enum.any?(&wild?/1)

  # ---------------------------------------------------------------------------
  # Expressions
  # ---------------------------------------------------------------------------

  defp expr(%IR.Var{name: name}, _ctx, _type), do: {:var, name}
  defp expr(%IR.Int{value: value}, _ctx, _type), do: {:const, value}
  defp expr(%IR.Str{value: value}, _ctx, _type), do: {:const, value}
  defp expr(%IR.Bool{value: value}, _ctx, _type), do: {:const, value}

  defp expr(%IR.Float{text: text}, _ctx, type), do: {:const, float!(text, type)}

  defp expr(%IR.BinOp{op: op, left: left, right: right} = binop, ctx, type) do
    type = arithmetic(type_of(binop, ctx.types) || type, binop)

    if Value.float_type?(type) and op not in [:add, :sub, :mul, :div, :mod, :pow] do
      # Floats have no bits to shift or mask, which the checker says (`H0408`).
      raise Error, kind: :unsupported, message: "the reference has no `#{op}` of floats"
    end

    {:arith, op, type, expr(left, ctx, type), expr(right, ctx, type)}
  end

  # The functions that read their argument by its type.
  defp expr(%IR.Call{name: name, args: [arg]}, ctx, _type)
       when name in ["to_string", "to_float", "trunc"] do
    from = type_of(arg, ctx.types) || literal_type(arg)
    {:convert, name, from, expr(arg, ctx, from)}
  end

  # A conversion to an integer type reads an integer of any, computed
  # at its own type.
  defp expr(%IR.Call{name: name, args: [arg]}, ctx, _type)
       when is_map_key(@integer_conversions, name) do
    from = integer(type_of(arg, ctx.types))
    {:to_integer, Map.fetch!(@integer_conversions, name), expr(arg, ctx, from)}
  end

  defp expr(%IR.Call{name: name, args: [_, _ | _] = args} = call, ctx, type)
       when name in ["min", "max"] do
    type = arithmetic(type_of(call, ctx.types) || type, call)
    {:extremum, String.to_atom(name), Enum.map(args, &expr(&1, ctx, type))}
  end

  defp expr(%IR.Call{name: name, args: args}, ctx, _type)
       when name in ["cat", "strlen", "to_number", "substr"] do
    types =
      case name do
        "substr" -> [:symbol, :int32, :int32]
        _strings -> Enum.map(args, fn _ -> :symbol end)
      end

    if name != "cat" and length(args) != length(types) do
      raise Error, kind: :unsupported, message: "`#{name}` is given #{length(args)} arguments"
    end

    {:call, name, args |> Enum.zip(types) |> Enum.map(fn {arg, type} -> expr(arg, ctx, type) end)}
  end

  defp expr(%IR.Call{name: "hash", args: [_ | _] = args}, ctx, _type),
    do: {:call, "hash", Enum.map(args, &expr(&1, ctx, type_of(&1, ctx.types)))}

  # An id among the values is hashed as an id, which its number does not
  # say: each value is kept with whether it is one.
  defp expr(%IR.Call{name: "hash128", args: [_ | _] = args}, ctx, _type) do
    {:hash128,
     for arg <- args do
       type = type_of(arg, ctx.types)
       {type == :id128, expr(arg, ctx, type)}
     end}
  end

  defp expr(%IR.Call{name: "id_with", args: [id, width, low]}, ctx, _type) do
    integer = &expr(&1, ctx, integer(type_of(&1, ctx.types)))
    {:call, "id_with", [expr(id, ctx, :id128), integer.(width), integer.(low)]}
  end

  defp expr(%IR.Call{name: "id_low", args: [id]}, ctx, _type),
    do: {:call, "id_low", [expr(id, ctx, :id128)]}

  defp expr(%IR.Call{name: name}, _ctx, _type),
    do: raise(Error, kind: :unsupported, message: "the reference has no function `#{name}`")

  defp expr(%IR.Construct{constructor: constructor, args: args} = term, ctx, _type) do
    fields =
      case fields(term, ctx.types) do
        fields when is_list(fields) and length(fields) == length(args) ->
          fields

        _unknown ->
          raise Error,
            kind: :unresolved,
            message: "`:#{constructor}` is no constructor of #{length(args)} fields"
      end

    {:construct, tag(term, ctx.types),
     args |> Enum.zip(fields) |> Enum.map(fn {arg, field} -> expr(arg, ctx, field) end)}
  end

  defp expr(%IR.Cons{head: head, tail: tail}, ctx, type),
    do: {:cons, expr(head, ctx, element(type, ctx.types)), expr(tail, ctx, type)}

  defp expr(%IR.Nil{}, _ctx, _type), do: {:const, []}

  defp expr(%IR.Tuple{elements: elements}, ctx, type) do
    fields =
      case type do
        {:tuple, fields} when length(fields) == length(elements) -> fields
        _unknown -> Enum.map(elements, fn _ -> nil end)
      end

    {:tuple,
     elements
     |> Enum.zip(fields)
     |> Enum.map(fn {element, field} -> expr(element, ctx, field) end)}
  end

  # A cast is read by a type checker; a solve computes at the type it names.
  defp expr(%IR.Cast{expr: inner, type: type}, ctx, _type),
    do: expr(inner, ctx, named(type, ctx.declared))

  defp expr(other, _ctx, _type),
    do:
      raise(Error, kind: :unsupported, message: "the reference cannot evaluate #{inspect(other)}")

  # The type arithmetic is computed at: the one its operands or its place
  # give it, and the constants' own where it holds nothing else.
  defp arithmetic(type, expr) do
    if Value.integer_type?(type) or Value.float_type?(type), do: type, else: literal_type(expr)
  end

  # The type of a number that nothing else types: an `f32` where a float
  # constant stands anywhere in its arithmetic, and an `int32` otherwise.
  defp literal_type(%IR.Float{}), do: :f32

  defp literal_type(%IR.BinOp{left: left, right: right}),
    do: if(:f32 in [literal_type(left), literal_type(right)], do: :f32, else: :int32)

  defp literal_type(%IR.Call{name: name, args: args}) when name in ["min", "max"],
    do: if(Enum.any?(args, &(literal_type(&1) == :f32)), do: :f32, else: :int32)

  defp literal_type(_other), do: :int32

  # ---------------------------------------------------------------------------
  # Indexes
  # ---------------------------------------------------------------------------

  # Every set of columns some step finds a relation's rows by. A step
  # that finds them by no column reads the relation's rows themselves, so
  # no index is kept for it: one would hold every row under one key, and
  # make each replaced lattice row a walk of them all.
  defp indexes(strata) do
    for(stratum <- strata, rule <- stratum.rules, steps <- [rule.full | rule.deltas], do: steps)
    |> Enum.flat_map(&lookups/1)
    |> Enum.reject(fn {_relation, positions} -> positions == [] end)
    |> Enum.uniq()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp lookups(steps) do
    Enum.flat_map(steps, fn
      {:scan, relation, :full, _columns, positions} -> [{relation, positions}]
      {:absent, relation, _columns, positions} -> [{relation, positions}]
      {:aggregate, _var, _op, _target, inner, _locals, _type} -> lookups(inner)
      _other -> []
    end)
  end
end
