defmodule Herbrand.FlowLog.CompiledConformanceTest do
  @moduledoc """
  FlowLog's compiled engines held to the conformance suite, as
  `Herbrand.FlowLog.ConformanceTest` holds the generic engine: every
  case's program built into an engine of its own, and its answer the
  semantics'.

  The two kinds of engine share FlowLog's front end and planner and
  nothing after them: the generic engine evaluates the plan itself, and
  a compiled engine is the code FlowLog generates for it. Holding both
  to the same cases is what says they agree on a partial function, an
  integer that leaves its width, an aggregate or a limit.

  Building an engine for each case takes minutes, so the module runs
  with the graph's own engine-heavy gate (`mix test --only parity`).
  """

  use ExUnit.Case, async: true

  alias Herbrand.Conformance

  @moduletag :flowlog
  @moduletag :parity
  @moduletag timeout: 1_200_000

  # What a compiled engine holds: what the generic engine does.
  @features ~w[
    aggregate arithmetic bind binding bitwise boolean component contains conversions count
    demand disjunction derives_input extrema facts floats hash head_expression inline inputs
    integer_types lattice lattice_read limit lists match max min multiple_heads negation
    nominal_type overflow partial prefer range recursion strings sum tuple values witness
  ]a

  # Every case's program is written and built before any case runs: one
  # build compiles them side by side, where each test asking for its own
  # would build them one after another.
  setup_all do
    dir = Path.join(System.tmp_dir!(), "herbrand-compiled-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)

    # A program the constructor pass refuses has no engine to build: its
    # case answers the refusal.
    programs =
      for {kase, index} <- Enum.with_index(Conformance.cases(@features)),
          not match?({:rejected, _code}, kase.expect),
          into: %{} do
        case Herbrand.FlowLog.prepare(Herbrand.TestCheck.check!(Conformance.program(kase))) do
          {:ok, prepared} ->
            # Named as a solve names it (`Argus.FlowLog.solve/3`), so
            # that the solve's program is the one built here.
            path = Path.join([dir, Integer.to_string(index), "program.dl"])
            File.mkdir_p!(Path.dirname(path))
            File.write!(path, prepared.text)
            {kase.name, {path, prepared}}

          {:error, reason} ->
            {kase.name, {:error, reason}}
        end
      end

    # A program that fails to build fails its own case, which asks for
    # its engine again.
    paths = for {_name, {path, _prepared}} <- programs, do: path
    _ = Argus.FlowLog.prebuild(paths, progress: false)
    %{programs: programs}
  end

  use Herbrand.Conformance,
    engine: :flowlog_compiled,
    features: @features,
    solve: &__MODULE__.solve/3,
    pins: Herbrand.Test.FlowLogPins.compiled()

  @doc false
  def solve(_program, inputs, %{programs: programs, case: kase}) do
    answer =
      case Map.fetch!(programs, kase.name) do
        {:error, reason} ->
          {:error, reason}

        {_path, prepared} ->
          Argus.FlowLog.solve(prepared, inputs, engine: :compiled, progress: false)
      end

    Conformance.answer(answer)
  end

  test "a compiled engine is held to every feature the generic engine is" do
    assert Conformance.features() -- @features == []
    assert @features -- Conformance.features() == []
  end
end
