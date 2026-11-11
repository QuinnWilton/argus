defmodule Herbrand.Test.SouffleFixtures do
  @moduledoc """
  The fixtures that hold Herbrand to Soufflé: rules in Soufflé's
  dialect, facts, and the rows Soufflé 2.5 answered for them, saved.

    * `porting/` — one group of rules for each difference the porting
      table names (`docs/herbrand/porting-from-souffle.md`), spelled in
      Herbrand by `Herbrand.Test.PortingRules`;
    * `values_spike/` — union values and lists in the shapes the Nx
      tensor package writes them, spelled in Herbrand by
      `Herbrand.Test.SpikeRules`, with nine random inputs in an archive.

  An engine's answer is compared as Soufflé writes rows: each row a
  line of its values joined by tabs.
  """

  alias Herbrand.IR
  alias Herbrand.Reference

  @fixtures Path.expand("../fixtures", __DIR__)

  # Where the same text counts bytes there and characters here: the rows
  # of text that is not ASCII are Herbrand's own, and are pinned by the
  # porting test.
  @by_character ~w[length slice]

  @doc "The directory of a fixture."
  @spec dir(:porting | :values_spike) :: Path.t()
  def dir(fixture), do: Path.join(@fixtures, Atom.to_string(fixture))

  @doc "The porting fixture's facts directory."
  @spec porting_facts() :: Path.t()
  def porting_facts, do: Path.join(dir(:porting), "in")

  @doc """
  The rows of every input the program reads, from a directory of facts,
  typed. A field is the bytes between two tabs, as Soufflé reads it.
  """
  @spec inputs(IR.Program.t(), Path.t()) :: Reference.rows()
  def inputs(%IR.Program{} = program, facts) do
    manifest = Herbrand.Program.manifest!(program)

    Map.new(manifest.inputs, fn %{name: name, file: file, columns: columns} ->
      rows =
        for line <- facts |> Path.join(file) |> File.read!() |> String.split("\n"),
            line != "",
            do: Herbrand.FlowLog.typed(String.split(line, "\t"), columns)

      {name, rows}
    end)
  end

  @doc "The rows Soufflé wrote into a directory: each `.csv` output's lines, sorted."
  @spec saved(Path.t()) :: %{String.t() => [String.t()]}
  def saved(dir) do
    for file <- Path.wildcard(Path.join(dir, "*.csv")), into: %{} do
      {Path.basename(file, ".csv"), file |> File.read!() |> lines()}
    end
  end

  defp lines(text), do: text |> String.split("\n") |> Enum.drop(-1) |> Enum.sort()

  @doc "An engine's rows as Soufflé writes them."
  @spec written({:ok, Reference.rows()}) :: %{String.t() => [String.t()]}
  def written({:ok, rows}) do
    Map.new(rows, fn {name, rows} ->
      {name, rows |> Enum.map(&Enum.map_join(&1, "\t", fn v -> to_string(v) end)) |> Enum.sort()}
    end)
  end

  @doc "The rows Soufflé answered for the porting fixture."
  @spec porting_saved() :: %{String.t() => [String.t()]}
  def porting_saved, do: saved(Path.join(dir(:porting), "souffle"))

  @doc """
  Where an engine's answer for the porting rules is not Soufflé's: each
  relation that differs, with the rows only Soufflé has and the rows
  only the engine has.
  """
  @spec porting_differences({:ok, Reference.rows()}) :: [{String.t(), [String.t()], [String.t()]}]
  def porting_differences(answer) do
    answer = written(answer)

    for {name, rows} <- porting_saved(),
        expected = if(name in @by_character, do: Enum.filter(rows, &ascii?/1), else: rows),
        ours = Map.get(answer, name, []),
        ours = if(name in @by_character, do: Enum.filter(ours, &ascii?/1), else: ours),
        expected != ours do
      {name, expected -- ours, ours -- expected}
    end
  end

  defp ascii?(line), do: line == for(<<byte <- line>>, byte < 128, into: "", do: <<byte>>)

  @doc "The inputs of the values fixture, by number."
  @spec spike_inputs() :: Range.t()
  def spike_inputs, do: 1..9

  @doc """
  Unpacks the values fixture's archive into `dir`: `in<n>` holds the
  facts of input `n`, and `souffle<n>` the rows Soufflé answered.
  """
  @spec extract_spike!(Path.t()) :: :ok
  def extract_spike!(dir) do
    File.mkdir_p!(dir)

    :ok =
      :erl_tar.extract(String.to_charlist(Path.join(dir(:values_spike), "spike.tar.gz")), [
        :compressed,
        {:cwd, String.to_charlist(dir)}
      ])
  end

  @doc """
  Where an engine's answer for the values rules on input `n` is not
  Soufflé's: each relation that differs, with how many rows each has
  and some of those only Soufflé has.
  """
  @spec spike_differences(Path.t(), pos_integer(), {:ok, Reference.rows()}) :: [tuple()]
  def spike_differences(dir, n, answer) do
    answer = written(answer)

    for {name, rows} <- saved(Path.join(dir, "souffle#{n}")), rows != Map.get(answer, name) do
      {name, length(rows), length(Map.get(answer, name, [])),
       Enum.take(rows -- Map.get(answer, name, []), 3)}
    end
  end
end
