defmodule Argus.Values do
  @moduledoc """
  Union values in fact files: the types a fact relation's column may be
  declared with, and how a producer's value becomes the text an engine
  reads.

  A *value* is a tuple of its constructor's name, as an atom, and then
  its fields, each a string, an integer or a value: `{:at, "M:f/1#3"}`,
  `{:nowhere}`, `{:of_site, {:at, "M:f/1#3"}}`. That is how a rule
  spells one (`Herbrand.Rules`) and how a solve's answer holds one
  (`Argus.FlowLog.Values`).

  ## Types

  A type is declared as data (`t:type/0`): its name and its
  constructors, each with its fields in order. A field is a string or a
  number (the schema's kinds, `t:Argus.Schema.field_type/0`) or a value
  of a declared type. Lists and records are not declared here: no fact
  relation holds one.

  The types of argus's own fact relations are the schema's
  (`Argus.Schema.types/0`); an extractor of a caller's own declares its
  own with its relations (`c:Argus.Extractor.declarations/0`), and
  `declared/1` is the two together.

  ## A function

  One type is held another way outside the rules. A function is the
  value `mfa(mod, name, arity)` of the type `func_id` to a rule, and to
  host code it is its ID, the text `"Mod:name/arity"`
  (`Argus.InstrId.func_id/3`): what an extractor writes in a column
  declared `:func_id`, and what a reader of rows is given back. So a
  column or a field declared `:func_id` is one of the type `func_id`
  here (`t:Argus.Schema.field_type/0`), `encode/2` takes the ID apart
  into the value (`function/1`), and `value/3` and `decode/2` answer
  the ID again (`function_id/1`). A fact file and an engine hold the
  value's id, as for any type.

  ## A module

  A module is held as text outside the rules too. A column or a field
  declared `{:value, :module}` holds, to host code, the text an
  extractor always wrote there: a module as `inspect/1` spells it
  (`"Demo.Server"`, `":gen_server"`), `"via:Registry"` for a process
  named through a registry, or `"dynamic"` where the bytecode names
  none. To a rule it is the value `mod(name)`, `via_registry(registry)`
  or `dynamic()` of the type `module`, so that the three cannot
  be confused with each other or joined by accident: `encode/2` reads
  the text as the value (`spelled/2`) and `value/3` and `decode/2`
  answer the text again (`spelling/2`).

  What a started process runs (`process_start.runs`) is the third: the
  ID of the function a spawn enters, a server's callback module, or
  `"dynamic"`, as text here, and to a rule the value `function(func)`,
  `module(mod)` or `dynamic()` of the type `runs`. Text that
  spells a function's ID is the function.

  ## An object

  An abstract object of the points-to stage (the type `object`) is the
  fourth. Host code holds one as the name it always had: an extractor
  writes `"Demo:run/1#3"` for a term built at an instruction,
  `"Demo:run/1#3/0.1"` for a part of what a call builds, `"server
  Demo:run/1#3"` for a process and `"table Demo:run/1#3"` for a table,
  and a reader of rows is given those and the names the rules' own
  objects always had (`"start Demo:run/1#3"`, `"child Demo.Sup#0"`).
  `spelled/2` reads only what an extractor writes: an object a rule
  builds from a call and another object is handed as its value
  (`{:built, call, object}`), since an instruction's ID may hold a space
  and its name cannot be told apart again. `spelling/2` writes every
  one.

  ## Ids and given rows

  A program lowered for FlowLog holds a value as a 128-bit id computed
  from its contents, and is given, for each constructor, the rows of the
  values an input holds: the relation `type__constructor__given`, a row
  of the id and the constructor's fields, a field that is itself a value
  by its id (`Herbrand.Pass.Constructors`, "Values an input gives").

  `encode/2` makes a producer's rows that: each value in a column of a
  declared type becomes its id, in decimal, and each different value, at
  any depth, a row of its constructor's given relation. It is applied
  where an extractor's rows are taken (`Argus.Pipeline`), so a fact
  file, a module's pack and an engine all hold ids, and `decode/2` reads
  them back.

  The id is the one the lowered rules compute for the same contents,

      id = hash128("type.constructor", fields...)

  where `hash128` is FlowLog's (the first sixteen bytes of the SHA-256
  of its arguments' encodings). A value of a type with several
  constructors carries its constructor's place among them, as declared
  and counted from 0, in its id's low bits, the hash's bits above them
  (`Herbrand.Values`, "Ids"). This module computes it with no
  code of Herbrand's (the graph's extraction is versioned by the code it
  reaches, `Herbrand.BoundaryTest`); `Argus.ValuesTest` holds it to
  `Herbrand.Values.encode/2`.
  """

  alias Argus.Values.ConstructorError

  @typedoc "A value (see the moduledoc): a tuple, or a function's ID."
  @type value :: tuple() | String.t()

  @typedoc "What a field or a column holds: a schema kind, or a value of the type named."
  @type field_type :: Argus.Schema.field_type()

  @typedoc "A constructor: its name and its fields, in order."
  @type constructor :: %{name: atom(), fields: [{atom(), field_type()}]}

  @typedoc """
  A union type: its name, its constructors and what it is for. `limit`
  is how many values of it a program may hold, for a type whose values
  a rule builds from others of it (`Herbrand.Rules.type/2`); it is no
  part of a value's id.
  """
  @type type :: %{
          required(:name) => atom(),
          required(:constructors) => [constructor(), ...],
          optional(:doc) => String.t(),
          optional(:limit) => pos_integer()
        }

  @typedoc """
  The types and the valued relations a run knows: each type by name,
  and the columns of each relation that has a column of a declared type
  or that an extractor declares.
  """
  @type declared :: %{
          types: %{atom() => type()},
          columns: %{atom() => [{atom(), field_type()}]}
        }

  @typedoc "A constructor's given relation: its name, and whose rows it holds."
  @type given :: %{
          name: atom(),
          type: atom(),
          constructor: atom(),
          columns: [{atom(), field_type()}]
        }

  # The type a function is a value of.
  @function :func_id

  # The types host code holds as text (see the moduledoc, "A function",
  # "A module" and "An object").
  @spelled [:func_id, :module, :runs, :object]

  # The kinds of column and of field that hold an integer, and the
  # ranges of the engine's types for them (`number?/2`).
  @number_kinds [:number, :int64, :label]
  @int32 -0x80000000..0x7FFFFFFF
  @int64 -0x8000000000000000..0x7FFFFFFFFFFFFFFF

  # The kinds of start an extractor names a process by
  # (`process_start.kind`): the words a started process's name begins
  # with.
  @start_kinds ["spawn", "server", "agent"]

  # ── What is declared ────────────────────────────────────────────────

  @doc """
  The schema's types and valued relations together with those the
  `extractors` declare (`c:Argus.Extractor.declarations/0`).

  Raises `ArgumentError` for a type declared twice apart, a relation an
  extractor declares that the schema holds, and a column of a type no
  one declares: an id is computed from the type's name and the
  constructor's, so two declarations under one name would be two ids
  for one spelling.
  """
  @spec declared([module()]) :: declared()
  def declared(extractors \\ []) when is_list(extractors) do
    own = Enum.map(extractors, &declarations/1)
    own_types = own |> Enum.flat_map(& &1.types) |> Enum.map(&typed/1)

    types =
      Enum.reduce(Argus.Schema.types() ++ own_types, %{}, fn type, types ->
        case Map.get(types, type.name) do
          nil ->
            Map.put(types, type.name, type)

          other ->
            if other.constructors == type.constructors,
              do: types,
              else: raise(ArgumentError, declared_apart(type, other))
        end
      end)

    # A column of a union type names a declared type, so a run with no
    # type has no valued relation, and does not ask.
    valued = if map_size(types) == 0, do: %{}, else: Argus.Schema.valued()

    own_columns =
      for %{name: name, fields: fields} <- Enum.flat_map(own, & &1.relations), into: %{} do
        if Argus.Schema.columns(name) != :error do
          raise ArgumentError,
                "the relation #{name} is the schema's: an extractor declares only relations " <>
                  "of its own"
        end

        {name, Enum.map(fields, fn field -> field({elem(field, 0), elem(field, 1)}) end)}
      end

    # The schema's own columns name its own types, which it holds where
    # it is compiled: what is checked for every producer of every
    # function is what the extractors declare.
    check!(%{types: types, columns: own_columns})
    %{types: types, columns: Map.merge(valued, own_columns)}
  end

  # A column or a field declared `:func_id` is one of the type
  # `func_id` (see the moduledoc, "A function").
  defp typed(%{constructors: constructors} = type) do
    constructors =
      Enum.map(constructors, fn constructor ->
        %{constructor | fields: Enum.map(constructor.fields, &field/1)}
      end)

    %{type | constructors: constructors}
  end

  defp field({name, :func_id}), do: {name, {:value, @function}}
  defp field({name, kind}), do: {name, kind}

  @doc """
  The type a column or a field of the kind holds a value of, or `nil`
  for one that holds text or a number: the type named, and `func_id`
  for a function's column.

      iex> Argus.Values.type_of({:value, :where})
      :where

      iex> Argus.Values.type_of(:func_id)
      :func_id

      iex> Argus.Values.type_of(:instr_id)
      nil

      iex> Argus.Values.type_of({:one_of, :try_kind})
      nil
  """
  @spec type_of(field_type()) :: atom() | nil
  def type_of({:value, type}) when is_atom(type), do: type
  # A closed type's column holds the word itself.
  def type_of({:one_of, type}) when is_atom(type), do: nil
  def type_of(:func_id), do: @function
  def type_of(kind) when is_atom(kind), do: nil

  @doc """
  A function's value from its ID: `{:mfa, mod, name, arity}`, the module
  as `inspect/1` spells it. Raises `ArgumentError` for text that is no
  function's ID, and for one that does not spell back as it was given
  (`"M:f/01"`): two texts would be one value.

      iex> Argus.Values.function("Demo:run/1")
      {:mfa, "Demo", "run", 1}

      iex> Argus.Values.function(":lists:map/2")
      {:mfa, ":lists", "map", 2}
  """
  @spec function(String.t()) :: {:mfa, String.t(), String.t(), non_neg_integer()}
  def function(id) when is_binary(id) do
    with {:ok, %{module: mod, func: name, arity: arity}} <- Argus.InstrId.parse_func(id),
         value = {:mfa, mod, name, arity},
         ^id <- function_id(value) do
      value
    else
      _ -> raise ArgumentError, "#{inspect(id)} is no function's ID (`Mod:name/arity`)"
    end
  end

  @doc """
  A function's ID from its value: `function/1`'s inverse, and the text a
  rule would have glued from the same parts.

      iex> Argus.Values.function_id({:mfa, "Demo", "run", 1})
      "Demo:run/1"
  """
  @spec function_id({:mfa, String.t(), String.t(), integer()}) :: String.t()
  def function_id({:mfa, mod, name, arity})
      when is_binary(mod) and is_binary(name) and is_integer(arity),
      do: mod <> ":" <> name <> "/" <> Integer.to_string(arity)

  @doc """
  The value of a type host code holds as text, from the text: a
  function from its ID (`function/1`), a module from its spelling, an
  object from the name an extractor gives it.

  An object's name is read strictly. Raises `ArgumentError` for text
  that is none an extractor writes: the names the rules' own objects
  are spelled with (`"start Demo:run/1#3"`) are not read back, and such
  an object is handed as its value. So is a name that reads as two
  objects (an instruction's ID that is also one with a path after it).

      iex> Argus.Values.spelled(:module, "Demo.Server")
      {:mod, "Demo.Server"}

      iex> Argus.Values.spelled(:module, "via:Demo.Registry")
      {:via_registry, "Demo.Registry"}

      iex> Argus.Values.spelled(:module, "dynamic")
      {:dynamic}

      iex> Argus.Values.spelled(:runs, "Demo:loop/1")
      {:function, "Demo:loop/1"}

      iex> Argus.Values.spelled(:runs, "Demo.Server")
      {:module, "Demo.Server"}

      iex> Argus.Values.spelled(:object, "Demo:run/1#3")
      {:alloc, "Demo:run/1#3"}

      iex> Argus.Values.spelled(:object, "Demo:run/1#3/0.pair(Demo:run/1#2)")
      {:part, "Demo:run/1#3", "0.pair(Demo:run/1#2)"}

      iex> Argus.Values.spelled(:object, "server Demo:run/1#3")
      {:started, "server", "Demo:run/1#3"}

      iex> Argus.Values.spelled(:object, "table Demo:run/1#3")
      {:ets, "Demo:run/1#3"}
  """
  @spec spelled(:func_id | :module | :runs | :object, String.t()) :: tuple()
  def spelled(:func_id, id), do: function(id)
  def spelled(:runs, "dynamic"), do: {:dynamic}

  def spelled(:runs, text) when is_binary(text),
    do: if(function?(text), do: {:function, text}, else: {:module, text})

  def spelled(:module, "dynamic"), do: {:dynamic}
  def spelled(:module, "via:" <> registry), do: {:via_registry, registry}
  def spelled(:module, name) when is_binary(name), do: {:mod, name}

  def spelled(:object, text) when is_binary(text) do
    value =
      with nil <- prefixed_object(text),
           nil <- site_object(text) do
        raise ArgumentError, no_object(text)
      end

    # Two texts under one value would be one object to the rules.
    if spelling(:object, value) == text, do: value, else: raise(ArgumentError, no_object(text))
  end

  # A table's name, or a started process's: a word of a closed set, a
  # space and the instruction. No instruction's ID begins with one of
  # the words and a space (a module is spelled as `inspect/1` spells it).
  defp prefixed_object("table " <> site), do: if(site?(site), do: {:ets, site})

  defp prefixed_object(text) do
    case :binary.split(text, " ") do
      [kind, site] when kind in @start_kinds -> if site?(site), do: {:started, kind, site}
      _other -> nil
    end
  end

  # A term's name: the instruction that built it, and for a part of what
  # a call builds, a slash and its path inside the result. A path's
  # steps may name other terms, so the instruction is the shortest
  # beginning of the text that is one and that a slash follows.
  #
  # A function's name may hold a slash and a number sign, so a text can
  # be both an instruction's ID and one with a path after it
  # (`"Demo:run/1#3/0.Demo:new/0#2"`). Either reading spells back as
  # the text, so neither is taken: such a name is refused, and whoever
  # writes one hands the value (`{:part, site, path}`).
  defp site_object(text) do
    case {site?(text), part_object(text, 0)} do
      {true, nil} -> {:alloc, text}
      {false, part} -> part
      {true, {:part, _site, _path}} -> raise ArgumentError, two_objects(text)
    end
  end

  defp part_object(text, from) do
    case :binary.match(text, "/", scope: {from, byte_size(text) - from}) do
      {at, 1} ->
        site = binary_part(text, 0, at)
        path = binary_part(text, at + 1, byte_size(text) - at - 1)

        if path != "" and site?(site),
          do: {:part, site, path},
          else: part_object(text, at + 1)

      :nomatch ->
        nil
    end
  end

  # An instruction's ID, its module as `inspect/1` spells one: with a
  # space only inside quotes. So a name the rules spell with a word and
  # a space ahead of an ID (`"start Demo:run/1#3"`) is no ID of a module
  # `start Demo`.
  defp site?(text) do
    case Argus.InstrId.parse(text) do
      {:ok, %Argus.InstrId{module: ":\"" <> _quoted}} -> true
      {:ok, %Argus.InstrId{module: module}} -> not String.contains?(module, " ")
      :error -> false
    end
  end

  defp two_objects(text) do
    "#{inspect(text)} names two objects, a term built at an instruction and a part of what " <>
      "a call builds: hand the value itself (`{:alloc, site}` or `{:part, site, path}`)"
  end

  defp no_object(text) do
    "#{inspect(text)} is no object's name as an extractor writes one (an instruction's ID, " <>
      "one and a path, `<kind> <id>` for a process or `table <id>`)"
  end

  @doc """
  The text host code holds a value of such a type as: `spelled/2`'s
  inverse.

      iex> Argus.Values.spelling(:module, {:via_registry, "Demo.Registry"})
      "via:Demo.Registry"

      iex> Argus.Values.spelling(:func_id, {:mfa, "Demo", "run", 1})
      "Demo:run/1"

  An object is spelled whoever made it, a rule's own as the rules
  always named it. An object or a function inside one is the text it
  is held as.

      iex> Argus.Values.spelling(:object, {:built, "Demo:run/1#3", "Demo:new/0#1"})
      "built Demo:run/1#3 Demo:new/0#1"

      iex> Argus.Values.spelling(:object, {:child, "Demo.Sup", 0})
      "child Demo.Sup#0"
  """
  @spec spelling(:func_id | :module | :runs | :object, tuple()) :: String.t()
  def spelling(:func_id, value), do: function_id(value)
  def spelling(:runs, {:dynamic}), do: "dynamic"
  def spelling(:runs, {:module, mod}) when is_binary(mod), do: mod
  def spelling(:runs, {:function, id}) when is_binary(id), do: id

  def spelling(:module, {:dynamic}), do: "dynamic"

  def spelling(:module, {:via_registry, registry}) when is_binary(registry),
    do: "via:" <> registry

  def spelling(:module, {:mod, name}) when is_binary(name), do: name

  def spelling(:object, {:alloc, site}) when is_binary(site), do: site

  def spelling(:object, {:part, site, path}) when is_binary(site) and is_binary(path),
    do: site <> "/" <> path

  def spelling(:object, {:started, kind, site}) when is_binary(kind) and is_binary(site),
    do: kind <> " " <> site

  def spelling(:object, {:ets, site}) when is_binary(site), do: "table " <> site
  def spelling(:object, {:pair, map}), do: "pair " <> object_text(map)
  def spelling(:object, {:kept, call}) when is_binary(call), do: "start " <> call
  def spelling(:object, {:kept_result, call}) when is_binary(call), do: "result " <> call

  def spelling(:object, {:built, call, term}) when is_binary(call),
    do: "built " <> call <> " " <> object_text(term)

  def spelling(:object, {:outside, callee}), do: "outside " <> function_text(callee)

  def spelling(:object, {:child, supervisor, pos})
      when is_binary(supervisor) and is_integer(pos),
      do: "child " <> supervisor <> "#" <> Integer.to_string(pos)

  # An object or a function inside an object: the text it is read back
  # as (`value/3`), or the value a caller wrote out whole.
  defp object_text(text) when is_binary(text), do: text
  defp object_text(value) when is_tuple(value), do: spelling(:object, value)

  defp function_text(id) when is_binary(id), do: id
  defp function_text(value) when is_tuple(value), do: function_id(value)

  # Whether text is a function's ID, spelled as `function_id/1` spells it.
  defp function?(text) do
    case Argus.InstrId.parse_func(text) do
      {:ok, %{module: mod, func: name, arity: arity}} ->
        function_id({:mfa, mod, name, arity}) == text

      _other ->
        false
    end
  end

  @doc "Whether host code holds the type's values as text (`spelled/2`)."
  @spec spelled?(atom()) :: boolean()
  def spelled?(type), do: type in @spelled

  @doc """
  The type host code holds as text (`spelled/2`) that a program's type
  is, or `nil`: the type of that name among the schema's, when the
  program declares it as the schema does. `constructors` are the
  program's, in order, each by its name and what each of its fields
  holds: text, a number, or a value of the type named.

  A name alone does not say so. A program of a caller's own may declare
  a type `object` or `module` that is none of argus's, and its values
  are read back as any other type's.

      iex> Argus.Values.spelled_type("module", [{"mod", [:text]}, {"via_registry", [:text]}, {"dynamic", []}])
      :module

      iex> Argus.Values.spelled_type("module", [{"unit", [:text, :number]}])
      nil

      iex> Argus.Values.spelled_type("where", [{"at", [:text]}])
      nil
  """
  @spec spelled_type(String.t(), [{String.t(), [:text | :number | {:value, String.t()} | term()]}]) ::
          :func_id | :module | :runs | :object | nil
  def spelled_type(name, constructors) when is_binary(name) and is_list(constructors) do
    Enum.find_value(Argus.Schema.types(), fn %{name: type, constructors: declared} ->
      if type in @spelled and Atom.to_string(type) == name and
           constructors == Enum.map(declared, &outline/1),
         do: type
    end)
  end

  defp outline(%{name: name, fields: fields}) do
    {Atom.to_string(name),
     Enum.map(fields, fn {_field, kind} ->
       case type_of(kind) do
         nil when kind in [:number, :int64, :label] -> :number
         nil -> :text
         type -> {:value, Atom.to_string(type)}
       end
     end)}
  end

  @doc """
  What an extractor declares of its own: `%{types: [], relations: []}`
  for one that declares nothing.
  """
  @spec declarations(module()) :: %{types: [type()], relations: [map()]}
  def declarations(extractor) when is_atom(extractor) do
    if Code.ensure_loaded?(extractor) and function_exported?(extractor, :declarations, 0) do
      declared = extractor.declarations()
      %{types: Map.get(declared, :types, []), relations: Map.get(declared, :relations, [])}
    else
      %{types: [], relations: []}
    end
  end

  defp declared_apart(type, other) do
    "the type #{type.name} is declared twice, apart (#{inspect(other.constructors)} and " <>
      "#{inspect(type.constructors)}): a value's id is computed from its type's name"
  end

  @doc """
  `declared` checked: every column and every field of a declared type
  names a type that is declared, and no two constructors of a type share
  a name. Raises `ArgumentError` otherwise.
  """
  @spec check!(declared()) :: declared()
  def check!(%{types: types, columns: columns} = declared) do
    for {_name, type} <- types do
      names = Enum.map(type.constructors, & &1.name)

      if names != Enum.uniq(names) do
        raise ArgumentError, "the type #{type.name} names a constructor twice"
      end

      for %{name: constructor, fields: fields} <- type.constructors,
          {field, {:value, named}} <- fields,
          not is_map_key(types, named) do
        raise ArgumentError,
              "the field #{field} of #{type.name}.#{constructor} is of the type #{named}, " <>
                "which is not declared"
      end
    end

    for {relation, fields} <- columns, {field, {:value, named}} <- fields do
      if not is_map_key(types, named) do
        raise ArgumentError,
              "the column #{field} of #{relation} is of the type #{named}, which is not declared"
      end
    end

    declared
  end

  @doc """
  Whether a run holds any value at all: a declared relation has a column
  of a declared type. Without one `decode/2` changes nothing, and is not
  called; `encode/2` still spells the rows' numbers.
  """
  @spec any?(declared()) :: boolean()
  def any?(%{columns: columns}),
    do: Enum.any?(columns, fn {_relation, fields} -> Enum.any?(fields, &value_field?/1) end)

  defp value_field?({_name, {:value, _type}}), do: true
  defp value_field?({_name, _kind}), do: false

  defp number_field?({_name, kind}), do: kind in @number_kinds

  @doc """
  The given relation of each constructor of `types`, in the types' and
  the constructors' order: named `type__constructor__given`, as the
  lowering names the input it reads the rows from, with the id's column
  and then the constructor's fields.
  """
  @spec given([type()] | %{atom() => type()}) :: [given()]
  def given(types) when is_map(types),
    do: types |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1)) |> given()

  def given(types) when is_list(types) do
    for %{name: type, constructors: constructors} <- types,
        %{name: constructor, fields: fields} <- constructors do
      %{
        name: given_name(type, constructor),
        type: type,
        constructor: constructor,
        columns: [{:id, {:value, type}} | Enum.map(fields, &field/1)]
      }
    end
  end

  @doc """
  The name of a constructor's given relation.

      iex> Argus.Values.given_name(:where, :at)
      :where__at__given
  """
  @spec given_name(atom(), atom()) :: atom()
  def given_name(type, constructor) when is_atom(type) and is_atom(constructor),
    do: String.to_atom("#{type}__#{constructor}__given")

  @doc """
  The columns of a relation as `declared` knows them: a valued or an
  extractor's relation's, or a given relation's; `:error` for any
  other.
  """
  @spec columns(declared(), atom()) :: {:ok, [{atom(), field_type()}]} | :error
  def columns(%{columns: columns, types: types}, relation) when is_atom(relation) do
    case columns do
      %{^relation => fields} ->
        {:ok, fields}

      _ ->
        case Enum.find(given(types), &(&1.name == relation)) do
          nil -> :error
          %{columns: fields} -> {:ok, fields}
        end
    end
  end

  # ── Ids ─────────────────────────────────────────────────────────────

  @doc """
  FlowLog's `hash128(v1, ..., vn)` of integers, strings and ids: the
  first sixteen bytes, big-endian, of the SHA-256 of the values'
  encodings laid end to end, an integer as `i` and its 128-bit two's
  complement, a string as `s`, its length in bytes as 64 bits and its
  bytes, and an id (`{:id, id}`: the id of a value inside the value
  hashed) as `d` and its 128 bits.

  A string is hashed as an engine holds it (`Argus.Tsv.held/1`): UTF-8
  text as its bytes, and a byte that is no text as the character the
  engine keeps for it. So the id written for a value whose field holds
  such a byte (a binary literal, an atom's name) is the id a rule
  computes when it builds the value from the same field.
  """
  @spec hash128([integer() | String.t() | {:id, non_neg_integer()}, ...]) :: non_neg_integer()
  def hash128([_ | _] = values) do
    <<id::unsigned-big-128, _rest::binary>> = :crypto.hash(:sha256, Enum.map(values, &hashed/1))
    id
  end

  defp hashed(value) when is_integer(value), do: [?i, <<value::signed-big-128>>]
  defp hashed({:id, id}) when is_integer(id), do: [?d, <<id::unsigned-big-128>>]

  # A string as the engine holds it: a byte that is not UTF-8 text is a
  # character of the engine's own there (`Argus.Tsv.held/1`), and the
  # engine hashes what it holds.
  defp hashed(value) when is_binary(value) do
    held = Argus.Tsv.held(value)
    [?s, <<byte_size(held)::unsigned-big-64>>, held]
  end

  @doc """
  The id of a value of the type named, as a lowered program computes it
  (see the moduledoc). Raises for a term that is no value of the type:
  `ArgumentError`, or an error that names the type's constructors for a
  tuple that is none of them.
  """
  @spec id(value(), atom(), declared() | %{atom() => type()}) :: non_neg_integer()
  def id(value, type, %{types: types}), do: id(value, type, types)

  def id(value, type, types) when is_map(types) do
    {id, _state} = built(value, type, types, nil)
    id
  end

  # A value's id, and with a state its row and the rows of the values
  # inside it put among the given rows. A value met before is its id,
  # looked up: a function's value stands in every row that names it.
  defp built(value, type, types, state) do
    case state do
      %{memo: %{{^type, ^value} => id}} ->
        {id, state}

      # A function is handed as its ID and a module as its text, and
      # each is met again under it.
      _ when type in @spelled and is_binary(value) ->
        {id, state} = built(spelled(type, value), type, types, state)
        {id, state && %{state | memo: Map.put(state.memo, {type, value}, id)}}

      _ ->
        {constructor, fields} = constructor!(value, type, types)

        # Each column as the row holds it, and as it is hashed: a value
        # inside the value is its id, hashed as an id.
        {columns, state} =
          Enum.map_reduce(Enum.zip(fields, constructor.fields), state, fn
            {field, {_name, {:value, inner}}}, state ->
              {id, state} = built(field, inner, types, state)
              {{id, {:id, id}}, state}

            {field, {_name, @function}}, state ->
              {id, state} = built(field, @function, types, state)
              {{id, {:id, id}}, state}

            {field, {_name, kind}}, state ->
              scalar = scalar!(field, kind, value, type)
              {{scalar, scalar}, state}
          end)

        {held, hashed} = Enum.unzip(columns)

        id =
          identify(
            hash128(["#{type}.#{constructor.name}" | hashed]),
            tag(Map.fetch!(types, type), constructor)
          )

        {id, remember(state, type, constructor.name, value, [id | held])}
    end
  end

  defp remember(nil, _type, _constructor, _value, _row), do: nil

  defp remember(%{memo: memo, rows: rows}, type, constructor, value, row) do
    name = given_name(type, constructor)

    %{
      memo: Map.put(memo, {type, value}, hd(row)),
      rows: Map.update(rows, name, %{row => true}, &Map.put(&1, row, true))
    }
  end

  # A constructor's place among its type's, and the bits that tell
  # them apart; `nil` for a type's only constructor.
  defp tag(%{constructors: [_only]}, _constructor), do: nil

  defp tag(%{constructors: constructors}, constructor) do
    place = Enum.find_index(constructors, &(&1.name == constructor.name))
    {place, Enum.find(1..64, &(Bitwise.bsl(1, &1) >= length(constructors)))}
  end

  # The hash, or the hash's bits above the constructor's place.
  defp identify(hash, nil), do: hash

  defp identify(hash, {place, width}) do
    low = Bitwise.bsl(1, width) - 1
    Bitwise.bor(Bitwise.band(hash, Bitwise.bnot(low)), place)
  end

  defp constructor!(value, type, types) when is_tuple(value) and tuple_size(value) > 0 do
    %{constructors: constructors} =
      Map.get(types, type) || raise ArgumentError, "the type #{type} is not declared"

    [tag | fields] = Tuple.to_list(value)

    case Enum.find(constructors, &(&1.name == tag)) do
      %{fields: declared} = constructor when length(declared) == length(fields) ->
        {constructor, fields}

      # A constructor is spelled in the code that wrote the value: no
      # module's content makes one up.
      _none ->
        raise ConstructorError,
          type: type,
          value: value,
          declared: for(%{name: name, fields: fields} <- constructors, do: {name, length(fields)})
    end
  end

  defp constructor!(value, type, _types),
    do: raise(ArgumentError, "#{inspect(value)} is no value of the type #{type}")

  # A field that is no value: a string where the kind is one, an integer
  # where it is a number, in the number's range (`number?/2`).
  defp scalar!(field, kind, _value, _type)
       when kind in [:symbol, :instr_id, :module_name] and is_binary(field),
       do: field

  defp scalar!(field, kind, value, type) when kind in @number_kinds do
    if number?(kind, field) do
      field
    else
      raise ArgumentError,
            "#{inspect(field)} is no #{kind} (#{range(kind)}), in the value #{inspect(value)} " <>
              "of the type #{type}"
    end
  end

  defp scalar!(field, kind, value, type) do
    raise ArgumentError,
          "#{inspect(field)} is no #{kind}, in the value #{inspect(value)} of the type #{type}"
  end

  # ── Numbers ─────────────────────────────────────────────────────────

  @doc """
  Whether `term` is a number of the kind: an integer in the range of
  the engine's type for it. A `:number` is a 32-bit integer, negative
  ones among them (`-1` stands for none or for no bound in several
  relations); an `:int64` a 64-bit one; a `:label` a `:number` no BEAM
  label makes negative, `0` standing for no label. The engine refuses a
  fact file that holds a number out of its column's range, which fails
  every program that reads the relation, so a producer's row that holds
  one fails the producer's own step where it is handed (`encode/2`).

      iex> Argus.Values.number?(:number, -1)
      true

      iex> Argus.Values.number?(:label, -1)
      false

      iex> Argus.Values.number?(:number, 2_147_483_648)
      false

      iex> Argus.Values.number?(:int64, 2_147_483_648)
      true

      iex> Argus.Values.number?(:number, "3")
      false
  """
  @spec number?(:number | :int64 | :label, term()) :: boolean()
  def number?(:number, term), do: is_integer(term) and term in @int32
  def number?(:label, term), do: is_integer(term) and term >= 0 and term in @int32
  def number?(:int64, term), do: is_integer(term) and term in @int64

  defp range(:number), do: "an integer of 32 bits"
  defp range(:label), do: "an integer of 32 bits, not negative"
  defp range(:int64), do: "an integer of 64 bits"

  # A number's column of a producer's row as text: the integer it holds
  # in its kind's range, spelled in decimal. Anything else, text that
  # spells one among it, is the producer's fault.
  defp spelled_number(relation, column, kind, cell, row) do
    if number?(kind, cell) do
      Integer.to_string(cell)
    else
      raise ArgumentError, number_error(relation, column, kind, cell, row)
    end
  end

  defp number_error(relation, column, kind, cell, row) do
    "the column #{column} of the relation #{relation} holds a #{kind} (#{range(kind)}), and " <>
      "the row #{inspect(row, limit: :infinity)} holds #{inspect(cell)} there" <>
      if(is_binary(cell),
        do:
          ": a producer hands a number's column the integer, which is spelled as text " <>
            "where its rows are taken",
        else: ""
      )
  end

  # ── Rows to text ────────────────────────────────────────────────────

  @doc """
  A producer's rows as text: each value in a column of a declared type
  as its id, each integer in a column of a number (`:number`, `:int64`,
  `:label`) in decimal, and under each constructor's given relation a
  row for each different value the rows hold, at any depth. A relation
  with neither column is as it was. Rows are in the order they were
  given; a given relation's are sorted.

  A number's column is the declared columns' (`declared/1`, which
  holds an extractor's relations) or, for a relation they leave out,
  the schema's (`Argus.Schema.numeric/0`). It holds the integer and
  nothing else: text that spells one is refused, as an integer in a
  column of text is where the pipeline takes a producer's rows. So the
  spelling of a number is one place's, the same for every producer.

  A column of a closed type (`Argus.Schema.closed_columns/0`) is held to
  the words its type lists: every producer's rows pass through here
  once, before anything is stored, so a word an extractor writes that
  the schema does not list goes no further.

  Raises `ArgumentError` for a term that is no value of its column's
  type, for a word that is no member of its column's closed type, for
  a cell of a number's column that is no integer of its kind's range
  (`number?/2`), and for a row whose width is not its relation's. A
  value written with a constructor its type does not declare, by name or by its number of
  fields, raises an error of its own, which names the relation, the
  column and the value: the code that wrote the row is at fault, not
  the module it read, and the pipeline does not take it for a module's
  extraction error.
  """
  @spec encode(%{atom() => [list()]}, declared()) :: %{atom() => [[String.t()]]}
  def encode(facts, declared) when is_map(facts) do
    %{types: types, columns: columns} = declared
    closed = Argus.Schema.closed_columns()
    numeric = Argus.Schema.numeric()

    {encoded, state} =
      Enum.map_reduce(facts, %{memo: %{}, rows: %{}}, fn {relation, rows}, state ->
        with %{^relation => held} <- closed, do: Enum.each(rows, &members!(relation, &1, held))

        # A relation the declared columns leave out holds no value to
        # this encoding, even one the schema's columns type as a value's
        # (a declaration of only some types), and its numbers are the
        # schema's.
        {fields, values?} =
          case Map.fetch(columns, relation) do
            {:ok, fields} -> {fields, Enum.any?(fields, &value_field?/1)}
            :error -> {Map.get(numeric, relation, []), false}
          end

        cond do
          values? ->
            {rows, state} =
              Enum.map_reduce(rows, state, &encode_row(relation, &1, fields, types, &2))

            {{relation, rows}, state}

          Enum.any?(fields, &number_field?/1) ->
            {{relation, Enum.map(rows, &number_row(relation, &1, fields))}, state}

          true ->
            {{relation, rows}, state}
        end
      end)

    Enum.reduce(state.rows, Map.new(encoded), fn {name, rows}, facts ->
      rows = rows |> Map.keys() |> Enum.sort() |> Enum.map(&text/1)
      # Newest first, as a producer's rows are (`Argus.Pipeline.Writer.encode/2`).
      Map.update(facts, name, Enum.reverse(rows), &(Enum.reverse(rows) ++ &1))
    end)
  end

  # A row's columns of a closed type each hold a word the type lists.
  defp members!(relation, row, held) do
    Enum.each(held, fn {at, column, type, members} ->
      word = Enum.at(row, at)

      if word not in members do
        raise ArgumentError,
              "#{inspect(word)} is no member of the closed type #{type}, which the column " <>
                "#{column} of the relation #{relation} holds (it is one of " <>
                "#{Enum.map_join(members, ", ", &inspect/1)}). The row is " <>
                "#{inspect(row, limit: :infinity)}. The extractor that wrote it and the type " <>
                "disagree: list the word in `Argus.Schema.Types.closed/0`, or write one it lists"
      end
    end)
  end

  defp encode_row(relation, row, fields, types, state)
       when length(row) == length(fields) do
    Enum.map_reduce(Enum.zip(row, fields), state, fn
      {value, {name, {:value, type}}}, state ->
        {id, state} = built_in(relation, name, row, value, type, types, state)
        {Integer.to_string(id), state}

      {cell, {name, kind}}, state when kind in @number_kinds ->
        {spelled_number(relation, name, kind, cell, row), state}

      {column, _field}, state ->
        {column, state}
    end)
  end

  defp encode_row(relation, row, fields, _types, _state), do: raise_width(relation, row, fields)

  # A row of a relation that holds numbers and no value: each number
  # spelled, every other column as it is.
  defp number_row(relation, row, fields) when length(row) == length(fields),
    do: spelled_numbers(relation, row, fields, row)

  defp number_row(relation, row, fields), do: raise_width(relation, row, fields)

  defp spelled_numbers(_relation, [], [], _row), do: []

  defp spelled_numbers(relation, [cell | cells], [{name, kind} | fields], row)
       when kind in @number_kinds,
       do: [
         spelled_number(relation, name, kind, cell, row)
         | spelled_numbers(relation, cells, fields, row)
       ]

  defp spelled_numbers(relation, [cell | cells], [_field | fields], row),
    do: [cell | spelled_numbers(relation, cells, fields, row)]

  defp raise_width(relation, row, fields) do
    raise ArgumentError,
          "relation #{relation} expects #{length(fields)} fields, got row #{inspect(row)}"
  end

  # A value's id, as `built/4` answers it, with the row it was written
  # in named where its constructor is none of its type's.
  defp built_in(relation, column, row, value, type, types, state) do
    built(value, type, types, state)
  rescue
    error in ConstructorError ->
      reraise %{error | relation: relation, column: column, row: row}, __STACKTRACE__
  end

  defp text(row) do
    Enum.map(row, fn
      column when is_integer(column) -> Integer.to_string(column)
      column when is_binary(column) -> column
    end)
  end

  # ── Given values counted ────────────────────────────────────────────

  @doc ~S"""
  How many values a constructor's given relation holds: its different
  rows, over every place that holds some. `contents` are the relation's
  rows as the text of each place (a fact file, a stage's output of the
  constructor's rows), a row a line, the id its first column; a row two
  of them hold is one row. What a type's `bound:` counts, for a program that
  leaves its given values to be counted (`Argus.FlowLog.Values`,
  `uncounted`).

      iex> Argus.Values.held(["7\ta\n9\tb\n", "7\ta\n"])
      2
  """
  @spec held([String.t()]) :: non_neg_integer()
  def held(contents) when is_list(contents), do: contents |> rows() |> length()

  # Each different row once, sorted.
  defp rows(contents) do
    contents
    |> Enum.flat_map(&String.split(&1, "\n", trim: true))
    |> :lists.usort()
  end

  # ── Text to values ──────────────────────────────────────────────────

  @typedoc "Each type's values by id, as text: the constructor and its fields' columns."
  @type tables :: %{atom() => %{String.t() => {constructor(), [String.t()]}}}

  @doc """
  Each declared type's values by id, read from the given relations
  among `rows` (by relation name, each row as text).
  """
  @spec tables(%{atom() => [[String.t()]]}, declared()) :: tables()
  def tables(rows, %{types: types}) when is_map(rows) do
    Map.new(types, fn {name, %{constructors: constructors}} ->
      {name,
       for constructor <- constructors,
           [id | columns] <- Map.get(rows, given_name(name, constructor.name), []),
           into: %{} do
         {id, {constructor, columns}}
       end}
    end)
  end

  @doc """
  The value an id of the type named stands for, from `tables/2`. Inside
  a value a string is the text it was and a number an integer, as the
  value was handed: a function, alone or inside a value, is its ID
  (`function_id/1`). Raises `ArgumentError` for an id no given row holds.
  """
  @spec value(String.t(), atom(), tables()) :: value()
  def value(id, type, tables) when is_binary(id) do
    case tables do
      %{^type => %{^id => {constructor, columns}}} ->
        fields =
          Enum.zip_with(columns, constructor.fields, fn
            column, {_name, {:value, inner}} -> value(column, inner, tables)
            column, {_name, @function} -> value(column, @function, tables)
            column, {_name, kind} when kind in [:number, :int64, :label] -> integer!(column)
            column, {_name, _text} -> column
          end)

        value = List.to_tuple([constructor.name | fields])
        if type in @spelled, do: spelling(type, value), else: value

      _missing ->
        raise ArgumentError,
              "the id #{id} of the type #{type} has no given row: the facts do not hold the " <>
                "value it stands for"
    end
  end

  defp integer!(text) do
    case Integer.parse(text) do
      {integer, ""} -> integer
      _ -> raise ArgumentError, "expected a number inside a value, got #{inspect(text)}"
    end
  end

  @doc """
  Rows of text with each id in a column of a declared type read back as
  its value (`value/3`), every other column as it is: `encode/2`'s
  inverse over the relations `declared` knows. The given relations are
  read (`tables/2`) and are not in the answer.

  Raises `ArgumentError` for a row whose width is not its relation's,
  as `encode/2` does.
  """
  @spec decode(%{atom() => [[String.t()]]}, declared()) :: %{atom() => [list()]}
  def decode(rows, %{types: types, columns: columns} = declared) when is_map(rows) do
    tables = tables(rows, declared)
    given = MapSet.new(given(types), & &1.name)

    for {relation, rows} <- rows, not MapSet.member?(given, relation), into: %{} do
      case Map.get(columns, relation) do
        nil ->
          {relation, rows}

        fields ->
          {relation, Enum.map(rows, &decode_row(relation, &1, fields, tables))}
      end
    end
  end

  # A row of another width was written under another schema: read
  # column by column it would lose a column, or read one as another
  # type's id. Refused as `encode/2` refuses one.
  defp decode_row(_relation, row, fields, tables) when length(row) == length(fields) do
    Enum.zip_with(row, fields, fn
      column, {_name, {:value, type}} -> value(column, type, tables)
      column, _field -> column
    end)
  end

  defp decode_row(relation, row, fields, _tables) do
    raise ArgumentError,
          "relation #{relation} expects #{length(fields)} fields, got row #{inspect(row)}"
  end

  # ── Spelling ────────────────────────────────────────────────────────

  @doc ~S"""
  A value as text, for a reader: the constructor and its fields in
  parentheses, a string quoted. Where a tool shows a value and nothing
  says how its type is to be spelled (`Argus.Values.Renaming`), this is
  how. A list, a record and a boolean inside a value a solve answers
  (`Argus.FlowLog.Values`) are spelled too.

      iex> Argus.Values.spell({:of_site, {:at, "M:f/1#3"}})
      "of_site(at(\"M:f/1#3\"))"

      iex> Argus.Values.spell({:nowhere})
      "nowhere()"
  """
  @spec spell(term()) :: String.t()
  def spell(value) when is_boolean(value), do: Atom.to_string(value)
  def spell(value) when is_binary(value), do: inspect(value)
  def spell(value) when is_integer(value), do: Integer.to_string(value)
  def spell(value) when is_list(value), do: "[" <> Enum.map_join(value, ", ", &spell/1) <> "]"

  def spell(value) when is_tuple(value) do
    case Tuple.to_list(value) do
      # A union's value is named by its constructor; a record is its fields.
      [tag | fields] when is_atom(tag) and not is_boolean(tag) ->
        "#{tag}(" <> Enum.map_join(fields, ", ", &spell/1) <> ")"

      fields ->
        "{" <> Enum.map_join(fields, ", ", &spell/1) <> "}"
    end
  end
end
