defmodule Herbrand.ReferencePropertyTest do
  @moduledoc """
  The reference engine on generated programs (`Herbrand.Test.Generate`):
  its two modes agree, and it agrees with FlowLog's generic engine.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.FlowLog.Emit
  alias Herbrand.Test.Engines
  alias Herbrand.Test.Generate

  defp runs(default) do
    case System.get_env("HERBRAND_PROPERTY_RUNS") do
      nil -> default
      runs -> String.to_integer(runs)
    end
  end

  property "a generated program checks" do
    check all(%{program: program} <- Generate.program(), max_runs: runs(100)) do
      errors = program |> Check.check() |> Enum.filter(&Herbrand.Diagnostic.error?/1)
      assert errors == [], Emit.emit(program)
    end
  end

  property "semi-naive evaluation equals naive evaluation" do
    check all(%{program: program, inputs: inputs} <- Generate.program(), max_runs: runs(100)) do
      semi_naive = Engines.reference(program, inputs, check: false)
      naive = Engines.reference(program, inputs, check: false, mode: :naive)

      assert not match?({:error, _}, semi_naive), Emit.emit(program)
      assert semi_naive == naive, Emit.emit(program)
    end
  end

  @tag :flowlog
  @tag :tmp_dir
  @tag timeout: 600_000
  property "the reference engine equals FlowLog's generic engine", %{tmp_dir: dir} do
    check all(%{program: program, inputs: inputs} <- Generate.program(), max_runs: runs(60)) do
      run = Path.join(dir, Integer.to_string(System.unique_integer([:positive])))
      # FlowLog wraps arithmetic that leaves its width, which the
      # semantics do not: the reference is asked to compute as FlowLog.
      reference = Engines.reference(program, inputs, check: false, overflow: :wrap)
      flowlog = Engines.flowlog(program, inputs, run, timeout: 30_000)
      File.rm_rf!(run)

      assert reference == flowlog, """
      #{Emit.emit(program)}
      inputs: #{inspect(inputs, limit: :infinity)}
      reference: #{inspect(reference, limit: :infinity)}
      flowlog: #{inspect(flowlog, limit: :infinity)}
      """
    end
  end
end
