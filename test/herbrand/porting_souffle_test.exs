defmodule Herbrand.PortingSouffleTest do
  @moduledoc """
  The porting table held to Soufflé (`docs/herbrand/porting-from-souffle.md`).

  `fixtures/porting/porting.dl` is rules in Soufflé's dialect, one group
  for each difference the table names, and `fixtures/porting/souffle/`
  the rows Soufflé 2.5 answers for the facts in `fixtures/porting/in/`.
  `Herbrand.Test.PortingRules` spells each relation as the table says
  keeps Soufflé's meaning, and the reference engine and FlowLog answer
  Soufflé's rows for it. Where the Soufflé text carried over word for
  word means something else, a relation `..._as_written` does that, and
  a test pins the rows that differ.

  Where `souffle` is installed, Soufflé is run again over the same
  facts and held to the saved rows (`@tag :souffle`).
  """

  use ExUnit.Case, async: true

  alias Herbrand.Test.Answers
  alias Herbrand.Test.Engines
  alias Herbrand.Test.PortingRules

  @fixtures Path.expand("fixtures/porting", __DIR__)
  @facts Path.join(@fixtures, "in")

  # Where the same text counts bytes there and characters here: the rows
  # of text that is not ASCII are Herbrand's own, and are pinned below.
  @by_character ~w[length slice]

  @moduletag :tmp_dir

  setup_all do
    program = Herbrand.Link.link!(PortingRules)
    %{program: program, inputs: Engines.inputs(program, @facts)}
  end

  defp saved do
    for file <- Path.wildcard(Path.join([@fixtures, "souffle", "*.csv"])), into: %{} do
      {Path.basename(file, ".csv"), file |> File.read!() |> lines()}
    end
  end

  defp lines(text), do: text |> String.split("\n") |> Enum.drop(-1) |> Enum.sort()

  # An engine's rows as Soufflé writes them.
  defp written({:ok, rows}) do
    Map.new(rows, fn {name, rows} ->
      {name, rows |> Enum.map(&Enum.map_join(&1, "\t", fn v -> to_string(v) end)) |> Enum.sort()}
    end)
  end

  defp ascii?(line), do: line == for(<<byte <- line>>, byte < 128, into: "", do: <<byte>>)

  defp differences(answer) do
    for {name, rows} <- saved(),
        expected = if(name in @by_character, do: Enum.filter(rows, &ascii?/1), else: rows),
        ours = Map.get(answer, name, []),
        ours = if(name in @by_character, do: Enum.filter(ours, &ascii?/1), else: ours),
        expected != ours do
      {name, expected -- ours, ours -- expected}
    end
  end

  test "the reference engine answers Soufflé's rows for the rules as the table spells them",
       %{program: program, inputs: inputs} do
    assert differences(written(Answers.reference(program, inputs))) == []
  end

  @tag :flowlog
  test "FlowLog answers Soufflé's rows for the rules as the table spells them",
       %{program: program} do
    assert differences(written(Engines.flowlog_facts(program, @facts))) == []
  end

  test "the same text means something else, row by row", %{program: program, inputs: inputs} do
    {:ok, ours} = Answers.reference(program, inputs)
    theirs = saved()

    # A count over `_` is of rows there and of what the body names here.
    assert theirs["count_rows"] == ["a\t3", "b\t1", "c\t2"]
    assert ours["count_rows_as_written"] == [["a", 1], ["b", 1], ["c", 1]]

    # So is a sum: 5 is the value of two rows.
    assert theirs["sum_rows"] == ["29"]
    assert ours["sum_rows_as_written"] == [[24]]

    # Bytes there, characters here.
    assert "héllo\t6" in theirs["length"]
    assert ["héllo", 5] in ours["length"]
    assert "héllo\té" in theirs["slice"]
    assert ["héllo", "él"] in ours["slice"]

    # A slice from past the end is `""` there and nothing here.
    assert "x\t" in theirs["past"]
    refute Enum.any?(ours["past_as_written"], &match?(["x", _], &1))
    assert ours["past_as_written"] -- ours["past"] == []

    # A shift past 32 bits: a 64-bit number there, a count read modulo
    # 32 here.
    assert theirs["wide"] == ["1099511627776"]
    assert ours["wide_as_written"] == [[256]]

    # One row for each key, where subsumption leaves every row that no
    # row of its key is later than.
    assert ours["chain_by_lattice"] == ours["chain"]
    assert length(theirs["best"]) == 6
    assert ours["best_by_lattice"] == [["a", 9, "x"], ["b", 5, "x"], ["c", 7, "x"]]
  end

  @tag :souffle
  test "Soufflé answers the saved rows", %{tmp_dir: tmp} do
    {_output, 0} =
      System.cmd("souffle", ["-F", @facts, "-D", tmp, Path.join(@fixtures, "porting.dl")],
        stderr_to_stdout: true
      )

    again =
      for file <- Path.wildcard(Path.join(tmp, "*.csv")), into: %{} do
        {Path.basename(file, ".csv"), file |> File.read!() |> lines()}
      end

    assert again == saved()
  end
end
