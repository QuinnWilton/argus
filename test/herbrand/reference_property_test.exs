defmodule Herbrand.ReferencePropertyTest do
  @moduledoc """
  The reference engine on generated programs (`Herbrand.Test.Generate`):
  every one passes `Herbrand.Check`, the engine's two modes agree on it,
  and the engine agrees with FlowLog's generic engine, which terminates
  on it. The programs read lattice values in their own recursion in the
  ways the checker allows, so this is also the check's soundness held
  by experiment: no program it accepts sets the engines apart.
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

  test "generated programs read lattice values in their own recursion, by tests too" do
    # The same programs on every run: the choices come from a fixed seed.
    :rand.seed(:exsss, {1, 2, 3})

    programs =
      for _ <- 1..300, do: Generate.build(for(_ <- 1..400, do: :rand.uniform(256) - 1))

    # A variable read from a lattice column of a rule's own group is
    # named `l<n>`.
    lattice? = &match?(%Herbrand.IR.Var{name: "l" <> _}, &1)

    reads = fn pick ->
      Enum.count(programs, fn %{program: program} ->
        Enum.any?(program.statements, fn statement ->
          statement |> rules() |> Enum.any?(pick)
        end)
      end)
    end

    flows =
      reads.(fn rule ->
        Enum.any?(rule.heads, fn head ->
          Enum.any?(head.args, fn
            %Herbrand.IR.BinOp{left: left} -> lattice?.(left)
            arg -> lattice?.(arg)
          end)
        end)
      end)

    tests =
      reads.(fn rule ->
        Enum.any?(rule.body, fn
          %Herbrand.IR.Compare{left: left, right: right} -> lattice?.(left) or lattice?.(right)
          _other -> false
        end)
      end)

    assert flows > 10
    assert tests > 10
  end

  defp rules(%Herbrand.IR.Rule{} = rule), do: [rule]
  defp rules(%Herbrand.IR.Component{body: body}), do: Enum.flat_map(body, &rules/1)
  defp rules(_other), do: []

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

  # Each run starts an engine of its own. Ten minutes hold the default
  # runs many times over; a run count asked for (`HERBRAND_PROPERTY_RUNS`)
  # is given half a second a run on top, which a busy machine needs.
  @flowlog_timeout 600_000 +
                     500 * String.to_integer(System.get_env("HERBRAND_PROPERTY_RUNS", "0"))

  @tag :flowlog
  @tag :tmp_dir
  @tag timeout: @flowlog_timeout
  property "the reference engine equals FlowLog's generic engine", %{tmp_dir: dir} do
    check all(%{program: program, inputs: inputs} <- Generate.program(), max_runs: runs(60)) do
      run = Path.join(dir, Integer.to_string(System.unique_integer([:positive])))
      reference = Engines.reference(program, inputs, check: false)
      flowlog = Engines.flowlog(program, inputs, run, timeout: 30_000)
      File.rm_rf!(run)

      assert reference == flowlog,
             """
             #{Emit.emit(program)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """
    end
  end
end
