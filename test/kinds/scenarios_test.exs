defmodule Argus.Kinds.ScenariosTest do
  @moduledoc """
  Generated programs with a planted flaw (`Argus.Test.Scenarios`): the
  planted module is reported with the expected kind at the planted
  function, its repaired twin is not, and the noise changes neither.
  No expected finding is written here: a scenario says what it plants.

  The knob values argus is known to get wrong are listed, each with
  its reason, in `test/kinds/scenario_exceptions.exs`, and a scenario
  one of them matches must fail. The knobs of earlier failures, and one
  scenario for each exception, are in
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

  # How many scenarios one solve answers for.
  @batch 8

  # Every combination of every class's shape knobs, with no noise.
  @every Enum.flat_map(Scenarios.classes(), &Scenarios.every/1)

  test "every exception is about a scenario that is checked" do
    for exception <- @exceptions do
      assert Enum.any?(@every ++ @regressions, &Scenarios.matches?(exception, &1)),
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

  for class <- Scenarios.classes() do
    @class class
    test "#{class}: every shape is reported planted, and not repaired" do
      Scenarios.check!(Scenarios.every(@class), exceptions: @exceptions)
    end
  end

  # `mix test --only toolchains`, where asdf has both toolchains: the
  # other one's compiler writes other instructions for the same source.
  @tag :toolchains
  test "every shape, compiled by the other supported toolchain" do
    toolchain = Argus.Test.Metamorphic.Relations.other_toolchain()

    for class <- Scenarios.classes() do
      Scenarios.check!(Scenarios.every(class), exceptions: @exceptions, toolchain: toolchain)
    end
  end

  property "a planted flaw is reported, its repair is not, and noise changes neither" do
    check all(
            scenarios <- StreamData.list_of(Scenarios.knobs(), length: @batch),
            bystanders <- StreamData.boolean(),
            max_runs: Runs.property_runs(),
            max_shrinking_steps: Runs.shrinking_steps()
          ) do
      try do
        Scenarios.check!(scenarios, exceptions: @exceptions, bystanders: bystanders)
      rescue
        error in ExUnit.AssertionError ->
          if System.get_env("ARGUS_RECORD_REGRESSIONS") in ["1", "true"],
            do: Process.put(:failing_scenarios, scenarios)

          reraise error, __STACKTRACE__
      end
    end
  after
    for knobs <- Process.get(:failing_scenarios, []) do
      Argus.Test.Metamorphic.record_regression(@regressions_file, knobs)
    end
  end
end
