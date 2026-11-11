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

  @typedoc """
  What `compare/3` found: the relations both directories hold, compared,
  by name; the ones of them that differ; and the relations only one
  directory holds a file for, the first's and the second's, each with
  its rows.
  """
  @type t :: %{
          compared: [String.t()],
          differing: [difference()],
          one_sided: {[{String.t(), non_neg_integer()}], [{String.t(), non_neg_integer()}]}
        }

  @shown 5

  @doc """
  Compares the relations of `left` and `right`: every relation both
  hold a file for, or those of them `only:` names. `shown:` is how many
  rows of each side's own a difference carries (default #{@shown}).

  A relation only one directory holds a file for is not compared: it is
  named apart, with its rows (`one_sided`). A change that writes new
  relations then reads as that, and not as rows that moved; `lost/1`
  says which of the first directory's are gone with rows in them.

  Returns `{:error, reason}` when a directory cannot be listed, a file
  cannot be read, or `only:` names a relation neither directory holds.
  """
  @spec compare(Path.t(), Path.t(), only: [String.t()], shown: non_neg_integer()) ::
          {:ok, t()} | {:error, term()}
  def compare(left, right, opts \\ []) do
    shown = Keyword.get(opts, :shown, @shown)

    with {:ok, in_left} <- relations(left),
         {:ok, in_right} <- relations(right),
         {:ok, names} <- selected(in_left, in_right, Keyword.get(opts, :only, [])),
         {both, only_left} = Enum.split_with(names -- (in_right -- in_left), &(&1 in in_right)),
         only_right = Enum.filter(names, &(&1 not in in_left)),
         {:ok, left_rows} <- counted(left, only_left),
         {:ok, right_rows} <- counted(right, only_right) do
      both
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
        {:ok, differing} ->
          {:ok,
           %{
             compared: both,
             differing: Enum.reverse(differing),
             one_sided: {left_rows, right_rows}
           }}

        {:error, _} = error ->
          error
      end
    end
  end

  @doc """
  The relations with rows that only the first directory holds: what a
  change that must not move a row has lost.
  """
  @spec lost(t()) :: [String.t()]
  def lost(%{one_sided: {left, _right}}), do: for({name, rows} <- left, rows > 0, do: name)

  defp counted(dir, names) do
    Enum.reduce_while(names, {:ok, []}, fn name, {:ok, counted} ->
      case read(dir, name) do
        {:ok, bytes} -> {:cont, {:ok, [{name, MapSet.size(rows(bytes))} | counted]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, counted} -> {:ok, Enum.reverse(counted)}
      error -> error
    end
  end

  @doc """
  The lines a comparison is reported in: a summary, the relations only
  one directory holds, then each differing relation.
  """
  @spec render(t(), Path.t(), Path.t()) :: [String.t()]
  def render(%{compared: compared, differing: differing} = result, left, right) do
    summary =
      case differing do
        [] ->
          "#{length(compared)} relations compared: no row differs"

        differing ->
          "#{length(compared)} relations compared: #{length(differing)} differ " <>
            "(#{Enum.map_join(differing, ", ", & &1.relation)})"
      end

    {only_left, only_right} = Map.get(result, :one_sided, {[], []})

    [summary] ++
      render_one_sided(only_left, left) ++
      render_one_sided(only_right, right) ++
      Enum.flat_map(differing, &render_difference(&1, left, right))
  end

  defp render_one_sided([], _dir), do: []

  defp render_one_sided(relations, dir) do
    listed = Enum.map_join(relations, ", ", fn {name, rows} -> "#{name} (#{rows} rows)" end)
    ["#{length(relations)} relation(s) only in #{dir}, not compared: #{listed}"]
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
