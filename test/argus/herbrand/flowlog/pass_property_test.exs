defmodule Herbrand.FlowLog.PassPropertyTest do
  @moduledoc """
  FlowLog, which holds neither witness columns nor preferences, solving
  generated programs that use them (`Herbrand.Test.Generate.featured/0`)
  after `Herbrand.Pass.lower/2`, held to the reference engine, which
  evaluates both from their definitions.

  What needs no engine of these programs is held in `Herbrand.PassPropertyTest`.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Test.Answers
  alias Herbrand.Test.Engines
  alias Herbrand.Test.Generate
  alias Herbrand.Test.Property

  # Each run starts an engine of its own. Ten minutes hold the default
  # runs many times over; a run count asked for (`HERBRAND_PROPERTY_RUNS`)
  # is given half a second a run on top, which a busy machine needs.
  @flowlog_timeout 600_000 +
                     500 * String.to_integer(System.get_env("HERBRAND_PROPERTY_RUNS", "0"))

  @tag :flowlog
  @tag timeout: @flowlog_timeout
  property "FlowLog gives the lowered program the rows the definition gives" do
    check all(
            %{program: program, inputs: inputs} <- Generate.featured(),
            max_runs: Property.runs(60)
          ) do
      reference = Answers.reference(program, inputs, check: false)
      flowlog = Engines.flowlog(program, inputs, timeout: 30_000)

      assert reference == flowlog,
             """
             #{Property.show(program, :featured)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """
    end
  end
end
