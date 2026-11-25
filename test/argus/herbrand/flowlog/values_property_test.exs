defmodule Herbrand.FlowLog.ValuesPropertyTest do
  @moduledoc """
  FlowLog solving generated programs of union values and lists
  (`Herbrand.Test.GenerateValues`) after `Herbrand.Pass.Constructors`,
  given its inputs as ids and constructor rows and its ids read back,
  held to the reference engine, which evaluates values from their
  definition; and the same with ids of a few bits, where an answer is
  the definition's or a collision: in a program lowered to take its
  given values as checked, and in programs that only compare the values
  they are given with terms they write, checked or not.

  What needs no engine of these programs is held in `Herbrand.ValuesPropertyTest`.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Link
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

      # A stop the engine could not check for a collision (its collision
      # output withheld) is the reference's stop, marked provisional.
      assert flowlog in [reference, {:provisional, reference}],
             """
             #{Property.show(program, :values)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """
    end
  end

  # The case the property above was first failed by (seed 833996),
  # shrunk to its one rule: at five bits the list the rule negates has
  # the id of the list the input gives, and the lowered program read
  # the given row as the negated one.
  defmodule Negates do
    @moduledoc false
    use Herbrand.Rules

    type names :: list(symbol)
    type rec :: record(c0: number, c1: names)
    type recs :: list(rec)

    input in_l(c0: symbol, c1: names, c2: recs)
    input in_s(c0: symbol)

    relation r(c0: symbol)
    output r

    rule r(x) do
      in_s(x)
      not in_l("c", [], [{2, []}])
    end
  end

  for name <- Herbrand.Test.LimitCases.names() do
  end
end
