defmodule Herbrand.FlowLog.ValuesPropertyTest do
  @moduledoc """
  FlowLog solving generated programs of union values and lists
  (`Herbrand.Test.GenerateValues`) after `Herbrand.Pass.Constructors`,
  given its inputs as ids and constructor rows and its ids read back,
  held to the reference engine, which evaluates values from their
  definition; and the same with ids of a few bits in a program lowered
  to take its given values as checked, where an answer is the
  definition's or a collision.

  What needs no engine of these programs is held in `Herbrand.ValuesPropertyTest`.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Test.Answers
  alias Herbrand.Test.Engines
  alias Herbrand.Test.GenerateValues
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
            %{program: program, inputs: inputs} <- GenerateValues.program(),
            max_runs: Property.runs(60)
          ) do
      reference = Answers.reference(program, inputs, check: false)
      flowlog = Engines.flowlog(program, inputs, timeout: 30_000)

      assert reference == flowlog,
             """
             #{Property.show(program, :values)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """
    end
  end

  # Ids of a few bits, so that values share them all the time, in a
  # program lowered to take its given values as checked
  # (`t:Herbrand.Values.given_option/0`): the encoding answers for the
  # given values and the engine for the ones it builds, and between
  # them no rows are answered that the definition does not give.
  @tag :flowlog
  @tag timeout: @flowlog_timeout
  property "FlowLog answers a checked program's rows or a collision, and never other rows" do
    check all(
            %{program: program, inputs: inputs} <- GenerateValues.program(),
            bits <- StreamData.member_of([2, 5, 64]),
            max_runs: Property.runs(40)
          ) do
      reference = Answers.reference(program, inputs, check: false)

      flowlog =
        Engines.flowlog(program, inputs, timeout: 30_000, values: [given: :checked, bits: bits])

      assert flowlog == reference or (bits < 64 and match?({:collision, _type}, flowlog)),
             """
             bits: #{bits}
             #{Property.show(program, :values)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """
    end
  end
end
