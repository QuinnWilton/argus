defmodule Argus.StartsTest do
  @moduledoc """
  The host's views of the calls that start a process (`Argus.Starts`)
  are the facts of `Argus.Rules.Clientlib.StartTables`, and the tables
  relate to `start_api` as their docs say.
  """

  use ExUnit.Case, async: true

  alias Argus.Rules.Clientlib.ApiTables
  alias Argus.Rules.Clientlib.StartTables
  alias Argus.Starts
  alias Argus.Tables

  defp calls(module, relation), do: Enum.map(Tables.rows(module)[relation], &Tables.call/1)

  test "a followed start is a start_api row, with that row's callback argument" do
    callbacks = Map.new(Tables.rows(ApiTables)["start_api"], &{Tables.call(&1), Enum.at(&1, 4)})

    for [_m, _n, _a, result] = row <- Tables.rows(StartTables)["start_result_api"] do
      call = Tables.call(row)
      assert {callback, _name} = Starts.server_starts(String.to_atom(result))[call]
      assert callback == Map.fetch!(callbacks, call)
    end

    followed = Map.keys(Starts.server_starts(:ok)) ++ Map.keys(Starts.server_starts(:monitor_ok))
    assert Enum.sort(followed) == Enum.sort(calls(StartTables, "start_result_api"))
  end

  test "the starts that are not followed are the enter_loops and the ones the doc names" do
    unfollowed = calls(ApiTables, "start_api") -- calls(StartTables, "start_result_api")

    assert Enum.sort(for {_m, name, _a} = call <- unfollowed, name != :enter_loop, do: call) == [
             {DynamicSupervisor, :start_link, 2},
             {DynamicSupervisor, :start_link, 3},
             {Supervisor, :start_link, 2},
             {:supervisor_bridge, :start_link, 2},
             {:supervisor_bridge, :start_link, 3}
           ]
  end

  test "a name's position is stated for a followed start or an Agent's" do
    named = calls(StartTables, "start_name_api")

    assert named -- (calls(StartTables, "start_result_api") ++ Map.keys(Starts.agent_starts())) ==
             []

    assert Starts.server_starts(:ok)[{:gen_server, :start_link, 4}] == {1, {:tuple, 0}}
    assert Starts.server_starts(:ok)[{GenServer, :start_link, 2}] == {0, nil}
    assert Starts.agent_starts()[{Agent, :start_link, 4}] == {{:mfa, 0}, {:opts, 3}}
  end

  test "every spawn_api row is a spawn or an Agent's start, and no call is both" do
    spawns = Starts.spawns()
    agents = Starts.agent_starts()

    assert Enum.sort(Map.keys(spawns) ++ Map.keys(agents)) ==
             Enum.sort(calls(StartTables, "spawn_api"))

    assert spawns[{Task.Supervisor, :async, 4}] == {:task, {:mfa, 1}}
    assert spawns[{:timer, :apply_after, 4}] == {:none, {:mfa, 1}}
  end

  test "a start through a supervisor is a supervisor call" do
    assert Starts.child_starts() == calls(StartTables, "child_start_api")
    assert Starts.child_starts() -- calls(ApiTables, "supervisor_call_api") == []
  end

  test "a checked result is of one fate, and its starts are start_api rows" do
    ignored = Starts.checked_results(:ignored)
    lost = Starts.checked_results(:lost)
    assert Enum.sort(ignored ++ lost) == Enum.sort(calls(StartTables, "checked_result_api"))
    assert ignored -- lost == ignored

    starts = for {_m, name, _a} = call <- ignored, name in [:start, :start_link], do: call
    # An Agent's start is a spawn, not a behaviour's start.
    assert Enum.reject(starts, &match?({Agent, _, _}, &1)) -- calls(ApiTables, "start_api") == []
  end

  test "a process module raises one class, and :erlang counts by its listed BIFs" do
    modules =
      for [mod, _scope, _raises] <- Tables.rows(StartTables)["process_api_module"], do: mod

    assert modules == Enum.uniq(modules)

    assert Enum.sort(Starts.raising_modules(:exit) ++ Starts.raising_modules(:error)) ==
             Enum.sort(Enum.map(modules, &Tables.module/1))

    assert :erlang in Starts.raising_modules(:error)
    refute :erlang in Starts.process_modules()

    assert Starts.process_modules() ==
             (Starts.raising_modules(:exit) ++ Starts.raising_modules(:error)) -- [:erlang]

    assert :spawn_link in Starts.process_bifs()
    assert :start_child in Starts.start_function_names()
  end

  test "a map child spec reads every starting behaviour but :supervisor" do
    assert Starts.starting_behaviours(:tuple) -- Starts.starting_behaviours(:map) == [:supervisor]
    assert Starts.starting_behaviours(:map) -- Starts.starting_behaviours(:tuple) == []
  end

  test "a task is started under a Task.Supervisor by the operations the rules name" do
    assert Starts.task_supervisor_starts() ==
             [:start_child, :async, :async_nolink, :async_stream, :async_stream_nolink]
  end
end
