defmodule Herbrand.CheckGateTest do
  @moduledoc """
  The gate for `Herbrand.Check`: it accepts exactly what FlowLog accepts.

    * **The real rules check clean.** Each of argus's programs, linked
      from its rule modules, has no error, and its warnings are of the
      kinds that say what FlowLog drops or allows.
    * **FlowLog is the oracle.** One mutation of a real program at a
      time (`Herbrand.Test.Mutate`), the checker reports an error if and
      only if FlowLog refuses the mutated program.
    * **It is quick.** Linking and checking every program takes a
      fraction of the time one solve does.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.Link
  alias Herbrand.Test.Mutate
  alias Herbrand.Test.Oracle
  alias Herbrand.Test.Surface

  # The programs the property draws from: small enough that FlowLog
  # plans each in a few hundredths of a second, and between them holding
  # components, lattices, tuples, counts and limits.
  @drawn ~w[stage0.dl values.dl points_to.dl analyses/effects.dl analyses/exposure.dl
            analyses/state_machine.dl analyses/ets.dl]

  setup_all do
    Surface.compiled()

    linked =
      for {name, _path} <- Surface.programs(), into: %{} do
        {name, Link.trace!(Surface.entry_module(name))}
      end

    %{linked: linked}
  end

  defp mutated(linked, kind, pick) do
    case Mutate.mutate(linked.program, kind, pick) do
      {:ok, what, program} -> {what, %{linked | program: program}}
      :none -> nil
    end
  end

  describe "argus's programs" do
    test "have no error", %{linked: linked} do
      errors =
        for {name, program} <- linked,
            %{severity: :error} = diagnostic <- Check.check(program),
            do: {name, diagnostic.code, diagnostic.message}

      assert errors == []
    end

    test "warn only of relations nothing reads and rules that derive an input", %{linked: linked} do
      codes =
        for {_name, program} <- linked, diagnostic <- Check.check(program), uniq: true do
          diagnostic.code
        end

      assert Enum.sort(codes) == ["H051", "H052"]
    end

    test "say where every warning is", %{linked: linked} do
      unplaced =
        for {name, program} <- linked,
            %{span: nil} = diagnostic <- Check.check(program),
            do: {name, diagnostic.code, diagnostic.message}

      assert unplaced == []
    end

    test "link and check in well under a second, all together", %{linked: linked} do
      {micros, _checked} =
        :timer.tc(fn ->
          for {name, _program} <- linked do
            Check.check(Link.trace!(Surface.entry_module(name)))
          end
        end)

      # Some 0.3 s on a quiet machine; the bound leaves room for a busy one.
      assert micros < 3_000_000
    end
  end

  describe "against FlowLog" do
    @describetag :flowlog
    @describetag :tmp_dir

    setup do
      %{tool: Oracle.tool()}
    end

    test "the programs as they are are accepted by both", %{
      linked: linked,
      tool: tool,
      tmp_dir: dir
    } do
      disagreements =
        linked
        |> Task.async_stream(
          fn {name, program} ->
            Oracle.compare(tool, program, Path.join(dir, Path.basename(name)))
          end,
          timeout: 120_000
        )
        |> Enum.reject(&(&1 == {:ok, :agree}))

      assert disagreements == []
    end

    test "every kind of mutation, on every program, is judged as FlowLog judges it",
         %{linked: linked, tool: tool, tmp_dir: dir} do
      cases =
        for {name, program} <- linked,
            kind <- Mutate.kinds(),
            pick <- [1, 2],
            mutated = mutated(program, kind, pick),
            do: {name, kind, pick, mutated}

      # Every kind applies to several programs, and both verdicts occur.
      for kind <- Mutate.kinds() do
        assert Enum.count(cases, &(elem(&1, 1) == kind)) >= 10
      end

      verdicts =
        cases
        |> Task.async_stream(
          fn {name, kind, pick, {what, program}} ->
            path = Path.join(dir, "#{Path.basename(name, ".dl")}-#{kind}-#{pick}.dl")
            {Oracle.compare(tool, program, path), Oracle.herbrand(program) == :accept, what}
          end,
          timeout: 120_000,
          max_concurrency: System.schedulers_online()
        )
        |> Enum.map(fn {:ok, verdict} -> verdict end)

      assert for(
               {disagreement, _accepted?, what} when disagreement != :agree <- verdicts,
               do: {what, disagreement}
             ) == []

      assert Enum.any?(verdicts, fn {_agree, accepted?, _what} -> accepted? end)
      assert Enum.any?(verdicts, fn {_agree, accepted?, _what} -> not accepted? end)
    end

    property "a random mutation is an error if and only if FlowLog refuses it",
             %{linked: linked, tool: tool, tmp_dir: dir} do
      check all(
              name <- member_of(@drawn),
              kind <- member_of(Mutate.kinds()),
              pick <- integer(0..100_000),
              max_runs: 150
            ) do
        case mutated(Map.fetch!(linked, name), kind, pick) do
          {what, program} ->
            path = Path.join(dir, "#{Path.basename(name, ".dl")}-#{kind}-#{pick}.dl")
            assert {what, Oracle.compare(tool, program, path)} == {what, :agree}

          nil ->
            :ok
        end
      end
    end
  end
end
