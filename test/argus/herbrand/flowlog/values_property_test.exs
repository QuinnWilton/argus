defmodule Herbrand.FlowLog.ValuesPropertyTest do
  @moduledoc """
  FlowLog solving generated programs of union values and lists
  (`Herbrand.Test.GenerateValues`) after `Herbrand.Pass.Constructors`,
  given its inputs as ids and constructor rows and its ids read back,
  held to the reference engine, which evaluates values from their
  definition: programs of every layer, programs that only compare the
  values they are given with terms they write, and programs with a
  limit.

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

      assert flowlog == reference,
             """
             #{Property.show(program, :values)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """
    end
  end

  # Programs that build no value and hold the ones they are given to
  # terms they write (`Herbrand.Test.GenerateValues.comparing/0`): a
  # compared term is its id, held against the ids the inputs give.
  @tag :flowlog
  @tag timeout: @flowlog_timeout
  property "FlowLog answers a comparing program's rows" do
    check all(
            %{program: program, inputs: inputs} <- GenerateValues.comparing(),
            max_runs: Property.runs(80)
          ) do
      reference = Answers.reference(program, inputs, check: false)
      flowlog = Engines.flowlog(program, inputs, timeout: 30_000)

      assert flowlog == reference,
             """
             #{Property.show(program, :values)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """
    end
  end

  # A rule that negates a list of constants beside a given list that
  # differs from it in one field: the two are two ids, and the negated
  # row is not the given one.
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

  @tag :flowlog
  test "a list of constants a rule negates is told from a given list" do
    program = Link.link!(Negates)
    inputs = %{"in_l" => [["c", [], [{0, []}]]], "in_s" => [["a"]]}

    assert Answers.reference(program, inputs) == {:ok, %{"r" => [["a"]]}}
    assert Engines.flowlog(program, inputs) == {:ok, %{"r" => [["a"]]}}
  end

  # A limit in a program that holds values: the engine stops at it, and
  # the stop is read as the definition's (`Herbrand.FlowLog.answer/2`,
  # which `Argus.FlowLog.solve/3` reads its engine through).
  @tag :flowlog
  @tag timeout: @flowlog_timeout
  property "FlowLog answers a limited program's answer, and never another limit" do
    check all(
            %{program: program, inputs: inputs} <- GenerateValues.limited(),
            max_runs: Property.runs(40)
          ) do
      reference = Answers.reference(program, inputs, check: false)
      flowlog = Engines.flowlog(program, inputs, timeout: 30_000)

      assert flowlog == reference,
             """
             #{Property.show(program, :values)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """
    end
  end

  for name <- Herbrand.Test.LimitCases.names() do
    @tag :flowlog
    test "a limit is passed on FlowLog where the definition passes it, and not before: #{name}" do
      alias Herbrand.Test.LimitCases

      name = unquote(name)
      program = LimitCases.program(name)
      {:ok, rows} = Answers.reference(program, LimitCases.rows(name))

      assert Engines.flowlog(program, LimitCases.rows(name)) == {:ok, rows}
      assert Engines.flowlog(program, LimitCases.past(name)) == LimitCases.passed(name)
    end
  end
end
