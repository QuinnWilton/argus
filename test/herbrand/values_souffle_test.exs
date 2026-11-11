defmodule Herbrand.ValuesSouffleTest do
  @moduledoc """
  Union values and lists held to Soufflé, which holds them natively.

  `fixtures/values_spike/spike.dl` is three groups of rules in the
  shapes the Nx tensor package writes them, in Soufflé's dialect, and
  `Herbrand.Test.SpikeRules` is the same rules as a rule module.
  The fixture's archive holds nine random inputs and the rows Soufflé
  2.5 answers for each. The reference engine on the module as written,
  and FlowLog on the module lowered (`Herbrand.Pass.Constructors`),
  answer the same rows on every input.

  Where `souffle` is installed, Soufflé is run again over the same
  inputs and held to the saved rows (`@tag :souffle`).
  """

  use ExUnit.Case, async: true

  alias Herbrand.Test.Answers
  alias Herbrand.Test.Engines
  alias Herbrand.Test.SpikeRules, as: Rules

  @fixtures Path.expand("fixtures/values_spike", __DIR__)
  @inputs 1..9

  @moduletag :tmp_dir

  setup_all do
    dir = Path.join(System.tmp_dir!(), "herbrand-spike-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    :ok =
      :erl_tar.extract(String.to_charlist(Path.join(@fixtures, "spike.tar.gz")), [
        :compressed,
        {:cwd, String.to_charlist(dir)}
      ])

    %{fixture: dir, program: Herbrand.Link.link!(Rules)}
  end

  # Soufflé's rows of one input: each output's, as it wrote them, sorted.
  defp saved(dir, n) do
    for file <- Path.wildcard(Path.join([dir, "souffle#{n}", "*.csv"])), into: %{} do
      {Path.basename(file, ".csv"), file |> File.read!() |> lines()}
    end
  end

  defp lines(text), do: text |> String.split("\n", trim: true) |> Enum.sort()

  # An engine's rows as Soufflé writes them.
  defp written({:ok, rows}) do
    Map.new(rows, fn {name, rows} ->
      {name, rows |> Enum.map(&Enum.map_join(&1, "\t", fn v -> to_string(v) end)) |> Enum.sort()}
    end)
  end

  defp differences(saved, answer) do
    for {name, rows} <- saved, rows != Map.get(answer, name) do
      {name, length(rows), length(Map.get(answer, name, [])),
       Enum.take(rows -- Map.get(answer, name, []), 3)}
    end
  end

  for n <- @inputs do
    test "the reference engine answers Soufflé's rows as the rules are written, on input #{n}",
         %{fixture: dir, program: program} do
      n = unquote(n)
      inputs = Engines.inputs(program, Path.join(dir, "in#{n}"))
      answer = written(Answers.reference(program, inputs))
      assert differences(saved(dir, n), answer) == []
    end

    @tag :flowlog
    test "FlowLog answers Soufflé's rows for the lowered rules, on input #{n}",
         %{fixture: dir, program: program} do
      n = unquote(n)
      answer = written(Engines.flowlog_facts(program, Path.join(dir, "in#{n}")))
      assert differences(saved(dir, n), answer) == []
    end
  end

  @tag :souffle
  test "Soufflé answers the saved rows", %{fixture: dir, tmp_dir: tmp} do
    for n <- @inputs do
      out = Path.join(tmp, "souffle#{n}")
      File.mkdir_p!(out)

      {_output, 0} =
        System.cmd(
          "souffle",
          ["-F", Path.join(dir, "in#{n}"), "-D", out, Path.join(@fixtures, "spike.dl")],
          stderr_to_stdout: true
        )

      again =
        for file <- Path.wildcard(Path.join(out, "*.csv")), into: %{} do
          {Path.basename(file, ".csv"), file |> File.read!() |> lines()}
        end

      assert again == saved(dir, n), "Soufflé's rows differ from the saved ones on input #{n}"
    end
  end
end
