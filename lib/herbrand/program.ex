defmodule Herbrand.Program.Error do
  @moduledoc """
  A program whose names do not resolve: what kind of fault, the name at
  fault as the program spells it, and a message that says both.
  """

  defexception [:kind, :name, :message]

  @type kind ::
          :unknown_component
          | :circular_inheritance
          | :circular_instantiation
          | :duplicate_relation
          | :duplicate_directive
          | :undeclared_relation
          | :unresolved_instance
          | :unknown_type
          | :recursive_type

  @type t :: %__MODULE__{kind: kind(), name: String.t(), message: String.t()}
end

defmodule Herbrand.Program.Manifest do
  @moduledoc """
  What a solve of a program reads, writes and keeps, as FlowLog resolves
  it.

    * `inputs` — the `.input` relations some output depends on, each with
      the file it is read from and its columns' types. An input nothing
      reaches is not here: FlowLog prunes it before planning.
    * `outputs` — the `.output` relations, each with the file it is
      written to and its columns' types.
    * `limits` — the relations held to a number of rows (`.limitsize`).
    * `relations` — every relation the solve keeps, component instances'
      included (`instance.relation`), with its columns' names and types.

  Each list is in FlowLog's order: top-level declarations as written, then
  each instance's relations, instances in the order they are made.

  An input's or output's column type is named as argus's engine host
  names it (`"symbol"`, `"number"`, `"int64"`); a relation's as FlowLog
  prints it (`"string"`, `"int32"`, `"(string, int32)"` for a tuple).
  """

  @enforce_keys [:inputs, :outputs, :limits, :relations]
  defstruct [:inputs, :outputs, :limits, :relations]

  @type io :: %{name: String.t(), file: String.t(), columns: [String.t()]}

  @type t :: %__MODULE__{
          inputs: [io()],
          outputs: [io()],
          limits: [{String.t(), non_neg_integer()}],
          relations: [%{name: String.t(), columns: [%{name: String.t(), type: String.t()}]}]
        }
end

defmodule Herbrand.Program do
  @moduledoc """
  A program resolved as a whole: components instantiated, every relation
  reference bound to a declaration, and from that, the program's manifest.

  Resolution follows FlowLog's, so that the manifest computed here is the
  one the engine works to:

    * names are matched without regard to case;
    * an instance's relations are named `instance.relation`, nested
      instances `outer.inner.relation`;
    * inside a component a bare name is the component's own relation if it
      declares one (shadowing a global of that name), else a relation of an
      enclosing instance, else a global; a dotted name starts at an
      instance made in the component, else at an enclosing or top-level
      instance;
    * a child component's statements follow its parent's;
    * a relation is kept when an output depends on it, through any atom of
      a rule's body, negated and aggregated ones included.

  One thing FlowLog does that this does not: it evaluates comparisons of
  constants, and a rule with one that is false derives nothing and demands
  nothing. Such a rule counts here as any other, so an input reached only
  through it is listed where FlowLog would prune it.
  """

  alias Herbrand.IR
  alias Herbrand.Program.Error
  alias Herbrand.Program.Manifest

  @typedoc """
  What a relation reference resolves to: the fields of the one declaration
  it names, `:undeclared` when it names none, or `:ambiguous` when a
  component's statement names declarations of different fields in
  different instances.
  """
  @type declaration :: {:ok, [IR.Field.t()]} | :undeclared | :ambiguous

  @doc """
  The declaration behind every relation reference: by the id of the
  statement that holds it (a rule, a fact, a directive, at the top level
  or in a component), then by the reference as spelled.

  A component's statement is resolved in every instance made of the
  component and of those that inherit it. A component nothing
  instantiates is resolved as though instantiated once at the top level,
  so that a unit of components alone can still be read.

  Raises `Herbrand.Program.Error` when the program's components or
  declarations do not hold together (an unknown or circular component, a
  relation declared twice, an instance path that leads nowhere).
  """
  @spec declarations(IR.Program.t()) :: %{IR.id() => %{String.t() => declaration()}}
  def declarations(%IR.Program{statements: statements}) do
    state = flatten(statements)

    instantiated =
      for {[index | _], _spelled, _resolved} <- state.refs, into: %{}, do: {index, true}

    # What no instance reached: each such component, as its own instance
    # under a name no program can spell.
    state =
      statements
      |> Enum.with_index()
      |> Enum.reduce(state, fn
        {%IR.Component{name: name}, index}, state when not is_map_key(instantiated, index) ->
          init = %IR.Init{name: "?" <> name, component: name}
          instantiate(state, "", top_instances(statements), %{}, init, [])

        _other, state ->
          state
      end)

    declared = declared(Enum.reverse(state.top) ++ Enum.reverse(state.instantiated))

    Enum.reduce(state.refs, %{}, fn {id, spelled, resolved}, acc ->
      found =
        case declared do
          %{^resolved => %{fields: fields}} -> {:ok, fields}
          _ -> :undeclared
        end

      Map.update(acc, id, %{spelled => found}, fn names ->
        Map.update(names, spelled, found, &if(&1 == found, do: found, else: :ambiguous))
      end)
    end)
  end

  @doc "The program's manifest, or why its names do not resolve."
  @spec manifest(IR.Program.t()) :: {:ok, Manifest.t()} | {:error, Error.t()}
  def manifest(%IR.Program{} = program) do
    {:ok, manifest!(program)}
  rescue
    error in Error -> {:error, error}
  end

  @doc "The program's manifest (`manifest/1`), raising `Herbrand.Program.Error`."
  @spec manifest!(IR.Program.t()) :: Manifest.t()
  def manifest!(%IR.Program{} = program) do
    linked = link(program)
    needed = needed(linked)
    kept = Enum.filter(linked.relations, &MapSet.member?(needed, &1.key))

    %Manifest{
      inputs:
        for relation <- kept, params = linked.inputs[relation.key] do
          io(relation, params, ".facts", linked.types)
        end,
      outputs:
        for relation <- kept, params = linked.outputs[relation.key] do
          io(relation, params, ".csv", linked.types)
        end,
      limits:
        for(relation <- kept, rows = linked.limits[relation.key], do: {relation.name, rows}),
      relations:
        for relation <- kept do
          columns =
            for field <- relation.fields do
              %{name: field.name, type: field.type |> data_type(linked.types) |> printed()}
            end

          %{name: relation.name, columns: columns}
        end
    }
  end

  defp io(relation, params, extension, types) do
    file =
      case List.keyfind(params, "filename", 0) do
        {"filename", file} -> file
        nil -> relation.name <> extension
      end

    columns = Enum.map(relation.fields, &(&1.type |> data_type(types) |> hosted()))
    %{name: relation.name, file: file, columns: columns}
  end

  # ---------------------------------------------------------------------------
  # Linking: one flat program, as FlowLog's assembler builds it
  # ---------------------------------------------------------------------------

  # A relation here is `%{key, name, fields}`: its name as written, and the
  # same in lower case, which is what references are matched on.
  defp link(%IR.Program{statements: statements}) do
    state = flatten(statements)
    relations = Enum.reverse(state.top) ++ Enum.reverse(state.instantiated)
    declared = declared(relations)

    linked = %{
      relations: relations,
      rules: Enum.map(state.rules, &bound_rule(&1, declared)),
      facts: MapSet.new(state.facts, &bound(&1, declared)),
      inputs: directives(state.inputs, declared, ".input"),
      outputs: directives(state.outputs, declared, ".output"),
      limits: directives(state.limits, declared, ".limitsize"),
      types: state.types
    }

    # Every column's type must resolve, kept or not.
    for relation <- relations, field <- relation.fields, do: data_type(field.type, linked.types)
    linked
  end

  # The program's statements gathered as FlowLog's assembler gathers them:
  # top-level relations, each instance's, and every rule, fact and
  # directive with its references renamed to the flat program's names.
  defp flatten(statements) do
    indexed = Enum.with_index(statements)

    state = %{
      components:
        for({%IR.Component{} = component, index} <- indexed, into: %{}) do
          {component.name, {component, index}}
        end,
      top: [],
      instantiated: [],
      rules: [],
      facts: [],
      inputs: [],
      outputs: [],
      limits: [],
      refs: [],
      types: for(%IR.TypeDecl{name: name, type: type} <- statements, into: %{}, do: {name, type})
    }

    instances = top_instances(statements)

    Enum.reduce(indexed, state, fn
      {%IR.Relation{name: name, fields: fields}, _index}, state ->
        %{state | top: [%{key: key(name), name: name, fields: fields} | state.top]}

      {%IR.Init{} = init, _index}, state ->
        instantiate(state, "", instances, %{}, init, [])

      {%IR.Component{}, _index}, state ->
        state

      {%IR.TypeDecl{}, _index}, state ->
        state

      {%IR.Include{unit: unit}, _index}, _state ->
        raise ArgumentError,
              "the program still includes #{inspect(unit)}; names resolve over a whole program"

      {statement, index}, state ->
        reference(state, statement, [index], & &1)
    end)
  end

  defp top_instances(statements),
    do: for(%IR.Init{name: name} <- statements, into: %{}, do: {key(name), name})

  # A rule, fact or directive, its relation references rewritten by
  # `resolve` to the names they have in the flat program. Each reference
  # is also kept under the statement's id, as spelled and as resolved.
  defp reference(state, %IR.Rule{heads: heads, body: body}, id, resolve) do
    heads = Enum.map(heads, &{&1.relation, resolve.(&1.relation)})
    body = for {_how, relation} <- IR.body_references(body), do: {relation, resolve.(relation)}
    rule = %{heads: Enum.map(heads, &elem(&1, 1)), body: Enum.map(body, &elem(&1, 1))}
    refer(%{state | rules: [rule | state.rules]}, id, heads ++ body)
  end

  defp reference(state, %IR.Fact{relation: relation}, id, resolve) do
    resolved = resolve.(relation)
    refer(%{state | facts: [resolved | state.facts]}, id, [{relation, resolved}])
  end

  defp reference(state, %IR.Input{relation: relation, params: params}, id, resolve) do
    resolved = resolve.(relation)
    refer(%{state | inputs: [{resolved, params} | state.inputs]}, id, [{relation, resolved}])
  end

  defp reference(state, %IR.Output{relation: relation, params: params}, id, resolve) do
    resolved = resolve.(relation)
    refer(%{state | outputs: [{resolved, params} | state.outputs]}, id, [{relation, resolved}])
  end

  defp reference(state, %IR.Limit{relation: relation, rows: rows}, id, resolve) do
    resolved = resolve.(relation)
    refer(%{state | limits: [{resolved, rows} | state.limits]}, id, [{relation, resolved}])
  end

  defp refer(state, id, references) do
    refs =
      Enum.reduce(references, state.refs, fn {spelled, resolved}, refs ->
        [{id, spelled, key(resolved)} | refs]
      end)

    %{state | refs: refs}
  end

  # One instance: the instances its component makes first, then its own
  # relations, then its rules, facts and directives.
  defp instantiate(state, parent_prefix, enclosing_instances, enclosing_relations, init, making) do
    prefix = qualify(parent_prefix, init.name)
    members = body(state.components, init.component, [])
    body = Enum.map(members, &elem(&1, 0))

    if init.component in making do
      raise Error,
        kind: :circular_instantiation,
        name: init.component,
        message: "component `#{init.component}` instantiates itself (as `#{prefix}`)"
    end

    scope = %{
      prefix: prefix,
      instance: init.name,
      relations: for(%IR.Relation{name: name} <- body, into: MapSet.new(), do: key(name)),
      types: for(%IR.TypeDecl{name: name} <- body, into: MapSet.new(), do: name),
      instances: for(%IR.Init{name: name} <- body, into: %{}, do: {key(name), name}),
      enclosing_instances: enclosing_instances,
      enclosing_relations: enclosing_relations
    }

    inner_instances =
      Enum.reduce(scope.instances, enclosing_instances, fn {key, name}, acc ->
        Map.put(acc, key, qualify(prefix, name))
      end)

    inner_relations =
      for %IR.Relation{name: name} <- body, reduce: enclosing_relations do
        acc -> Map.put(acc, key(name), qualify(prefix, name))
      end

    state =
      for %IR.Init{} = nested <- body, reduce: state do
        state ->
          making = [init.component | making]
          instantiate(state, prefix, inner_instances, inner_relations, nested, making)
      end

    state =
      for %IR.TypeDecl{name: name, type: type} <- body, reduce: state do
        state -> put_in(state.types[qualify(prefix, name)], scoped_type(type, scope))
      end

    state =
      for %IR.Relation{name: name, fields: fields} <- body, reduce: state do
        state ->
          name = qualify(prefix, name)
          fields = Enum.map(fields, &%{&1 | type: scoped_column(&1.type, scope)})

          %{
            state
            | instantiated: [%{key: key(name), name: name, fields: fields} | state.instantiated]
          }
      end

    Enum.reduce(members, state, fn
      {%IR.Relation{}, _id}, state -> state
      {%IR.TypeDecl{}, _id}, state -> state
      {%IR.Init{}, _id}, state -> state
      {%IR.Component{}, _id}, state -> state
      {statement, id}, state -> reference(state, statement, id, &scoped_relation(&1, scope))
    end)
  end

  # A component's statements, each with its id: its parent's, then its own.
  defp body(components, name, chain) do
    if name in chain do
      raise Error,
        kind: :circular_inheritance,
        name: name,
        message:
          "component `#{name}` inherits itself: #{Enum.join(Enum.reverse([name | chain]), " : ")}"
    end

    case components do
      %{^name => {%IR.Component{parent: nil, body: body}, index}} ->
        members(body, index)

      %{^name => {%IR.Component{parent: parent, body: body}, index}} ->
        body(components, parent, [name | chain]) ++ members(body, index)

      _ ->
        raise Error,
          kind: :unknown_component,
          name: name,
          message: "no component is named `#{name}`"
    end
  end

  defp members(body, index) do
    for {statement, member} <- Enum.with_index(body), do: {statement, [index, member]}
  end

  defp scoped_relation(name, scope) do
    case String.split(name, ".", parts: 2) do
      [head, rest] ->
        cond do
          spelled = scope.instances[key(head)] ->
            "#{scope.prefix}.#{spelled}.#{rest}"

          prefix = scope.enclosing_instances[key(head)] ->
            "#{prefix}.#{rest}"

          true ->
            raise Error,
              kind: :unresolved_instance,
              name: name,
              message:
                "`#{name}` is read inside `#{scope.prefix}`, where no instance is named `#{head}`"
        end

      [bare] ->
        cond do
          MapSet.member?(scope.relations, key(bare)) -> qualify(scope.prefix, bare)
          qualified = scope.enclosing_relations[key(bare)] -> qualified
          true -> bare
        end
    end
  end

  defp scoped_column({lattice, type}, scope) when lattice in [:min, :max],
    do: {lattice, scoped_type(type, scope)}

  defp scoped_column(type, scope), do: scoped_type(type, scope)

  defp scoped_type({:tuple, fields}, scope),
    do: {:tuple, for({name, type} <- fields, do: {name, scoped_type(type, scope)})}

  defp scoped_type({:named, name}, scope) do
    case String.split(name, ".", parts: 2) do
      [head, rest] ->
        cond do
          spelled = scope.instances[key(head)] -> {:named, "#{scope.prefix}.#{spelled}.#{rest}"}
          prefix = scope.enclosing_instances[key(head)] -> {:named, "#{prefix}.#{rest}"}
          key(head) == key(scope.instance) -> {:named, "#{scope.prefix}.#{rest}"}
          true -> {:named, name}
        end

      [bare] ->
        if MapSet.member?(scope.types, bare),
          do: {:named, qualify(scope.prefix, bare)},
          else: {:named, bare}
    end
  end

  defp scoped_type(primitive, _scope) when is_atom(primitive), do: primitive

  defp qualify("", name), do: name
  defp qualify(prefix, name), do: prefix <> "." <> name

  defp key(name), do: String.downcase(name)

  defp declared(relations) do
    Enum.reduce(relations, %{}, fn relation, declared ->
      if Map.has_key?(declared, relation.key) do
        raise Error,
          kind: :duplicate_relation,
          name: relation.name,
          message: "relation `#{relation.name}` is declared twice"
      end

      Map.put(declared, relation.key, relation)
    end)
  end

  defp bound_rule(%{heads: heads, body: body}, declared),
    do: %{
      heads: Enum.map(heads, &bound(&1, declared)),
      body: Enum.map(body, &bound(&1, declared))
    }

  defp bound(name, declared) do
    key = key(name)

    if not Map.has_key?(declared, key) do
      raise Error,
        kind: :undeclared_relation,
        name: name,
        message: "relation `#{name}` is used and never declared"
    end

    key
  end

  defp directives(entries, declared, directive) do
    Enum.reduce(entries, %{}, fn {name, value}, acc ->
      key = bound(name, declared)

      if Map.has_key?(acc, key) do
        raise Error,
          kind: :duplicate_directive,
          name: name,
          message: "relation `#{name}` has two `#{directive}` directives"
      end

      Map.put(acc, key, value)
    end)
  end

  # ---------------------------------------------------------------------------
  # Types
  # ---------------------------------------------------------------------------

  # A column's type with every name resolved: a primitive or a tuple of
  # them. A lattice column holds values of the type it merges.
  defp data_type({lattice, type}, types) when lattice in [:min, :max], do: data_type(type, types)
  defp data_type(type, types), do: data_type(type, types, [])

  defp data_type({:tuple, fields}, types, seen),
    do: {:tuple, for({_name, type} <- fields, do: data_type(type, types, seen))}

  defp data_type({:named, name}, types, seen) do
    cond do
      name in seen ->
        raise Error,
          kind: :recursive_type,
          name: name,
          message: "type `#{name}` is defined by itself"

      type = types[name] ->
        data_type(type, types, [name | seen])

      true ->
        raise Error, kind: :unknown_type, name: name, message: "no type is named `#{name}`"
    end
  end

  defp data_type(primitive, _types, _seen) when is_atom(primitive), do: primitive

  # A type as FlowLog prints it.
  defp printed({:tuple, types}), do: "(" <> Enum.map_join(types, ", ", &printed/1) <> ")"
  defp printed(:symbol), do: "string"
  defp printed(primitive), do: Atom.to_string(primitive)

  # A type as argus's engine host names it in a manifest.
  defp hosted(:int32), do: "number"
  defp hosted(:symbol), do: "symbol"
  defp hosted({:tuple, _} = tuple), do: printed(tuple)
  defp hosted(primitive), do: Atom.to_string(primitive)

  # ---------------------------------------------------------------------------
  # Pruning: what an output depends on
  # ---------------------------------------------------------------------------

  # The relations FlowLog keeps. An output with no rule, fact or input
  # behind it is empty and dropped, unless a kept rule reads it.
  defp needed(linked) do
    deriving =
      linked.rules
      |> Enum.with_index()
      |> Enum.reduce(%{}, fn {rule, index}, acc ->
        Enum.reduce(rule.heads, acc, fn head, acc ->
          Map.update(acc, head, [index], &[index | &1])
        end)
      end)

    rules = List.to_tuple(linked.rules)

    seeds =
      for {output, _params} <- linked.outputs,
          Map.has_key?(deriving, output) or MapSet.member?(linked.facts, output) or
            Map.has_key?(linked.inputs, output),
          do: output

    # Plain maps as sets: dialyzer reads a `MapSet` threaded through this
    # recursion as a broken opaque term.
    seeds
    |> Enum.flat_map(&Map.get(deriving, &1, []))
    |> reach(rules, deriving, %{}, Map.from_keys(seeds, true))
    |> Map.keys()
    |> MapSet.new()
  end

  @spec reach([non_neg_integer()], tuple(), map(), map(), map()) :: map()
  defp reach([], _rules, _deriving, _done, needed), do: needed

  defp reach([index | rest], rules, deriving, done, needed) do
    if is_map_key(done, index) do
      reach(rest, rules, deriving, done, needed)
    else
      body = elem(rules, index).body
      needed = Enum.reduce(body, needed, &Map.put(&2, &1, true))
      next = Enum.flat_map(body, &Map.get(deriving, &1, []))
      reach(next ++ rest, rules, deriving, Map.put(done, index, true), needed)
    end
  end
end
