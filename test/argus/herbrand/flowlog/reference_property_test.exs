defmodule Herbrand.FlowLog.ReferencePropertyTest do
  @moduledoc """
  The reference engine held to FlowLog's generic engine on generated
  programs (`Herbrand.Test.Generate`), which read lattice values in their
  own recursion in the ways the checker allows: no program the checker
  accepts sets the engines apart.

  What needs no engine of these programs is held in `Herbrand.ReferencePropertyTest`.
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
  property "the reference engine equals FlowLog's generic engine" do
    check all(
            %{program: program, inputs: inputs} <- Generate.program(),
            max_runs: Property.runs(60)
          ) do
      reference = Answers.reference(program, inputs, check: false)
      flowlog = Engines.flowlog(program, inputs, timeout: 30_000)

      assert reference == flowlog,
             """
             #{Property.show(program, :plain)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """
    end
  end
end
