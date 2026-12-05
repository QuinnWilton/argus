defmodule Argus.Graph.Named do
  @moduledoc false

  # A solve's constructor rows held to the values its outputs name.
  #
  # A program that holds union values writes each constructor's relation
  # out whole (`Herbrand.Pass.Constructors`): the row of every value the
  # solve built and of every value it was given. The given ones are the
  # facts' (`func_id__mfa__given` holds a row for each function of the
  # program), so a constructor's output moves whenever any module gains or
  # loses a function, whether or not a row the analysis answers names it.
  #
  # An analysis's solve is a cutoff seam of the graph (`Argus.Graph.Solve`):
  # what reads it runs again only when its value moved. So its value holds,
  # of each constructor's rows, those that read its outputs back and no
  # other (`narrow/4`): the row of each id a column of an output holds,
  # and of each id inside such a value, at any depth. `Argus.FlowLog.Values.decode/2`
  # reads no other row, so the rows an analysis answers are the same, and
  # a solve whose outputs did not move has the value it had.
  #
  # A stage's outputs are left whole: a later program reads its ids in
  # rows of its own, and is handed the rows of every value the stage
  # holds (`Argus.FlowLog.Values.handed/2`).

  alias Argus.FlowLog.Values
  alias Roux.Blob

  @typedoc "A solve's outputs: each file by the digest of its content in the store."
  @type written :: %{String.t() => Blob.digest()}

  @doc """
  `written` with the file of each constructor's relation replaced by
  one of the rows the program's outputs name, sorted. `files` names
  each relation's file (a program's `program_io` outputs).

  The answer is remembered in the store by the digests it was made
  from. A file the store no longer holds is `{:error, {:missing_entry,
  digest}}`, and one it cannot keep `{:error, {:adopt_failed, file,
  reason}}`.
  """
  @spec narrow(Blob.t(), Values.plan(), %{String.t() => String.t()}, written()) ::
          {:ok, written()} | {:error, term()}
  def narrow(%Blob{} = store, %{outputs: outputs, types: types}, files, written) do
    constructors =
      for {type, %{constructors: constructors}} <- types,
          %{relation: relation, fields: fields} when relation != nil <- constructors,
          file = Map.get(files, relation),
          is_map_key(written, file),
          do: {type, file, fields}

    holders =
      for {_name, {relation, columns}} <- outputs,
          file = Map.get(files, relation),
          is_map_key(written, file),
          places = places(columns),
          places != [],
          uniq: true,
          do: {file, places}

    if constructors == [] do
      {:ok, written}
    else
      read =
        Enum.uniq(
          for({_type, file, _fields} <- constructors, do: file) ++
            for({file, _places} <- holders, do: file)
        )

      # What the answer is made from: the files read, and what the plan
      # says of them. Two programs may write the same bytes under the
      # same names and hold values in other columns.
      key =
        {__MODULE__, :narrow, Enum.sort(constructors), Enum.sort(holders),
         for(file <- Enum.sort(read), do: {file, Map.fetch!(written, file)})}

      with :miss <- recalled(store, key),
           {:ok, contents} <- contents(store, read, written),
           {:ok, narrowed} <- put(store, kept(constructors, holders, contents)) do
        _ = Blob.remember(store, key, narrowed)
        {:ok, Map.merge(written, narrowed)}
      else
        {:ok, narrowed} -> {:ok, Map.merge(written, narrowed)}
        {:error, _} = error -> error
      end
    end
  end

  # An answer made before, while the store holds every file of it.
  defp recalled(store, key) do
    with {:ok, %{} = narrowed} <- Blob.recall(store, key),
         true <- Enum.all?(narrowed, fn {_file, digest} -> Blob.member?(store, digest) end) do
      {:ok, narrowed}
    else
      _ -> :miss
    end
  end

  defp contents(store, files, written) do
    Enum.reduce_while(files, {:ok, %{}}, fn file, {:ok, acc} ->
      digest = Map.fetch!(written, file)

      case Blob.get(store, digest) do
        {:ok, content} -> {:cont, {:ok, Map.put(acc, file, lines(content))}}
        :miss -> {:halt, {:error, {:missing_entry, digest}}}
      end
    end)
  end

  # A row's fields as they are written: an id is a number in decimal
  # (`Argus.Values`, "Ids"), which no escape of `Argus.Tsv` touches, and
  # no field holds a raw tab. An id is compared as that text, as
  # `Argus.FlowLog.Values.decode/2` compares it.
  defp lines(content) do
    for line <- :binary.split(content, "\n", [:global]), line != "" do
      {line, :binary.split(line, "\t", [:global])}
    end
  end

  defp put(store, kept) do
    Enum.reduce_while(kept, {:ok, %{}}, fn {file, lines}, {:ok, acc} ->
      case Blob.put(store, Enum.map(lines, &[&1, "\n"])) do
        {:ok, digest} -> {:cont, {:ok, Map.put(acc, file, digest)}}
        {:error, reason} -> {:halt, {:error, {:adopt_failed, file, reason}}}
      end
    end)
  end

  # Each constructor's file with the lines of the ids reached from the
  # outputs' columns, through the values inside each value reached.
  defp kept(constructors, holders, contents) do
    # Each type's rows by id: what the row holds inside it.
    tables =
      Enum.reduce(constructors, %{}, fn {type, file, fields}, tables ->
        inside = Enum.flat_map(fields, &inside/1)

        rows =
          for {_line, [id | columns]} <- Map.fetch!(contents, file),
              into: %{},
              do: {id, for({index, inner} <- inside, do: {inner, Enum.at(columns, index)})}

        Map.update(tables, type, rows, &Map.merge(&1, rows))
      end)

    seeds =
      for {file, places} <- holders,
          {_line, row} <- Map.fetch!(contents, file),
          {index, type} <- places,
          do: {type, Enum.at(row, index)}

    # A plain map, not a MapSet: dialyzer rejects an opaque term threaded
    # through recursion.
    reached = reach(seeds, tables, %{})

    # Sorted, so that the file is one whatever order an engine wrote
    # the rows it was cut from in.
    for {type, file, _fields} <- constructors, into: %{} do
      lines =
        for {line, [id | _columns]} <- Map.fetch!(contents, file),
            is_map_key(reached, {type, id}),
            do: line

      {file, Enum.sort(lines)}
    end
  end

  defp reach([], _tables, reached), do: reached

  defp reach([{type, id} = value | rest], tables, reached) do
    if is_map_key(reached, value) do
      reach(rest, tables, reached)
    else
      # An id no row holds is the empty list's, or one `decode/2`
      # refuses when the row that names it is read.
      inside = tables |> Map.get(type, %{}) |> Map.get(id, [])
      reach(inside ++ rest, tables, Map.put(reached, value, true))
    end
  end

  # The columns that hold a value, each by its place and its type.
  defp places(columns) do
    for {{:value, type}, index} <- Enum.with_index(columns), do: {index, type}
  end

  # The values a constructor's field holds, each by its column's place
  # after the id and its type.
  defp inside({:leaf, index, {:value, type}}), do: [{index, type}]
  defp inside({:leaf, _index, _kind}), do: []
  defp inside({:record, shapes}), do: Enum.flat_map(shapes, &inside/1)
end
