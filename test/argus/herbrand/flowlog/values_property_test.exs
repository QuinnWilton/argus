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

  # Ids of a few bits, so that values share them all the time, in a
  # program lowered to take its given values as checked
  # (`t:Herbrand.Values.given_option/0`): the encoding answers for the
  # given values and the engine for the ones it builds, and between
  # them no rows are answered that the definition does not give.
  @tag :flowlog
  @tag timeout: @flowlog_timeout
  property "FlowLog answers a checked program's answer, a collision or a stop marked " <>
             "provisional, and never other rows" do
    check all(
            %{program: program, inputs: inputs} <- GenerateValues.program(),
            bits <- StreamData.member_of([1, 2, 3, 5, 64]),
            salt <- StreamData.integer(0..50),
            max_runs: Property.runs(40)
          ) do
      reference = Answers.reference(program, inputs, check: false)
      values = [given: :checked, bits: bits, salt: salt]
      flowlog = Engines.flowlog(program, inputs, timeout: 30_000, values: values)

      assert flowlog in [reference, {:provisional, reference}] or
               (bits < 64 and
                  (match?({:collision, _type}, flowlog) or match?({:provisional, _stop}, flowlog))),
             """
             bits: #{bits}, salt: #{salt}
             #{Property.show(program, :values)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """
    end
  end

  # Programs that build no value and hold the ones they are given to
  # terms they write (`Herbrand.Test.GenerateValues.comparing/0`): the
  # only values under one id that the solve is to find are a compared
  # term and a given value, which in a program of every layer is rarely
  # the only pair (`Herbrand.ValuesGivenTest` counts what these programs
  # tell apart).
  @tag :flowlog
  @tag timeout: @flowlog_timeout
  property "FlowLog answers a comparing program's rows or a collision, and never other rows" do
    check all(
            %{program: program, inputs: inputs} <- GenerateValues.comparing(),
            given <- StreamData.member_of([:checked, :unchecked]),
            bits <- StreamData.member_of([1, 2, 3, 4, 5, 64]),
            salt <- StreamData.integer(0..50),
            max_runs: Property.runs(80)
          ) do
      reference = Answers.reference(program, inputs, check: false)
      values = [given: given, bits: bits, salt: salt]
      flowlog = Engines.flowlog(program, inputs, timeout: 30_000, values: values)

      assert flowlog == reference or (bits < 64 and match?({:collision, _type}, flowlog)),
             """
             given: #{given}, bits: #{bits}, salt: #{salt}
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

    relation in_l(c0: symbol, c1: names, c2: recs), mode: :mutable
    input in_l
    relation in_s(c0: symbol), mode: :mutable
    input in_s

    relation r(c0: symbol)
    output r

    rule r(x) do
      in_s(x)
      not in_l("c", [], [{2, []}])
    end
  end

  @tag :flowlog
  test "a list of constants a rule negates, under a given list's id, is a collision" do
    program = Link.link!(Negates)
    inputs = %{"in_l" => [["c", [], [{0, []}]]], "in_s" => [["a"]]}
    type = Herbrand.Values.type(program, "recs", bits: 5)

    assert Herbrand.Values.id([{2, []}], type) == Herbrand.Values.id([{0, []}], type)
    assert Answers.reference(program, inputs) == {:ok, %{"r" => [["a"]]}}

    for given <- [:checked, :unchecked] do
      assert Engines.flowlog(program, inputs, values: [given: given, bits: 5]) ==
               {:collision, "recs"}

      assert Engines.flowlog(program, inputs, values: [given: given]) ==
               {:ok, %{"r" => [["a"]]}}
    end
  end

  # A limit and two values under one id in one solve: the engine stops
  # at the limit and writes what it holds, the collisions among it, and
  # the stop is read with them (`Herbrand.FlowLog.answer/2`, which
  # `Argus.FlowLog.solve/3` reads its engine through). Where the engine
  # withheld its collisions the stop is marked provisional: at 64 bits
  # it is the definition's, marked.
  @tag :flowlog
  @tag timeout: @flowlog_timeout
  property "FlowLog answers a limited program's answer, a collision or a stop marked " <>
             "provisional, and never another limit" do
    check all(
            %{program: program, inputs: inputs} <- GenerateValues.limited(),
            given <- StreamData.member_of([:checked, :unchecked]),
            bits <- StreamData.member_of([1, 2, 3, 4, 5, 64]),
            salt <- StreamData.integer(0..50),
            max_runs: Property.runs(40)
          ) do
      reference = Answers.reference(program, inputs, check: false)
      values = [given: given, bits: bits, salt: salt]
      flowlog = Engines.flowlog(program, inputs, timeout: 30_000, values: values)

      assert flowlog in [reference, {:provisional, reference}] or
               (bits < 64 and
                  (match?({:collision, _type}, flowlog) or match?({:provisional, _stop}, flowlog))),
             """
             given: #{given}, bits: #{bits}, salt: #{salt}
             #{Property.show(program, :values)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """
    end
  end

  for name <- Herbrand.Test.LimitCases.names() do
    @tag :flowlog
    test "a limit only two values under one id pass is a collision on FlowLog: #{name}" do
      alias Herbrand.Test.LimitCases

      name = unquote(name)
      program = LimitCases.program(name)
      {:ok, rows} = Answers.reference(program, LimitCases.rows(name))

      for given <- [:checked, :unchecked] do
        values = [given: given] ++ LimitCases.values(name)

        assert Engines.flowlog(program, LimitCases.rows(name), values: values) ==
                 {:collision, LimitCases.collides(name)}

        assert Engines.flowlog(program, LimitCases.rows(name), values: [given: given]) ==
                 {:ok, rows}

        assert Engines.flowlog(program, LimitCases.past(name), values: [given: given]) ==
                 LimitCases.passed(name)
      end
    end
  end
end
