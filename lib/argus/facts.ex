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
  `spawn_call` holds the text the emitter wrote.
  """

  alias Argus.{InstrId, Schema}

  # The given relation of a function's one constructor.
  @functions Argus.Values.given_name(:func_id, :mfa)

  @type row :: %{atom() => term()}
  @type t :: %{atom() => [row()]}

  @doc """
  Decode a raw facts map (`relation => [[String.t()]]`) into typed rows.

  `extractors` are the extractors whose own relations and types the
  facts hold (`c:Argus.Extractor.declarations/0`): their relations are
  decoded as they declare them.

  Raises `ArgumentError` for an id of a union type whose given row the
  facts do not hold.
  """
  @spec decode(%{atom() => [[String.t()]]}, [module()]) :: t()
  def decode(raw, extractors \\ []) when is_map(raw) and is_list(extractors) do
    {columns, tables} = columns(raw, extractors)

    # A module's instruction IDs recur across its relations (an
    # instruction's own row, its defs, its uses, its fall-through), so a
    # pass-local map parses each once and every row naming it shares the
    # struct.
    {decoded, _ids} =
      Enum.map_reduce(raw, %{}, fn {relation, rows}, ids ->
        {rows, ids} = decode_relation(relation, rows, ids, Map.fetch!(columns, relation), tables)
        {{relation, rows}, ids}
      end)

    Map.new(decoded)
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

  defp decode_value(_relation, :func_id, value, ids, tables),
    do: {spelled(value, :func_id, tables), ids}

  defp decode_value(_relation, {:value, type}, value, ids, tables) do
    if Argus.Values.spelled?(type),
      do: {spelled(value, type, tables), ids},
      else: {Argus.Values.value(value, type, tables), ids}
  end

  defp decode_value(relation, kind, value, ids, _values),
    do: {decode_value(relation, kind, value), ids}

  # A value host code holds as text (a function's ID, a module): from
  # the id of its value, or the text itself where the rows hold it (see
  # the moduledoc).
  defp spelled(value, type, tables) do
    if digits?(value),
      do: Argus.Values.value(value, type, tables),
      else: value
  end

  defp digits?(<<digit, rest::binary>>) when digit in ?0..?9, do: rest == "" or digits?(rest)
  defp digits?(_other), do: false

  defp decode_value(_relation, kind, value) when kind in [:symbol, :module_name], do: value
  defp decode_value(_relation, {:one_of, _type}, value), do: value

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
