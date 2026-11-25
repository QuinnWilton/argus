defmodule Argus.Graph.StoreModelTest do
  @moduledoc """
  The store and the manifest against a model (`Argus.Test.StoreModel`):
  after any sequence of edits, removals, runs with and without the
  manifest, collections, a store removed under its manifest, a killed
  session and a rule module compiled again, argus answers as it does
  from scratch over the program as it then stands; and a module added
  beside the program or taken away builds again no findings of a solve
  that answers the rows it answered.

  Each run has a store and a manifest of its own under the system's
  temporary directory, removed with the run; the suite's store is
  never read.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.Test.Runs
  alias Argus.Test.StoreModel

  @moduletag :flowlog
  @moduletag timeout: :infinity

  property "after any sequence of commands the store answers as argus from scratch" do
    dir = Argus.Test.Files.tmp_dir!("argus_store_model")

    check all(
            commands <- StoreModel.commands(),
            # A run is a dozen commands and some five solves from scratch:
            # half the runs a one-solve property is given. Every run
            # meets a module rewritten between two askings, so the count
            # buys the commands drawn freely, not that.
            max_runs: div(Runs.property_runs() + 1, 2),
            max_shrinking_steps: Runs.shrinking_steps(),
            # A sequence of the first sizes draws a command or two.
            initial_size: 12
          ) do
      root = Path.join(dir, "run-#{System.unique_integer([:positive])}")

      case StoreModel.run(commands, root) do
        {:ok, stats} ->
          send(self(), {:compared, stats.checks, length(commands)})

        {:error, step, command, detail} ->
          flunk(
            "after command #{step}, #{inspect(command, limit: :infinity)}, the system and " <>
              "the model differ: #{inspect(detail, limit: 60, pretty: true)}\n" <>
              "commands: #{inspect(commands, limit: :infinity)}"
          )
      end
    end

    # A run that compared nothing held nothing.
    {checks, commands} = compared(0, 0)

    assert checks >= Runs.property_runs(),
           "#{commands} commands made #{checks} comparisons with the model"

    if System.get_env("ARGUS_TEST_TIMINGS"),
      do: IO.puts("store model: #{commands} commands, #{checks} comparisons")
  end

  defp compared(checks, commands) do
    receive do
      {:compared, more, count} -> compared(checks + more, commands + count)
    after
      0 -> {checks, commands}
    end
  end
end
