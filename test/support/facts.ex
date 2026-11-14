defmodule Argus.Test.Facts do
  @moduledoc """
  Fact rows a test writes by hand, as extraction writes them.

  A column of a union type takes the value (`{:param, "0"}`, `{:self}`),
  and is written as its id with the row of its constructor's given
  relation beside it (`Argus.Values.encode/3`), so that a program
  solved over the directory reads what it reads over extracted facts.
  Every other column is text, as in a `.facts` file.
  """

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
    declared = Argus.Values.declared()
    given = MapSet.new(Argus.Values.given(Argus.Schema.types()), & &1.name)
    facts = Map.new(facts, fn {relation, rows} -> {atom(relation), rows} end)
    written = Argus.Values.encode(facts, declared)

    for relation <- Enum.uniq(Map.keys(written) ++ MapSet.to_list(given)) do
      path = Path.join(dir, "#{relation}.facts")
      rows = Map.get(written, relation, [])

      rows =
        if MapSet.member?(given, relation),
          do: Enum.uniq(read(path) ++ rows),
          else: rows

      File.write!(path, Argus.Tsv.encode(rows))
    end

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
