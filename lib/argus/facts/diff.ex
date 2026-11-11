defmodule Argus.Facts.Diff do
  @moduledoc """
  Two facts directories compared relation by relation, each relation as a
  set of rows.

  A facts directory holds one `<relation>.facts` file per relation, one
  row a line (`Argus.Tsv`). Row order and repeated rows are not part of a
  relation's meaning (an engine reads a set), so neither is compared. A
  relation one directory has no file for is the empty relation there: a
  directory written without the relations nothing reads still equals one
  that holds them empty.

  This is the gate of a change that moves who writes a relation, or how,
  and must not move a row: `mix argus.facts diff A B`.
  """

  @typedoc """
  One relation whose rows differ: how many rows each side holds, how many
  only one side holds, and the first of those in row order, unescaped.
  """
  @type difference :: %{
          relation: String.t(),
          rows: {non_neg_integer(), non_neg_integer()},
          only: {non_neg_integer(), non_neg_integer()},
          first: {[[String.t()]], [[String.t()]]}
        }

  @typedoc "What `compare/3` found: the relations compared and the ones that differ, by name."
  @type t :: %{compared: [String.t()], differing: [difference()]}

  @shown 5

  @doc """
  Compares the relations of `left` and `right`: every relation either
  holds a file for, or those `only:` names. `shown:` is how many rows
  of each side's own a difference carries (default #{@shown}).

  Returns `{:error, reason}` when a directory cannot be listed, a file
  cannot be read, or `only:` names a relation neither directory holds.
  """
  @spec compare(Path.t(), Path.t(), only: [String.t()], shown: non_neg_integer()) ::
          {:ok, t()} | {:error, term()}
  def compare(left, right, opts \\ []) do
    shown = Keyword.get(opts, :shown, @shown)

    with {:ok, in_left} <- relations(left),
         {:ok, in_right} <- relations(right),
         {:ok, names} <- selected(in_left, in_right, Keyword.get(opts, :only, [])) do
      names
      |> Task.async_stream(&relation(&1, left, right, shown),
        ordered: true,
        timeout: :infinity,
        max_concurrency: min(System.schedulers_online(), 4)
      )
      |> Enum.reduce_while({:ok, []}, fn
        {:ok, :same}, {:ok, differing} -> {:cont, {:ok, differing}}
        {:ok, %{} = difference}, {:ok, differing} -> {:cont, {:ok, [difference | differing]}}
        {:ok, {:error, _} = error}, _acc -> {:halt, error}
      end)
      |> case do
        {:ok, differing} -> {:ok, %{compared: names, differing: Enum.reverse(differing)}}
        {:error, _} = error -> error
      end
    end
  end

  @doc "The lines a comparison is reported in: a summary, then each differing relation."
  @spec render(t(), Path.t(), Path.t()) :: [String.t()]
  def render(%{compared: compared, differing: []}, _left, _right) do
    ["#{length(compared)} relations compared: no row differs"]
  end

  def render(%{compared: compared, differing: differing}, left, right) do
    summary =
      "#{length(compared)} relations compared: #{length(differing)} differ " <>
        "(#{Enum.map_join(differing, ", ", & &1.relation)})"

    [summary | Enum.flat_map(differing, &render_difference(&1, left, right))]
  end

  defp render_difference(difference, left, right) do
    %{relation: name, rows: {a, b}, only: {only_a, only_b}, first: {first_a, first_b}} =
      difference

    ["#{name}: #{a} rows in #{left}, #{b} in #{right}"] ++
      render_side(only_a, first_a, left) ++ render_side(only_b, first_b, right)
  end

  defp render_side(0, _first, _dir), do: []

  defp render_side(count, first, dir) do
    more = if count > length(first), do: ["    ..."], else: []
    ["  #{count} only in #{dir}:"] ++ Enum.map(first, &("    " <> inspect(&1))) ++ more
  end

  defp relations(dir) do
    case File.ls(dir) do
      {:ok, files} ->
        {:ok, for(file <- files, Path.extname(file) == ".facts", do: Path.rootname(file))}

      {:error, reason} ->
        {:error, {:not_a_facts_directory, dir, reason}}
    end
  end

  defp selected(in_left, in_right, []), do: {:ok, Enum.sort(Enum.uniq(in_left ++ in_right))}

  defp selected(in_left, in_right, only) do
    held = MapSet.new(in_left ++ in_right)

    case Enum.reject(only, &MapSet.member?(held, &1)) do
      [] -> {:ok, only |> Enum.uniq() |> Enum.sort()}
      unknown -> {:error, {:no_such_relation, unknown}}
    end
  end

  defp relation(name, left, right, shown) do
    with {:ok, a} <- read(left, name),
         {:ok, b} <- read(right, name) do
      # Equal bytes are equal sets, and most relations of an unchanged
      # tree are equal bytes: only the rest are split into rows.
      if a == b, do: :same, else: rows_differ(name, a, b, shown)
    end
  end

  defp rows_differ(name, a, b, shown) do
    rows_a = rows(a)
    rows_b = rows(b)
    only_a = MapSet.difference(rows_a, rows_b)
    only_b = MapSet.difference(rows_b, rows_a)

    if MapSet.size(only_a) == 0 and MapSet.size(only_b) == 0 do
      :same
    else
      %{
        relation: name,
        rows: {MapSet.size(rows_a), MapSet.size(rows_b)},
        only: {MapSet.size(only_a), MapSet.size(only_b)},
        first: {first(only_a, shown), first(only_b, shown)}
      }
    end
  end

  defp first(lines, shown) do
    lines
    |> Enum.sort()
    |> Enum.take(shown)
    |> Enum.map(fn line -> line |> String.split("\t") |> Enum.map(&Argus.Tsv.unescape/1) end)
  end

  defp rows(bytes), do: bytes |> String.split("\n", trim: true) |> MapSet.new()

  defp read(dir, name) do
    path = Path.join(dir, name <> ".facts")

    case File.read(path) do
      {:ok, bytes} -> {:ok, bytes}
      {:error, :enoent} -> {:ok, ""}
      {:error, reason} -> {:error, {:read_failed, path, reason}}
    end
  end
end
