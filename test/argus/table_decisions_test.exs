defmodule Argus.TableDecisionsTest do
  @moduledoc """
  The decisions about the tables of calls, each held on code that it
  changes the reading of (`Argus.Test.Fixtures.TableDecisions`), beside
  code it leaves alone.
  """

  use ExUnit.Case, async: true

  alias Argus.Extractors.ErrorHandling
  alias Argus.Extractors.GenStatem
  alias Argus.Extractors.Monitor
  alias Argus.Extractors.ProcessRegistry
  alias Argus.Extractors.StateGate
  alias Argus.Extractors.TermFlow
  alias Argus.Instr
  alias Argus.Test.Calls
  alias Argus.Test.Fixtures.TableDecisions, as: Fixture

  defp data(mod) do
    {:ok, data} = BeamSpy.BeamFile.disassemble(to_string(:code.which(mod)))
    data
  end

  # The functions that have a row in `relation`, by name: the function
  # is the row's first column that names one.
  defp functions(facts, relation) do
    for row <- Map.get(facts, relation, []), uniq: true do
      row |> Enum.find(&(not String.contains?(&1, "#"))) |> String.split(":") |> List.last()
    end
  end

  describe "a handler that raises again with error/3" do
    test "is no catch, as one that raises again with error/1 is none" do
      facts = ErrorHandling.extract(data(Fixture.Reraises))

      refute "with_arguments/1" in functions(facts, :catch_class)
      refute "plain/1" in functions(facts, :catch_class)
      assert "swallowed/1" in functions(facts, :catch_class)
      assert "swallowed/1" in functions(facts, :catch_total)
    end
  end

  describe "a handler that raises" do
    setup do
      %{facts: ErrorHandling.extract(data(Fixture.Reraises))}
    end

    test "what it caught, under the class it caught it as, is no catch", %{facts: facts} do
      # The reason, a part taken out of it, the exception Elixir makes
      # of it and what that was made of.
      for again <-
            ~w(with_arguments/1 plain/1 rescued_again/1 with_stacktrace/1 unwrapped/1 original/1) do
        refute again in functions(facts, :catch_class)
        refute again in functions(facts, :catch_total)
      end
    end

    test "something else has caught what it took", %{facts: facts} do
      # An exit raised as an error (a new exception, or the reason under
      # another class), an error inside another, a clearer exception
      # with the stacktrace kept; and a handler with one path of each
      # kind catches on the path that raises something else.
      assert Enum.sort(functions(facts, :catch_class)) ==
               ~w(as_error/1 clearer/1 clearer_or_again/2 converted/1 swallowed/1 wrapped/1)

      classes =
        for [_id, func, class | _] <- facts[:catch_class],
            into: %{},
            do: {func |> String.split(":") |> List.last(), class}

      assert classes["converted/1"] == "exit"
      assert classes["as_error/1"] == "exit"
      assert classes["wrapped/1"] == "error"

      # A handler that takes every reason of its class and raises
      # something else takes the class outright.
      assert Enum.sort(functions(facts, :catch_total)) ==
               ~w(as_error/1 converted/1 swallowed/1 wrapped/1)
    end
  end

  describe "a raise that takes its arguments" do
    test "error/3 and nif_error/2 in tail position raise, as error/1 and error/2 do" do
      raising =
        for {:function, name, arity, _entry, instrs} <-
              data(Fixture.RaisesWithArguments).functions,
            {:extfunc, :erlang, raise, n} <- Enum.flat_map(instrs, &tail_callee/1),
            do: {{name, arity}, {raise, n}}

      assert {{:unsupported, 2}, {:error, 3}} in raising
      assert {{:handle_cast, 2}, {:nif_error, 2}} in raising
      assert {{:handle_info, 2}, {:error, 2}} in raising
    end

    test "a function that ends in error/3 answers no call, and its caller still answers it" do
      facts = ErrorHandling.extract(data(Fixture.RaisesWithArguments))

      refute "unsupported/2" in functions(facts, :answers_call)
      refute "unsupported/2" in functions(facts, :returns_from)
      assert "handle_call/3" in functions(facts, :returns_from)
    end

    test "a state function's clause that ends in nif_error hands back no call's answer" do
      facts = GenStatem.extract(data(Fixture.StubState))
      returning = for [_mod, func, _callee] <- facts[:statem_returns_call], do: func

      refute Enum.any?(returning, &String.ends_with?(&1, ":idle/3"))
      refute Enum.any?(returning, &String.ends_with?(&1, ":busy/3"))
    end
  end

  describe "erlang:exit/2 sends a signal and returns" do
    test "a path that ends in it completes, where a path that ends in exit/1 does not" do
      {:ok, facts} = Argus.Pipeline.extract([Fixture.SendsExitSignal])
      conditional = facts[:conditional_call] |> List.flatten() |> MapSet.new()

      exits =
        for [id, _func, ":erlang", "exit", arity] <- facts[:remote_call], into: %{} do
          [function, _idx] = id |> String.split(":") |> List.last() |> String.split("#")
          {{function, arity}, MapSet.member?(conditional, id)}
        end

      # The signal is sent whenever the lookup answers: the call is on
      # the one path that completes.
      assert exits[{"stop/1", "2"}] == false
      # A path that ends in exit/1 completes nothing, as before.
      assert exits[{"leave_for/1", "1"}] == true
    end
  end

  describe "Ash's copy of the non-executable decoder" do
    test "is a decoder that refuses what would run, beside the plain one, which refuses nothing" do
      decodes =
        for [_id, func, api, safety] <-
              Calls.facts(Fixture.DecodesWithAshHelper)[:unsafe_deserialization] do
          {func |> String.split(":") |> List.last(), api, safety}
        end

      assert Enum.sort(decodes) == [
               {"raw/1", ":erlang:binary_to_term/1", "unsafe"},
               {"wrapped/1", "Ash.Helpers:non_executable_binary_to_term/2", "validated"}
             ]

      refute Argus.Apis.raw_decoder?({Ash.Helpers, :non_executable_binary_to_term, 2})
      assert Argus.Apis.deserialization_sink?({Ash.Helpers, :non_executable_binary_to_term, 2})
    end
  end

  describe "a monitor taken with options" do
    setup do
      calls = Calls.facts(Fixture.MonitorsWithOptions)
      facts = Monitor.extract(data(Fixture.MonitorsWithOptions))

      # The three monitor calls, each named by what its options say.
      [subscribe] = for [id, _, "alias", _] <- facts[:monitor_option], do: id
      [watch] = for [id, _, "tag", _] <- facts[:monitor_option], do: id
      [follow] = for [id, _, "unknown", _] <- facts[:monitor_option], do: id

      %{calls: calls, facts: facts, subscribe: subscribe, watch: watch, follow: follow}
    end

    test "is a monitor call, and the walk follows what becomes of its ref", ctx do
      assert Enum.all?(ctx.calls[:monitor_call], &match?([_, _, "dynamic"], &1))

      assert Enum.sort(ctx.calls[:monitor_type]) ==
               Enum.sort([
                 [ctx.subscribe, "process"],
                 [ctx.watch, "process"],
                 [ctx.follow, "process"]
               ])

      # The subscriber's ref is dropped; the others are kept in the state.
      assert [[subscribe, _func]] = ctx.facts[:monitor_ref_dropped]
      assert subscribe == ctx.subscribe
      refute Enum.any?(ctx.facts[:monitor_kept], &(hd(&1) == ctx.subscribe))
      assert Enum.any?(ctx.facts[:monitor_kept], &(hd(&1) == ctx.watch))
      assert Enum.any?(ctx.facts[:monitor_kept], &(hd(&1) == ctx.follow))
    end

    test "has its options read: an alias, a tag, or unknown where they are no literal", ctx do
      options =
        for [id, _func, option, value] <- ctx.facts[:monitor_option], do: {id, option, value}

      assert Enum.sort(options) ==
               Enum.sort([
                 {ctx.subscribe, "alias", "demonitor"},
                 {ctx.watch, "tag", ":watched"},
                 {ctx.follow, "unknown", ""}
               ])
    end

    test "names the tag its end arrives with, and the clause for it is a DOWN handler", ctx do
      # handle_info/2 compares its message with :watched and with :DOWN;
      # a monitor taken with no options has no row.
      assert ["Argus.Test.Fixtures.TableDecisions.MonitorsWithOptions:handle_info/2"] in ctx.facts[
               :matches_down
             ]

      plain = Monitor.extract(data(Argus.Test.Fixtures.MonitorLeak.NeverReleases))
      assert Map.get(plain, :monitor_option, []) == []
    end

    test "is the monitor a receive for its tag waits on, and none where the tag is unknown" do
      alias Argus.Test.Fixtures.MonitorLeak

      # `{:gone, ^ref, :process, _, _}` takes the end of the monitor taken
      # with `tag: :gone`. A `{:DOWN, ^ref, …}` clause takes the end of a
      # monitor whose options are a variable only if no tag was among them.
      assert [[_receive, _func, _monitor]] =
               Monitor.extract(data(MonitorLeak.TaggedWait))[:receive_down]

      assert [[_receive, _func, _monitor]] =
               Monitor.extract(data(MonitorLeak.Leaks))[:receive_down]

      assert Map.get(Monitor.extract(data(MonitorLeak.OptionsUnknownWait)), :receive_down, []) ==
               []
    end
  end

  describe "the result of every rpc" do
    test "is followed to how the caller treats it, an erpc's and a yield's as rpc:call's" do
      handling =
        for [_id, func, how] <-
              ErrorHandling.extract(data(Fixture.FollowsErpcResults))[:rpc_result],
            into: %{},
            do: {func |> String.split(":") |> List.last(), how}

      assert handling == %{
               "ready?/1" => "boolean",
               "names/1" => "returned",
               "collect/1" => "case",
               "alive?/1" => "boolean"
             }
    end
  end

  describe "a call under a try" do
    test "is recorded for an Agent's, a GenStage's and an rpc's call, as for a GenServer's" do
      guarded =
        for [_try, func, callee | _] <-
              ErrorHandling.extract(data(Fixture.GuardsMoreCalls))[:try_call],
            into: %{},
            do: {func |> String.split(":") |> List.last(), callee}

      assert guarded == %{
               "peek/1" => "Agent:get/2",
               "ask/1" => "GenStage:call/2",
               "block/1" => ":rpc:block_call/4",
               "call/1" => "GenServer:call/2"
             }
    end
  end

  describe "what a GenStage.call answers" do
    test "is the stage's reply, as what a GenServer.call answers is the server's" do
      for mod <- [Fixture.StageReply, Fixture.ServerReply] do
        signals =
          for [_id, func, signal, source] <-
                TermFlow.extract(data(mod))[:process_signal_var],
              String.ends_with?(func, ":stop_worker/1"),
              do: {signal, elem(source, 0)}

        assert signals == [{"exit", :reply}], inspect(mod)
      end
    end
  end

  describe "a looked-up name used unchecked" do
    test "exits in a GenStage call and drops a GenStage cast, as a GenServer's" do
      uses =
        for [_lookup, func, _use, fails] <-
              ProcessRegistry.extract(data(Fixture.UsesLookedUpStage))[:nil_use],
            into: %{},
            do: {func |> String.split(":") |> List.last(), fails}

      assert uses == %{"ask/1" => "exit", "tell/1" => "none", "call/1" => "exit"}
    end
  end

  describe "a membership test written with `in`" do
    test "asks the list for the pid a monitor is taken for, on either compiler" do
      asked =
        for [_site, _func, pos, store, arg] <-
              StateGate.extract(data(Fixture.AsksWithIn))[:acquired_if_absent],
            uniq: true,
            do: {pos, store, arg}

      assert asked == [{"2", ":watched", "1"}]
    end
  end

  describe "a POSIX shell the list of interpreters did not hold" do
    test "runs its caller's script, beside a program that runs only itself" do
      # The call of `git` with its caller's argument is no code execution:
      # only the shell's is.
      runs =
        for [_id, func, _api] <- Calls.facts(Fixture.RunsOtherShells)[:code_execution],
            do: func |> String.split(":") |> List.last()

      assert runs == ["run/1"]
    end
  end

  # The callee of a tail call that `Argus.Instr` reads as one that raises.
  defp tail_callee(instr) do
    if Instr.raising_tail_call?(instr) do
      case instr do
        {:call_ext_only, _arity, callee} -> [callee]
        {:call_ext_last, _arity, callee, _dealloc} -> [callee]
      end
    else
      []
    end
  end
end
