defmodule Herbrand.CheckGateTest do
  @moduledoc """
  The gate for `Herbrand.Check`: it accepts exactly what FlowLog accepts.

    * **The real rules check clean.** Each of argus's programs, linked
      from its rule modules, has no error, and its warnings are of the
      kinds that say what FlowLog drops or allows.
    * **FlowLog is the oracle.** One mutation of a real program at a
      time (`Herbrand.Test.Mutate`), the checker reports an error if and
      only if FlowLog refuses the mutated program. The program mutated
      is the one FlowLog reads, lowered for it (`Herbrand.Pass`): what
      a rule says with a preference or a witness is no language of
      FlowLog's, and the checks of those have tests of their own
      (`Herbrand.CheckFeaturesTest`).
    * **Nominal subtypes are judged as FlowLog judges them.** The
      mutations that change how subtypes meet (two arguments of
      different types swapped, a column declared as another type, a cast
      added or dropped) are made to the real programs and, every place
      they apply, to a small program of subtypes and casts.
    * **It is quick.** Linking and checking every program takes a
      fraction of the time one solve does.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.Dl.Parser
  alias Herbrand.Link
  alias Herbrand.Pass
  alias Herbrand.Test.Mutate
  alias Herbrand.Test.Oracle
  alias Herbrand.Test.Surface

  # The programs the property draws from: small enough that FlowLog
  # plans each in a few hundredths of a second, and between them holding
  # components, lattices, tuples, counts and limits.
  @drawn ~w[stage0.dl values.dl points_to.dl analyses/effects.dl analyses/exposure.dl
            analyses/state_machine.dl analyses/ets.dl]

  # Subtypes of both roots, a tuple type over them, and every place a
  # cast can stand: a head, a comparison, an aggregate's value, around
  # another cast.
  @nominal """
  .type func_id <: symbol
  .type instr_id <: symbol
  .type label <: number
  .type Site = (func: func_id, instr: instr_id)

  .decl function(id: func_id, name: symbol) mutable
  .decl instruction(id: instr_id, func: func_id, idx: number) mutable
  .decl jump(from: instr_id, target: label) mutable
  .decl label_at(func: func_id, label: label, instr: instr_id) mutable
  .decl named(name: symbol) mutable
  .input function
  .input instruction
  .input jump
  .input label_at
  .input named

  .decl entry(func: func_id, instr: instr_id)
  .decl any_id(id: symbol)
  .decl as_function(id: func_id)
  .decl site(s: Site)
  .decl site_func(func: func_id)
  .decl first_label(func: func_id, label: label)
  .decl last_index(func: func_id, idx: number)
  .decl far(instr: instr_id, n: number)
  .decl labelled(instr: instr_id, label: label)
  .decl same(a: instr_id, b: instr_id)
  .decl crossed(instr: instr_id)
  .decl unnamed(func: func_id)
  .decl out(id: symbol, n: number)
  .output out
  .output site_func
  .output same
  .output labelled

  entry(f, i) :- instruction(i, f, 0).
  any_id(f) :- function(f, _).
  any_id(i) :- instruction(i, _, _).
  as_function(as(n, func_id)) :- named(n).
  as_function(f) :- function(f, _), named(m), f = as(m, func_id).
  site((f, i)) :- entry(f, i).
  site_func(f) :- site(s), s = (f, _), as_function(f).
  first_label(f, l) :- function(f, _), l = min x : label_at(f, x, _).
  last_index(f, n) :- function(f, _), n = max x : instruction(_, f, x).
  far(i, n) :- jump(i, l), n = l + 1.
  far(i, as(l, number)) :- jump(i, l).
  labelled(i, as(n, label)) :- far(i, n).
  labelled(i, l) :- label_at(f, l, i), first_label(f, l).
  same(a, b) :- instruction(a, f, _), instruction(b, f, _), a != b.
  crossed(i) :- instruction(i, _, _), function(f, _), as(i, func_id) = f.
  crossed(i) :- instruction(i, _, _), as(as(i, symbol), func_id) = "main".
  unnamed(f) :- function(f, n), !named(n), crossed(i), i = as(f, instr_id).
  out(i, n) :- far(i, n), crossed(i).
  out(f, n) :- last_index(f, n), unnamed(f).
  out(x, 0) :- any_id(x).
  """

  setup_all do
    linked =
      for {name, _path} <- Surface.programs(), into: %{} do
        {name, Link.trace!(Surface.entry_module(name))}
      end

    # Each as FlowLog reads it.
    lowered = Map.new(linked, fn {name, program} -> {name, Pass.lower(program, :flowlog)} end)

    %{linked: linked, lowered: lowered}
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

    test "each warn only of the relations it does not read", %{linked: linked} do
      codes =
        for {_name, program} <- linked, diagnostic <- Check.check(program), uniq: true do
          diagnostic.code
        end

      assert codes == ["H051"]
    end

    test "read as one project, have no warning at all", %{linked: linked} do
      checked =
        for {name, program} <- linked, into: %{} do
          {name, {Map.keys(program.modules), Check.check(program)}}
        end

      assert for({name, [_ | _] = found} <- Check.project(checked), do: {name, found}) == []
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
      lowered: linked,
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
         %{lowered: linked, tool: tool, tmp_dir: dir} do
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

    test "a program of subtypes and casts is accepted by both", %{tool: tool, tmp_dir: dir} do
      program = Parser.parse_string!(@nominal).program
      assert Oracle.compare(tool, program, Path.join(dir, "nominal.dl")) == :agree
      assert Oracle.herbrand(program) == :accept
    end

    test "every nominal mutation of it is judged as FlowLog judges it", %{
      tool: tool,
      tmp_dir: dir
    } do
      program = Parser.parse_string!(@nominal).program

      cases =
        for kind <- Mutate.nominal_kinds(),
            pick <- 0..79,
            {:ok, what, mutated} <- [Mutate.mutate(program, kind, pick)],
            uniq: true,
            do: {kind, what, mutated}

      verdicts =
        cases
        |> Enum.with_index()
        |> Task.async_stream(
          fn {{kind, what, mutated}, index} ->
            path = Path.join(dir, "nominal-#{kind}-#{index}.dl")
            {kind, what, Oracle.compare(tool, mutated, path), Oracle.herbrand(mutated) == :accept}
          end,
          timeout: 120_000,
          max_concurrency: System.schedulers_online()
        )
        |> Enum.map(fn {:ok, verdict} -> verdict end)

      assert for(
               {_kind, what, disagreement, _accepted?} when disagreement != :agree <- verdicts,
               do: {what, disagreement}
             ) == []

      # Each kind makes programs FlowLog accepts and programs it refuses.
      for kind <- Mutate.nominal_kinds() do
        of_kind = for {^kind, _what, _agree, accepted?} <- verdicts, do: accepted?
        assert true in of_kind and false in of_kind, "#{kind} gives one verdict only"
      end
    end

    property "a random mutation is an error if and only if FlowLog refuses it",
             %{lowered: linked, tool: tool, tmp_dir: dir} do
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
