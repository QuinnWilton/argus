defmodule Herbrand.Check.Interface do
  @moduledoc false

  # What a program must be for an engine to host it: its inputs and
  # outputs (some of each, an input `mutable`, columns an engine reads
  # and writes, one file an output), a relation read and never derived or
  # given, and the names the engine cannot take
  # (`Herbrand.FlowLog.Names`).

  import Herbrand.Check.Report, only: [diagnostic: 4]
  import Herbrand.Check.Warnings, only: [occurrence: 3]

  alias Herbrand.Check.Types
  alias Herbrand.Diagnostic
  alias Herbrand.Diagnostic.Codes
  alias Herbrand.FlowLog.Names
  alias Herbrand.IR

  # ---------------------------------------------------------------------------
  # Inputs and outputs
  # ---------------------------------------------------------------------------

  # A relation's `mode` says how an input changes. FlowLog refuses one on
  # a relation that only rules derive.
  @doc false
  @spec inputs(map(), Herbrand.Check.Report.ctx()) :: [Diagnostic.t()]
  def inputs(state, ctx) do
    for {key, %{mode: mode} = relation} <- state.relations,
        mode != nil,
        is_map_key(state.live.relations, key),
        not is_map_key(state.io.inputs, key),
        not is_map_key(state.facts, key),
        Enum.any?(Map.get(state.live.deriving, key, []), &is_map_key(state.live.rules, &1)) do
      fault = %{
        code: :mode_on_derived,
        message: "relation `#{relation.name}` is declared `#{mode}` and is derived by rules",
        at: {[], relation.name},
        notes: [
          "a mode says how an input changes between solves; an engine works out a derived relation's"
        ],
        help:
          "declare it `relation #{relation.name}(...)`, or `input #{relation.name}(...)` if it is read from outside"
      }

      diagnostic(:error, fault, relation.origin, ctx)
    end
  end

  # A relation some rule an output depends on reads, that no rule or
  # fact derives and that is no input: it holds no row in any solve.
  # FlowLog accepts it. It is what a relation looks like when the program
  # that derives it is another one, and its declaration here does not
  # say so (`shared: true`), or when the rules that derive it were left
  # out of the program.
  @doc false
  @spec underived(map(), Herbrand.Check.Report.ctx()) :: [Diagnostic.t()]
  def underived(_state, %{complete?: false}), do: []

  def underived(state, ctx) do
    derived =
      for {_index, %{rule: rule}} <- state.entries, into: %{}, do: {rule.relation, true}

    for {key, relation} <- state.relations,
        is_map_key(state.live.relations, key),
        not is_map_key(derived, key),
        not is_map_key(state.facts, key),
        not is_map_key(state.io.inputs, key) do
      fault = %{
        code: :underived,
        message: "relation `#{relation.name}` is read, and nothing derives it or gives it",
        at: {[], relation.name},
        notes: [
          "no rule and no fact of this program has it for a head, and it is not an input: " <>
            "it is empty in every solve"
        ],
        help:
          "if another program derives it, declare it `shared: true` in a module both " <>
            "include; if it is given from outside, declare it `input #{relation.name}(...)`"
      }

      diagnostic(:error, fault, relation.origin, ctx)
    end
  end

  @doc false
  @spec interface(map(), map(), [map()], Herbrand.Check.Report.ctx()) :: [Diagnostic.t()]
  def interface(%{} = _state, _flat, _variables, %{interface?: false}), do: []

  def interface(state, flat, variables, ctx) do
    # In the order the directives are written: of two relations at fault
    # together the later is where the fault is reported, and a map's
    # order is its keys' hashes once it is large.
    kept = fn io ->
      for({key, {statement, origin}} <- io, is_map_key(state.live.relations, key)) do
        {Map.fetch!(state.relations, key), statement, origin}
      end
      |> Enum.sort_by(fn {relation, _statement, origin} ->
        {origin.via, origin.id, relation.name}
      end)
    end

    inputs = kept.(state.io.inputs)
    outputs = kept.(state.io.outputs)

    modes =
      for {%{name: name, mode: mode} = relation, _input, _origin} <- inputs, mode != :mutable do
        fault = %{
          code: :input_not_mutable,
          message: "input relation `#{name}` is not declared `mutable`",
          at: {[], name},
          notes: [
            "an engine keeps its dataflow between solves, and deletes the rows an input loses"
          ],
          help: "declare it `input #{name}(...)`, which declares an input `mutable`"
        }

        diagnostic(:error, fault, relation.origin, ctx)
      end

    # An input's values are given as their constructors' rows, which an
    # engine reads as it reads any: strings and numbers.
    valued =
      for {%{name: name, columns: columns}, _input, origin} <- inputs,
          column <- columns,
          {constructor, field} <- [boolean_field(column.data, state.values, %{})] do
        fault = %{
          code: :io_boolean_field,
          message:
            "input relation `#{name}` holds values of `#{Types.name(column.data)}`, and the " <>
              "constructor `#{constructor}` they reach has a boolean field, `#{field}`",
          at: {[], name},
          notes: [
            "an engine that holds a value as an id is given an input's values as their " <>
              "constructors' rows, and exchanges rows of strings and numbers"
          ]
        }

        diagnostic(:error, fault, origin, ctx)
      end

    exchanged =
      for {role, entries} <- [{"input", inputs}, {"output", outputs}],
          {relation, _statement, origin} <- entries,
          fault = exchange(role, relation),
          do: diagnostic(:error, fault, origin, ctx)

    # An output's values are read back from their constructors' rows,
    # which an engine writes as it writes any: strings and numbers.
    unwritten =
      for {%{name: name, columns: columns}, _statement, origin} <- outputs,
          column <- columns,
          {constructor, field} <- [boolean_field(column.data, state.values, %{})] do
        fault = %{
          code: :io_boolean_field,
          message:
            "output relation `#{name}` holds values of `#{Types.name(column.data)}`, and the " <>
              "constructor `#{constructor}` they reach has a boolean field, `#{field}`",
          at: {[], name},
          notes: [
            "an engine that holds a value as an id writes an output's values as their " <>
              "constructors' rows, and exchanges rows of strings and numbers"
          ]
        }

        diagnostic(:error, fault, origin, ctx)
      end

    files =
      outputs
      |> Enum.group_by(fn {relation, output, _origin} -> output_file(relation, output) end)
      |> Enum.filter(fn {_file, writers} -> length(writers) > 1 end)
      |> Enum.map(fn {file, [{first, _, first_origin}, {second, _, origin} | _]} ->
        fault = %{
          code: :output_file_twice,
          message: "two output relations are written to `#{file}`",
          at: {[], second.name},
          labels: [{{first_origin, [], first.name}, "`#{first.name}` is written there too"}]
        }

        diagnostic(:error, fault, origin, ctx)
      end)

    modes ++
      valued ++
      exchanged ++
      unwritten ++
      files ++
      none(inputs, :no_live_input, "input", "reads no input relation") ++
      none(outputs, :no_live_output, "output", "derives no output relation") ++
      unspellable(flat, variables, ctx) ++
      unnameable(state, inputs, outputs, ctx)
  end

  # ---------------------------------------------------------------------------
  # Names the engine cannot take (`Herbrand.FlowLog.Names`)
  # ---------------------------------------------------------------------------

  # A name FlowLog's program text cannot hold, wherever it stands.
  defp unspellable(flat, variables, ctx) do
    relations =
      for relation <- flat.relations,
          not Names.spellable?(relation.name) or
            Enum.any?(relation.fields, &(not Names.variable?(&1.name))),
          origin = %{id: relation.id, via: relation.via},
          local = relation.name |> String.split(".") |> List.last(),
          {what, name, spelled?} <-
            [{"relation", local, Names.spellable?(local)}] ++
              for(
                %IR.Field{name: field} <- relation.fields,
                do: {"column", field, Names.variable?(field)}
              ),
          not spelled?,
          do: diagnostic(:error, unspelled(what, name, []), origin, ctx)

    types =
      for {%IR.TypeDecl{name: name}, origin} <- flat.types,
          not Names.spellable?(name),
          do: diagnostic(:error, unspelled("type", name, []), origin, ctx)

    tests =
      for relation <- flat.relations,
          test = Names.string_test(relation.name, length(relation.fields)) do
        local = relation.name |> String.split(".") |> List.last()

        fault = %{
          code: :engine_string_test,
          message: "FlowLog's program text reads an atom of `#{local}` as its string test",
          at: {[], local},
          notes: [
            "`#{test}(a, b)` in a rule's body is FlowLog's test of two strings, whatever " <>
              "relation of two columns is declared under the name: FlowLog would solve " <>
              "another program than this one, or refuse it for what that one lacks",
            "the language reserves no name: this is the engine's limit"
          ],
          help: "name it otherwise: `#{local}_`, say"
        }

        diagnostic(:error, fault, %{id: relation.id, via: relation.via}, ctx)
      end

    relations ++ types ++ tests ++ unspellable_variables(variables, ctx)
  end

  defp unspellable_variables(rules, ctx) do
    for %{heads: heads, body: body, origin: origin} = rule <- rules,
        unspelled?(rule.head) or unspelled?(rule.outer) or unspelled?(rule.counted),
        name <- Enum.uniq(rule.head ++ rule.outer ++ rule.counted),
        not Names.variable?(name) do
      fault = unspelled("variable", name, occurrence(name, heads, body))
      diagnostic(:error, fault, %{origin | via: []}, ctx)
    end
  end

  # Asked of every variable of every rule on every compile: a plain loop.
  defp unspelled?([name | rest]), do: not Names.variable?(name) or unspelled?(rest)
  defp unspelled?([]), do: false

  defp unspelled(what, name, path) do
    {why, help} =
      if Names.keyword?(name) do
        {"`#{name}` is a word of FlowLog's own", "name it otherwise: `#{name}_`, say"}
      else
        {"a name there is letters, digits and `_`, and starts with a letter",
         "name it with those alone"}
      end

    %{
      code: :engine_name,
      message: "FlowLog's program text cannot name a #{what} `#{name}`",
      at: {path, name},
      notes: [why, "the language reserves no name: this is the engine's limit"],
      help: help
    }
  end

  # A relation FlowLog's generated engine cannot name: FlowLog names a
  # Rust field for each output it keeps, and a Rust type for each input,
  # each relation with facts and each output that has a column.
  defp unnameable(state, inputs, outputs, ctx) do
    keywords =
      for {%{name: name}, _output, origin} <- outputs,
          keyword = Names.output_keyword(name) do
        fault = %{
          code: :engine_keyword,
          message: "FlowLog cannot host an output relation named `#{name}`",
          at: {[], name},
          notes: [
            "FlowLog makes each output a field of a Rust structure, and `#{keyword}` is a " <>
              "Rust keyword",
            "the language reserves no name: this is the engine's limit"
          ],
          help: "rename the relation; `output #{name}_, filename: ...` keeps its file's name"
        }

        diagnostic(:error, fault, origin, ctx)
      end

    with_facts =
      for(
        {key, true} <- state.facts,
        is_map_key(state.live.relations, key),
        not is_map_key(state.io.inputs, key),
        relation = Map.fetch!(state.relations, key),
        do: {relation, relation.origin}
      )
      |> Enum.sort_by(fn {relation, origin} -> {origin.via, origin.id, relation.name} end)

    typed =
      (for({relation, _input, _origin} <- inputs, do: {relation, relation.origin}) ++
         with_facts ++
         for({relation, _output, _origin} <- outputs, do: {relation, relation.origin}))
      |> Enum.uniq_by(fn {relation, _origin} -> relation.name end)
      |> Enum.reject(fn {relation, _origin} -> relation.columns == [] end)
      |> Enum.map(fn {relation, origin} ->
        {Names.type_alias(relation.name), relation, origin}
      end)

    selves =
      for {"Self", %{name: name}, origin} <- typed do
        fault = %{
          code: :engine_keyword,
          message: "FlowLog cannot host a relation named `#{name}` as an input or an output",
          at: {[], name},
          notes: [
            "FlowLog names a Rust type for each input, each relation with facts and each " <>
              "output: this one's is `Self`, a Rust keyword",
            "the language reserves no name: this is the engine's limit"
          ],
          help: "rename the relation"
        }

        diagnostic(:error, fault, origin, ctx)
      end

    shared =
      typed
      |> Enum.group_by(&elem(&1, 0))
      |> Enum.sort()
      |> Enum.flat_map(fn
        {type_alias, [{_alias, first, first_origin}, {_same, second, origin} | _]} ->
          fault = %{
            code: :engine_name_clash,
            message:
              "FlowLog cannot host both `#{first.name}` and `#{second.name}` as inputs or outputs",
            at: {[], second.name},
            labels: [{{first_origin, [], first.name}, "`#{first.name}` is declared here"}],
            notes: [
              "FlowLog names a Rust type for each input, each relation with facts and each " <>
                "output: both of these come to `#{type_alias}`",
              "the language reserves no name: this is the engine's limit"
            ],
            help: "rename one of them"
          }

          [diagnostic(:error, fault, origin, ctx)]

        {_alias, [_one]} ->
          []
      end)

    keywords ++ selves ++ shared
  end

  # The first boolean field among the constructors a type's values
  # reach, as `{constructor, field}`, or `nil`.
  defp boolean_field({:union, name} = type, values, seen) when not is_map_key(seen, type) do
    seen = Map.put(seen, type, true)

    values.constructors
    |> Enum.sort()
    |> Enum.flat_map(fn {key, declared} -> Enum.map(declared, &{key, &1}) end)
    |> Enum.find_value(fn
      {_key, %{type: {:union, ^name}, name: constructor, fields: fields}} ->
        Enum.find_value(fields, fn
          %{data: :bool, name: field} -> {constructor, field}
          %{data: data} -> boolean_field(data, values, seen)
        end)

      _other ->
        nil
    end)
  end

  defp boolean_field({:list, name} = type, values, seen) when not is_map_key(seen, type) do
    case values.lists do
      %{^type => %{data: :bool}} -> {name, "head"}
      %{^type => %{data: data}} -> boolean_field(data, values, Map.put(seen, type, true))
      _unknown -> nil
    end
  end

  defp boolean_field({:tuple, types}, values, seen),
    do: Enum.find_value(types, &boolean_field(&1, values, seen))

  defp boolean_field(_other, _values, _seen), do: nil

  defp output_file(relation, %IR.Output{params: params}) do
    case List.keyfind(params, "filename", 0) do
      {"filename", file} -> file
      nil -> relation.name <> ".csv"
    end
  end

  defp none([], name, kind, what) do
    [
      %Diagnostic{
        severity: :error,
        code: Codes.code(name),
        message: "the program #{what} that anything depends on",
        notes: [
          "an engine keeps a program's outputs up to date as its inputs change, " <>
            "so it needs at least one #{kind} that an output depends on"
        ],
        help: Codes.fix(name)
      }
    ]
  end

  defp none(_some, _name, _kind, _what), do: []

  defp exchange(role, %{name: name, columns: []}) do
    %{
      code: :io_without_columns,
      message: "#{role} relation `#{name}` has no columns",
      at: {[], name},
      notes: ["an engine exchanges rows of strings and numbers"]
    }
  end

  defp exchange(role, %{name: name, columns: columns}) do
    case Enum.find(columns, &(&1.data == :bool or match?({:tuple, _}, &1.data))) do
      nil ->
        nil

      column ->
        %{
          code: :io_column_type,
          message:
            "#{role} relation `#{name}` has a column of type `#{Types.name(column.data)}`, `#{column.name}`",
          at: {[], name},
          notes: ["an engine exchanges rows of strings and numbers"]
        }
    end
  end
end
