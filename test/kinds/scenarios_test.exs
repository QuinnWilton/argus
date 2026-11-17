defmodule Argus.Kinds.ScenariosTest do
  @moduledoc """
  Generated programs with a planted flaw (`Argus.Test.Scenarios`): the
  planted module is reported with the expected kind at the planted
  function, its repaired twin is not, and the noise changes neither.
  No expected finding is written here: a scenario says what it plants.

  An ordinary run checks a slice of each class's shapes, chosen by the
  run's seed (`Argus.Test.Scenarios.slice/3`): every pair of two shape
  knobs' values and every form of an API table are in each slice, and
  the slices of a few runs cover the product. `mix test --include
  scenarios_full` checks every combination.

  The knob values argus is known to get wrong are listed, each with
  its reason, in `test/kinds/scenario_exceptions.exs`, and a scenario
  one of them matches must fail. The knobs of earlier failures are in
  `test/kinds/scenario_regressions.exs` and are checked by every run.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.Test.Runs
  alias Argus.Test.Scenarios

  @moduletag :flowlog
  # `mix test --exclude scenarios` is the suite without this layer.
  @moduletag :scenarios

  exceptions = Path.expand("scenario_exceptions.exs", __DIR__)
  regressions = Path.expand("scenario_regressions.exs", __DIR__)

  @external_resource exceptions
  @external_resource regressions
  @exceptions Scenarios.read_exceptions(exceptions)
  @regressions_file regressions
  @regressions Argus.Test.Metamorphic.read_regressions(regressions)

  # How many scenarios one solve of the property answers for. A solve
  # costs most of a second whatever its size, so a run is few solves
  # of many scenarios.
  @batch 40

  test "every exception is about a scenario that is checked" do
    every = Enum.flat_map(Scenarios.classes(), &Scenarios.every/1)

    for exception <- @exceptions do
      assert Enum.any?(every ++ @regressions, &Scenarios.matches?(exception, &1)),
             "no combination of shape knobs, and no scenario of " <>
               "test/kinds/scenario_regressions.exs, is one the exception " <>
               "#{inspect(exception.name)} is about: nothing checks that it still fails"
    end
  end

  test "the scenarios earlier runs failed on" do
    @regressions
    |> Enum.chunk_every(@batch)
    |> Enum.each(&Scenarios.check!(&1, exceptions: @exceptions))
  end

  # `mix test --only toolchains`, where asdf has both toolchains: the
  # other one's compiler writes other instructions for the same source.
  @tag :toolchains
  test "every shape, compiled by the other supported toolchain" do
    toolchain = Argus.Test.Metamorphic.Relations.other_toolchain()

    for analysis <- Scenarios.analyses() do
      analysis
      |> Scenarios.classes()
      |> Enum.flat_map(&Scenarios.every/1)
      |> Scenarios.check!(exceptions: @exceptions, toolchain: toolchain)
    end
  end

  # No shrinking: a failure names each scenario that fails with its
  # knobs and its source, and a step would solve the whole batch again.
  property "a planted flaw is reported, its repair is not, and noise changes neither" do
    check all(
            scenarios <- StreamData.list_of(Scenarios.knobs(), length: @batch),
            bystanders <- StreamData.boolean(),
            max_runs: div(Runs.property_runs() + 4, 5),
            max_shrinking_steps: 0
          ) do
      case Scenarios.failing(scenarios, exceptions: @exceptions, bystanders: bystanders) do
        [] ->
          :ok

        failures ->
          if System.get_env("ARGUS_RECORD_REGRESSIONS") in ["1", "true"] do
            for {knobs, _property, _text} <- failures,
                do: Argus.Test.Metamorphic.record_regression(@regressions_file, knobs)
          end

          flunk(Enum.map_join(failures, "\n\n", fn {_knobs, _property, text} -> text end))
      end
    end
  end
end

for analysis <- Argus.Test.Scenarios.analyses() do
  defmodule Module.concat(Argus.Kinds.ScenariosTest, Macro.camelize(Atom.to_string(analysis))) do
    @moduledoc """
    The shapes of #{analysis}'s scenario classes with no noise, a
    module an analysis so that they are solved side by side: a slice
    by the run's seed, and every combination under `scenarios_full`.
    """

    use ExUnit.Case, async: true

    alias Argus.Test.Scenarios

    @moduletag :flowlog
    @moduletag :scenarios

    @external_resource Path.expand("scenario_exceptions.exs", __DIR__)
    @exceptions Scenarios.read_exceptions(Path.expand("scenario_exceptions.exs", __DIR__))
    @analysis analysis

    test "a slice of every class's shapes is reported planted, and not repaired" do
      seed = ExUnit.configuration()[:seed]

      @analysis
      |> Scenarios.slice(seed, @exceptions)
      |> Scenarios.check!(exceptions: @exceptions)
    end

    for class <- Scenarios.classes(analysis) do
      @class class
      @tag :scenarios_full
      test "#{class}: every shape is reported planted, and not repaired" do
        Scenarios.check!(Scenarios.every(@class), exceptions: @exceptions)
      end
    end
  end
end
