defmodule Herbrand.FlowLog.WideningPropertyTest do
  @moduledoc """
  The reference engine held to FlowLog's generic engine on generated
  programs over integers of several types
  (`Herbrand.Test.GenerateWidths`): where two types meet, lowering
  writes FlowLog's conversion, and the two engines derive the same
  rows, a conversion or arithmetic that has no value among them.

  What needs no engine of these programs is held in
  `Herbrand.WideningPropertyTest`.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Test.Answers
  alias Herbrand.Test.Engines
  alias Herbrand.Test.GenerateWidths
  alias Herbrand.Test.Property

  # Each run starts an engine of its own. Ten minutes hold the default
  # runs many times over; a run count asked for (`HERBRAND_PROPERTY_RUNS`)
  # is given half a second a run on top, which a busy machine needs.
  @flowlog_timeout 600_000 +
                     500 * String.to_integer(System.get_env("HERBRAND_PROPERTY_RUNS", "0"))

  defp shown(program, inputs, answers) do
    """
    #{Property.show(program, :dialect)}
    inputs: #{inspect(inputs, limit: :infinity)}
    #{for {name, answer} <- answers, do: "#{name}: #{inspect(answer, limit: :infinity)}\n"}
    """
  end

  @tag :flowlog
  @tag timeout: @flowlog_timeout
  property "the reference engine equals FlowLog's generic engine" do
    check all(
            %{program: program, inputs: inputs} <- GenerateWidths.program(),
            max_runs: Property.runs(60)
          ) do
      reference = Answers.reference(program, inputs)
      flowlog = Engines.flowlog(program, inputs, timeout: 30_000)

      assert reference == flowlog,
             shown(program, inputs, reference: reference, flowlog: flowlog)
    end
  end

  @tag :flowlog
  @tag timeout: @flowlog_timeout
  property "FlowLog derives of several types what it derives with every column an int64" do
    check all(
            %{program: program, wide: wide, inputs: inputs} <-
              GenerateWidths.program(small: true),
            max_runs: Property.runs(30)
          ) do
      mixed = Engines.flowlog(program, inputs, timeout: 30_000)
      widest = Engines.flowlog(wide, inputs, timeout: 30_000)

      assert {:ok, _rows} = mixed, shown(program, inputs, mixed: mixed)
      assert mixed == widest, shown(program, inputs, mixed: mixed, widest: widest)
    end
  end

  # A column of an inline relation declared another type makes a reader
  # of another width than the column's, which the checker refuses but
  # where the program is one all the same (a computed column made
  # narrower than the column that takes it, say).
  @tag :flowlog
  @tag timeout: @flowlog_timeout
  property "a program the checker accepts with an inline relation's column retyped is FlowLog's too" do
    check all(
            %{program: program, inputs: inputs} <- GenerateWidths.program(),
            pick <- integer(0..10_000),
            max_runs: Property.runs(60)
          ) do
      with {:ok, _what, mutant} <- GenerateWidths.retyped(program, pick),
           [] <- Enum.filter(Herbrand.Check.diagnostics(mutant), &Herbrand.Diagnostic.error?/1) do
        reference = Answers.reference(mutant, inputs)
        flowlog = Engines.flowlog(mutant, inputs, timeout: 30_000)

        assert reference == flowlog,
               shown(mutant, inputs, reference: reference, flowlog: flowlog)
      end
    end
  end
end
