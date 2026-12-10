defmodule Argus.Test.Facts do
  @moduledoc """
  Fact rows a test writes by hand, as extraction writes them.

  A column of a union type takes the value (`{:param, 0}`, `{:self}`),
  and a function's column the function's ID (`"M:f/1"`). Each is written
  as its id with the row of its constructor's given relation beside it
  (`Argus.Values.encode/3`), so that a program solved over the directory
  reads what it reads over extracted facts. A number's column takes the
  integer, as a producer hands it, or its digits, as a `.facts` file
  holds it, and every other column is text.

  Rows a test took from an extraction hold ids already
  (`Argus.Pipeline.extract/2`), and a test may add rows of its own to
  them: `encode/1` leaves a row whose valued columns all hold ids as it
  is, with the given rows the facts came with, and `decode/1` is the other
  way, an extraction's rows with every id read back.
  """

  @doc """
  An extraction's rows as a test reads them: every relation's rows by
  position, a function as its ID and any other value as the value, and
  no given relation (`Argus.Values.decode/2`).
  """
  @spec decode(%{atom() => [[String.t()]]}) :: %{atom() => [list()]}
  def decode(facts) when is_map(facts), do: Argus.Values.decode(facts, Argus.Values.declared())

  @doc """
  `facts` as a fact file holds them: each hand-written row's values and
  functions as ids, with their given rows put among those the facts
  already hold. A row that holds ids already is left as it is.
  """
  @spec encode(%{atom() => [list()]}) :: %{atom() => [[String.t()]]}
  def encode(facts) when is_map(facts) do
    declared = Argus.Values.declared()

    # A relation a stage publishes is written by hand too, where a test
    # stands in for the stage.
    staged =
      for stage <- Argus.Staged.stages(),
          relation <- Argus.Staged.relations(stage),
          {:ok, fields} = Argus.Staged.columns(relation),
          into: %{} do
        {String.to_atom(relation),
         Enum.map(fields, fn
           {name, :func_id} -> {name, {:value, :func_id}}
           field -> field
         end)}
      end

    declared = %{declared | columns: Map.merge(staged, declared.columns)}

    {held, handed} =
      Enum.reduce(facts, {%{}, %{}}, fn {relation, rows}, {held, handed} ->
        case Map.get(declared.columns, relation) do
          nil ->
            {Map.put(held, relation, rows), handed}

          fields ->
            valued = for {{_name, {:value, _type}}, at} <- Enum.with_index(fields), do: at
            {ids, values} = Enum.split_with(rows, &ids?(&1, valued))
            values = Enum.map(values, &numbers(&1, fields, :integer))
            {Map.put(held, relation, ids), Map.put(handed, relation, values)}
        end
      end)

    held = Map.new(held, fn {relation, rows} -> {relation, spelled(relation, rows, declared)} end)

    handed
    |> Argus.Values.encode(declared)
    |> Enum.reduce(held, fn {relation, rows}, facts ->
      Map.update(facts, relation, rows, &Enum.uniq(rows ++ &1))
    end)
  end

  defp ids?(row, valued), do: Enum.all?(valued, &id?(Enum.at(row, &1)))

  # A row written as it is holds a number's digits, as a file does.
  defp spelled(relation, rows, declared) do
    case Map.get(declared.columns, relation) || Map.get(Argus.Schema.numeric(), relation) do
      nil -> rows
      fields -> Enum.map(rows, &numbers(&1, fields, :text))
    end
  end

  # Each number's cell of a row as the integer `Argus.Values.encode/2`
  # takes, or as the digits a file holds.
  defp numbers(row, fields, as) when length(row) == length(fields) do
    Enum.zip_with(row, fields, fn
      cell, {_name, kind} when kind in [:number, :int64, :label] -> number(cell, as)
      cell, _field -> cell
    end)
  end

  defp numbers(row, _fields, _as), do: row

  defp number(cell, :integer) when is_binary(cell) do
    case Integer.parse(cell) do
      {integer, ""} -> integer
      _other -> cell
    end
  end

  defp number(cell, :text) when is_integer(cell), do: Integer.to_string(cell)
  defp number(cell, _as), do: cell

  defp id?(<<digit, rest::binary>>) when digit in ?0..?9, do: rest == "" or id?(rest)
  defp id?(_other), do: false

  @doc """
  Writes `facts` (`%{relation => rows}`, a relation an atom or a
  string) into `dir`: each relation's file, replaced, and the rows of
  the values they hold added to each constructor's given file, a row
  once. A given relation no row needed has an empty file, since a
  program that reads it finds it missing otherwise. Answers `dir`.
  """
  @spec write!(Path.t(), %{optional(atom() | String.t()) => [list()]}) :: Path.t()
  def write!(dir, facts) when is_map(facts) do
    File.mkdir_p!(dir)
    given = MapSet.new(Argus.Values.given(Argus.Schema.types()), & &1.name)
    facts = Map.new(facts, fn {relation, rows} -> {atom(relation), rows} end)
    written = encode(facts)

    for relation <- Enum.uniq(Map.keys(written) ++ MapSet.to_list(given)) do
      path = Path.join(dir, "#{relation}.facts")
      rows = Map.get(written, relation, [])

      rows =
        if MapSet.member?(given, relation),
          do: Enum.uniq(read(path) ++ rows),
          else: rows

      File.write!(path, Argus.Tsv.encode(rows))
    end

    :ok = Argus.Facts.Format.mark(dir)
    dir
  end

  defp read(path) do
    case File.read(path) do
      {:ok, content} -> Argus.Tsv.decode(content)
      {:error, :enoent} -> []
    end
  end

  defp atom(relation) when is_atom(relation), do: relation
  defp atom(relation) when is_binary(relation), do: String.to_atom(relation)
end
