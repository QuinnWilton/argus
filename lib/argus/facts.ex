defmodule Argus.Facts do
  @moduledoc """
  Schema-driven typed decoding of raw fact rows for in-process consumers.

  `Argus.Pipeline.Emit` produces facts as lists of string fields — the right
  shape for `.facts` files, but stringly for Elixir consumers. This
  module decodes those rows against the relations' columns
  (`Argus.Schema.columns/1`, its one read of the schema): each row becomes
  a map keyed by the schema's field names, with values decoded by field
  kind (numbers and labels to integers, instruction IDs to `Argus.InstrId`
  structs).

  Decoding is *strict*: a row that doesn't match its relation's schema (wrong
  arity, non-numeric number, malformed instruction ID) raises — such a row can
  only come from a bug in an emitter or extractor, and surfacing it loudly at
  the decode boundary beats consumers silently dropping it. Relations not in
  the schema (custom extractor output) pass through undecoded, unless
  their extractor declares them (`decode/2`).

  A column of a union type (`{:value, type}`) holds an id in the raw
  rows, and is decoded to the value it stands for
  (`t:Argus.Values.value/0`), read from the rows of the type's given
  relations, which the raw facts hold beside it. A given relation is
  decoded as any other: its `id` is the value, and its other columns the
  value's fields.

  A function's column (`:func_id`) is decoded to the function's ID. In
  rows read from a fact file it holds the id of the value
  `mfa(mod, name, arity)`, read back from `func_id__mfa__given` as any
  value is. In rows a producer has just handed (the emitter's, which
  the in-process passes decode before anything is written) it holds the
  ID already, and stays as it is: an id is digits alone, which no
  function's ID is. The same holds of every type host code holds as
  text (`Argus.Values.spelled?/1`): a module's column in the emitter's
  `spawn_call` holds the text the emitter wrote. A number's column of
  such rows holds the integer the producer handed, and is that integer.

  ## A part of the facts

  A raw map is whole: a relation's ids are read from other relations of
  it. So a part of one is taken with `project/3`, which keeps the given
  relations the part's values are read from, or from the decoded map,
  where every row holds its values. The two agree:

      facts |> Argus.Facts.project(relations) |> Argus.Facts.decode() ==
        facts |> Argus.Facts.decode() |> Argus.Facts.project(relations)

  A raw map cut down any other way (`Map.take/2`) decodes while no row
  of it holds an id, and is refused, by the name of the given relation
  it lacks, when one does.
  """

  alias Argus.{InstrId, Schema}

  # The given relation of a function's one constructor.
  @functions Argus.Values.given_name(:func_id, :mfa)

  @type row :: %{atom() => term()}
  @type t :: %{atom() => [row()]}

  @typedoc """
  The raw facts: each relation's rows as lists of cells. A `.facts`
  file holds every cell as text. A producer (an extractor, the
  emitter) hands a column of text its string, a column of a number
  (`:number`, `:int64`, `:label`) its integer, and a column of a union
  type its value (`Argus.Values`); the pipeline spells each integer and
  each value as the text a file holds (`Argus.Values.encode/2`) where
  it takes the producer's rows.
  """
  @type raw :: %{atom() => [[cell()]]}

  @typedoc "A raw row's cell: text, an integer or a value (see `t:raw/0`)."
  @type cell :: String.t() | integer() | Argus.Values.value()

  @doc """
  Decode a raw facts map (`t:raw/0`) into typed rows.

  `extractors` are the extractors whose own relations and types the
  facts hold (`c:Argus.Extractor.declarations/0`): their relations are
  decoded as they declare them.

  Raises `ArgumentError` for an id of a union type whose given row the
  facts do not hold. Where the map holds none of the given relation the
  row would be in, it was cut down before it was decoded, and the error
  names the relation and says how a part is taken (`project/3`).
  """
  @spec decode(raw(), [module()]) :: t()
  def decode(raw, extractors \\ []) when is_map(raw) and is_list(extractors) do
    {columns, tables} = columns(raw, extractors)
    values = %{tables: tables, raw: raw, extractors: extractors}

    # A module's instruction IDs recur across its relations (an
    # instruction's own row, its defs, its uses, its fall-through), so a
    # pass-local map parses each once and every row naming it shares the
    # struct.
    {decoded, _ids} =
      Enum.map_reduce(raw, %{}, fn {relation, rows}, ids ->
        {rows, ids} = decode_relation(relation, rows, ids, Map.fetch!(columns, relation), values)
        {{relation, rows}, ids}
      end)

    Map.new(decoded)
  end

  @doc """
  The part of `facts` that is `relations`: those relations, and with
  them the given relations their values are read from
  (`given/2`), so that a raw part decodes (`decode/2`) to the same rows
  as the whole. `facts` is a raw map or a decoded one; a relation it
  does not hold is left out.

  `extractors` are the extractors whose own relations and types the
  facts hold, as `decode/2` takes them.

      {:ok, raw} = Argus.Pipeline.extract(beams)
      part = Argus.Facts.project(raw, [:remote_call, :function_entry])
      typed = Argus.Facts.decode(part)
      typed.remote_call |> hd() |> Map.fetch!(:caller)
      #=> "Demo:run/1"
  """
  @spec project(%{atom() => rows}, [atom()], [module()]) :: %{atom() => rows} when rows: list()
  def project(facts, relations, extractors \\ [])
      when is_map(facts) and is_list(relations) and is_list(extractors) do
    declared = Argus.Values.declared(extractors)

    given =
      for relation <- relations,
          {:ok, fields} <- [fields(relation, declared)],
          given <- given(declared, fields),
          uniq: true,
          do: given

    Map.take(facts, relations ++ given)
  end

  @doc """
  The given relations that the values in columns of `fields` are read
  from: those of each type a column holds, and of each type a value of
  one may hold inside it, in the types' order (`Argus.Values.given/1`).

      iex> declared = Argus.Values.declared()
      iex> Argus.Facts.given(declared, callee: :func_id, site: :instr_id)
      [:func_id__mfa__given]
  """
  @spec given(Argus.Values.declared(), [{atom(), Schema.field_type()}]) :: [atom()]
  def given(%{types: types}, fields) when is_list(fields) do
    reached = reached(held(fields), types, [])
    for %{name: name, type: type} <- Argus.Values.given(types), type in reached, do: name
  end

  defp held(fields) do
    for {_name, kind} <- fields, type = Argus.Values.type_of(kind), type != nil, do: type
  end

  defp reached([], _types, seen), do: seen

  defp reached([type | rest], types, seen) do
    case types do
      %{^type => %{constructors: constructors}} ->
        if type in seen do
          reached(rest, types, seen)
        else
          inside = Enum.flat_map(constructors, &held(&1.fields))
          reached(inside ++ rest, types, [type | seen])
        end

      _undeclared ->
        reached(rest, types, seen)
    end
  end

  # A relation's columns: the schema's, a stage's, an extractor's own or
  # a given relation's.
  defp fields(relation, declared) do
    with :error <- Schema.columns(relation),
         :error <- Argus.Staged.columns(relation),
         do: Argus.Values.columns(declared, relation)
  end

  # Each relation's columns, and each union type's values by id.
  #
  # A fact relation's columns are the schema's, a relation a stage
  # derives is decoded as the stage declares it, and an extractor's own
  # relation as the extractor declares it. Only when a column holds a
  # value are the types read (the narrowest read of the schema is each
  # relation's columns), and with them the given relations of their
  # constructors, which decode as any relation.
  defp columns(raw, extractors) do
    declared = if extractors != [], do: Argus.Values.declared(extractors)

    columns =
      Map.new(raw, fn {relation, _rows} ->
        with :error <- Schema.columns(relation),
             :error <- Argus.Staged.columns(relation),
             true <- declared != nil do
          {relation, Argus.Values.columns(declared, relation)}
        else
          {:ok, fields} -> {relation, {:ok, fields}}
          false -> {relation, :error}
        end
      end)

    # A function's column holds an id only in rows that come with the
    # rows of `func_id__mfa__given`; rows a producer has just handed
    # hold IDs, and the types are not read for them.
    valued? =
      is_map_key(raw, @functions) or
        Enum.any?(columns, fn
          {_relation, {:ok, fields}} -> Enum.any?(fields, &match?({_name, {:value, _type}}, &1))
          {_relation, :error} -> false
        end)

    if valued? do
      declared = declared || Argus.Values.declared()

      columns =
        Map.new(columns, fn
          {relation, :error} -> {relation, Argus.Values.columns(declared, relation)}
          known -> known
        end)

      {columns, Argus.Values.tables(raw, declared)}
    else
      {columns, %{}}
    end
  end

  defp decode_relation(relation, rows, ids, {:ok, fields}, tables) do
    width = length(fields)
    Enum.map_reduce(rows, ids, &decode_row(relation, fields, width, &1, &2, tables))
  end

  defp decode_relation(_relation, rows, ids, :error, _tables), do: {rows, ids}

  defp decode_row(relation, fields, width, row, ids, values) when length(row) == width do
    {pairs, ids} = decode_cells(relation, fields, row, ids, values, [])
    {:maps.from_list(pairs), ids}
  end

  defp decode_row(relation, _fields, width, row, _ids, _values) do
    raise ArgumentError,
          "relation #{relation} expects #{width} fields, got row #{inspect(row)}"
  end

  defp decode_cells(_relation, [], [], ids, _values, acc), do: {acc, ids}

  defp decode_cells(relation, [{name, kind} | fields], [value | row], ids, values, acc) do
    {decoded, ids} = decode_value(relation, kind, value, ids, values)
    decode_cells(relation, fields, row, ids, values, [{name, decoded} | acc])
  end

  defp decode_value(relation, :instr_id, value, ids, _values) do
    case ids do
      %{^value => id} ->
        {id, ids}

      _ ->
        id = decode_value(relation, :instr_id, value)
        {id, Map.put(ids, value, id)}
    end
  end

  defp decode_value(relation, :func_id, value, ids, values),
    do: {spelled(relation, value, :func_id, values), ids}

  defp decode_value(relation, {:value, type}, value, ids, values) do
    if Argus.Values.spelled?(type),
      do: {spelled(relation, value, type, values), ids},
      else: {read(relation, value, type, values), ids}
  end

  defp decode_value(relation, kind, value, ids, _values),
    do: {decode_value(relation, kind, value), ids}

  # A value host code holds as text (a function's ID, a module): from
  # the id of its value, or the text itself where the rows hold it (see
  # the moduledoc).
  defp spelled(relation, value, type, values) do
    if digits?(value),
      do: read(relation, value, type, values),
      else: value
  end

  # The value an id stands for. An id with no row is the facts' fault
  # where they hold the given relations, and the caller's where they do
  # not: the map was cut down, and the relation it lacks is named.
  defp read(relation, id, type, %{tables: tables} = values) do
    Argus.Values.value(id, type, tables)
  rescue
    error in ArgumentError ->
      case lacking(type, values) do
        [] ->
          reraise error, __STACKTRACE__

        lacking ->
          reraise ArgumentError, [message: cut(relation, id, type, lacking)], __STACKTRACE__
      end
  end

  # The given relations a value of `type` is read from that the raw map
  # does not hold.
  defp lacking(type, %{raw: raw, extractors: extractors}) do
    declared = Argus.Values.declared(extractors)
    for given <- given(declared, [{:id, {:value, type}}]), not is_map_key(raw, given), do: given
  end

  defp cut(relation, id, type, lacking) do
    names = Enum.map_join(lacking, ", ", &"`#{&1}`")

    "the relation #{relation} holds the id #{id} of the type #{type}, and the facts hold no " <>
      "#{names} to read it from: a raw fact map holds a value as an id beside the value's " <>
      "row in its type's given relations, so a part of one cannot be decoded without them. " <>
      "Decode the whole map and take relations from the result, or take the part with " <>
      "Argus.Facts.project/3, which keeps the given relations: " <>
      "raw |> Argus.Facts.project(relations) |> Argus.Facts.decode()"
  end

  defp digits?(<<digit, rest::binary>>) when digit in ?0..?9, do: rest == "" or digits?(rest)
  defp digits?(_other), do: false

  defp decode_value(_relation, kind, value) when kind in [:symbol, :module_name], do: value
  defp decode_value(_relation, {:one_of, _type}, value), do: value

  # A producer hands a number's column the integer (`Argus.Values.encode/2`
  # spells it), and the emitter's rows are decoded before they are
  # written (`Argus.Pipeline.Typed`).
  defp decode_value(_relation, kind, value)
       when kind in [:number, :int64, :label] and is_integer(value),
       do: value

  defp decode_value(relation, kind, value) when kind in [:number, :int64, :label] do
    case Integer.parse(value) do
      {int, ""} ->
        int

      _ ->
        raise ArgumentError,
              "relation #{relation}: expected #{kind}, got #{inspect(value)}"
    end
  end

  defp decode_value(relation, :instr_id, value) do
    case InstrId.parse(value) do
      {:ok, id} ->
        id

      :error ->
        raise ArgumentError,
              "relation #{relation}: malformed instruction ID #{inspect(value)}"
    end
  end
end
