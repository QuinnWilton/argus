defmodule Herbrand.Test.Ids do
  @moduledoc """
  A value's id, written from its statement (`docs/herbrand/semantics.md`,
  "Identity"; `Herbrand.Values`, "Ids") and from no code of
  `Herbrand.Values`: what `Herbrand.Values.id/2`, a lowered program's
  rules and an engine are each held to.

  An id is a pure function of the type's declaration and the value, so
  one that agrees with `id/3` here is the same in every run, session
  and toolchain: nothing of a run is in it.
  """

  import Bitwise

  alias Herbrand.FlowLog
  alias Herbrand.Reference.Value
  alias Herbrand.Values
  alias Herbrand.Values.Schema

  @doc """
  The id of `value`, a value of the union or list type `type`: the first
  sixteen bytes of the SHA-256 of the constructor's tag and columns, the
  constructor's place in the low bits of a union of several, and the
  length in the low byte of a list of a type that bounds it. The empty
  list is 0.
  """
  @spec id(Values.value(), Herbrand.IR.type(), Schema.t()) :: non_neg_integer()
  def id(value, type, %Schema{} = schema) do
    case {Schema.kind(schema, type), value} do
      {{:list, _name, _element}, []} ->
        0

      {{:list, name, _element}, [head | tail] = list} ->
        [cell] = Schema.constructors(schema, name)
        hashed = hashed(name, cell, [head, tail], schema)

        case Schema.max(schema, name) do
          nil -> hashed
          _max -> (hashed &&& bnot(0xFF)) ||| length(list)
        end

      {{:union, name, constructors}, tuple} when is_tuple(tuple) ->
        [tag | fields] = Tuple.to_list(tuple)
        place = Enum.find_index(constructors, &(&1.name == Atom.to_string(tag)))
        constructor = Enum.at(constructors, place)
        hashed = hashed(name <> "." <> constructor.name, constructor, fields, schema)

        case constructors do
          [_only] ->
            hashed

          several ->
            # As many bits as tell the constructors apart.
            width = Enum.find(1..64, &(bsl(1, &1) >= length(several)))
            (hashed &&& bnot(bsl(1, width) - 1)) ||| place
        end
    end
  end

  defp hashed(tag, constructor, fields, schema) do
    columns =
      for %{type: type, path: [index | rest]} <- Schema.columns(schema, constructor) do
        field = Enum.reduce(rest, Enum.at(fields, index), &elem(&2, &1))

        case Schema.kind(schema, type) do
          {kind, _name, _} when kind in [:union, :list] ->
            [?d, <<id(field, type, schema)::unsigned-big-128>>]

          {:scalar, :id128} ->
            [?d, <<field::unsigned-big-128>>]

          {:scalar, :symbol} ->
            text(field)

          {:scalar, :bool} ->
            [?b, if(field, do: 1, else: 0)]

          {:scalar, float} when float in [:f32, :f64] ->
            [?f, <<Value.float_bits(Value.float(field, float))::unsigned-big-64>>]

          {:scalar, _integer} ->
            [?i, <<field::signed-big-128>>]
        end
      end

    <<id::unsigned-big-128, _rest::binary>> = :crypto.hash(:sha256, [text(tag) | columns])
    id
  end

  defp text(string), do: [?s, <<byte_size(string)::unsigned-big-64>>, string]

  @doc """
  Every value of a union or list type that stands in a column of an
  input the program reads, with its type: the values its inputs give.
  """
  @spec given(Herbrand.Reference.rows(), Values.Boundary.t()) :: [
          {Herbrand.IR.type(), Values.value()}
        ]
  def given(inputs, %Values.Boundary{schema: schema, inputs: declared}) do
    # An input no output depends on is not read, and its values are given no id.
    for {name, {_relation, types, true}} <- declared,
        row <- Map.get(inputs, name, []),
        {value, type} <- Enum.zip(row, types),
        match?({kind, _name, _} when kind in [:union, :list], Schema.kind(schema, type)),
        uniq: true,
        do: {type, value}
  end

  @doc """
  Holds an engine's solve to the ids: each row an engine wrote of an
  output of the written program is the row the answer decodes it to,
  with each value in it as the id `id/3` gives the value. So the id a
  rule of the lowered program computed for a value it built, in whatever
  engine ran it, is the id of that value here, as a given value's is.

  `solved` is the engine's (`t:Herbrand.FlowLog.solved/0`). Answers
  `:ok`, or the output whose rows differ with both sides' rows.
  """
  @spec same(FlowLog.Prepared.t(), FlowLog.solved()) ::
          :ok | {:differs, String.t(), [[String.t()]], [[String.t()]]}
  def same(%FlowLog.Prepared{boundary: nil}, _solved), do: :ok

  def same(%FlowLog.Prepared{boundary: boundary, manifest: manifest} = prepared, {:ok, files}) do
    case FlowLog.answer(prepared, {:ok, files}) do
      {:ok, rows} ->
        boundary.outputs
        |> Enum.filter(fn {_name, {_relation, types}} ->
          Enum.all?(types, &written?(&1, boundary))
        end)
        |> Enum.find_value(:ok, fn {name, {relation, types}} ->
          # An output nothing derives is one an engine may not write.
          file =
            Enum.find_value(manifest.outputs, fn %{name: written, file: file} ->
              if Herbrand.Name.key(written) == Herbrand.Name.key(relation), do: file
            end)

          expected =
            rows
            |> Map.fetch!(name)
            |> Enum.map(fn row ->
              row
              |> Enum.zip_with(types, &held(&1, &2, boundary.schema))
              |> FlowLog.text()
            end)
            |> Enum.sort()

          written = files |> Map.get(file, []) |> Enum.sort()
          if written != expected, do: {:differs, name, written, expected}
        end)

      # A solve that answers no rows holds no id to compare.
      _no_rows ->
        :ok
    end
  end

  def same(%FlowLog.Prepared{}, _stopped_or_failed), do: :ok

  # An engine's file holds strings and numbers: an output with a record
  # in a column is none it writes.
  defp written?(type, boundary),
    do: not match?({:tuple, _fields}, Schema.kind(boundary.schema, type))

  # A column of a written row as the lowered row holds it: a value as
  # its id.
  defp held(value, type, schema) do
    case Schema.kind(schema, type) do
      {kind, _name, _} when kind in [:union, :list] -> id(value, type, schema)
      _scalar -> value
    end
  end
end
