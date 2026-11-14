defmodule Argus.ProcessTableTest do
  @moduledoc """
  The host's views of the calls that act on a process or a name
  (`Argus.ProcessTable`) are the facts of
  `Argus.Rules.Clientlib.ProcessTables` and of the signal tables the
  rules join, and the lists relate to those tables as their docs say.
  """

  use ExUnit.Case, async: true

  alias Argus.ProcessTable
  alias Argus.Rules.Clientlib.ApiTables
  alias Argus.Tables

  @tables Tables.rows(Argus.Rules.Clientlib.ProcessTables)

  defp calls(relation, module \\ Argus.Rules.Clientlib.ProcessTables),
    do: Enum.map(Tables.rows(module)[relation], &Tables.call/1)

  test "a signal is a row of the table of its kind, with that table's target" do
    signals = ProcessTable.signals()

    for [_m, _n, _a, target, _type, _options] = row <- Tables.rows(ApiTables)["monitor_api"] do
      assert signals[Tables.call(row)] == {"monitor", target}
    end

    assert signals[{:erlang, :exit, 2}] == {"exit", 0}
    refute Map.has_key?(signals, {:erlang, :exit, 1})
    assert signals[{Process, :link, 1}] == {"link", 0}
    assert signals[{Process, :unlink, 1}] == {"unlink", 0}
    assert signals[{Supervisor, :terminate_child, 2}] == {"stop", 1}

    by_kind = Enum.group_by(signals, fn {_call, {kind, _}} -> kind end, &elem(&1, 0))
    assert Enum.sort(by_kind["stop"]) == Enum.sort(calls("process_stop_api"))
    assert Enum.sort(by_kind["link"]) == Enum.sort(calls("link_api", ApiTables))
  end

  test "a call is named once among the calls that fail on a nil process" do
    named = for [mod, name, _fails] <- @tables["nil_target_api"], do: {mod, name}
    assert named == Enum.uniq(named)
    assert {GenServer, :call} in ProcessTable.nil_targets(:exit)
    assert Enum.uniq(ProcessTable.nil_targets(:exit)) == ProcessTable.nil_targets(:exit)
    # A monitor is named by the table of monitors, not here.
    assert {Process, :monitor} in ProcessTable.nil_targets(:none)
    assert {:erlang, :monitor} in ProcessTable.nil_targets(:none)
    refute Enum.any?(@tables["nil_target_api"], &match?([_mod, "monitor", _fails], &1))
    assert {:erlang, :send} in ProcessTable.nil_targets(:error)
  end

  test "a synchronous call exits on a nil process, and a cast or a monitor does not fail" do
    sync =
      for {mod, name, _arity} <- calls("sync_call_api", ApiTables),
          name != :multi_call,
          do: {mod, name}

    casts = for {mod, name, _arity} <- calls("async_cast_api", ApiTables), do: {mod, name}

    assert Enum.uniq(sync) -- ProcessTable.nil_targets(:exit) == []
    assert Enum.uniq(casts) -- ProcessTable.nil_targets(:none) == []
    assert {GenStage, :call} in ProcessTable.nil_targets(:exit)
    assert {GenStage, :cast} in ProcessTable.nil_targets(:none)
    refute {GenServer, :multi_call} in ProcessTable.nil_targets(:exit)

    # What the table adds to those: the stops, `:gen.call`, the `:sys`
    # calls, and the one cast `async_cast_api` does not hold.
    assert Enum.sort(ProcessTable.nil_targets(:exit) -- sync) == [
             {GenServer, :stop},
             {:gen, :call},
             {:gen_server, :stop},
             {:gen_statem, :stop},
             {:proc_lib, :stop},
             {:sys, :get_state},
             {:sys, :get_status}
           ]

    others = ProcessTable.nil_targets(:none) -- casts
    assert others -- [{Process, :monitor}, {:erlang, :monitor}] == [{Agent, :cast}]
  end

  test "a task's operations are the functions the rules collect a task with, and ignore" do
    collect = [
      "shutdown"
      | for([func] <- Tables.rows(Argus.Rules.Clientlib.RunsElsewhere)["task_wait"], do: func)
    ]

    operations = ProcessTable.task_operations() |> Map.values() |> Enum.uniq()
    assert Enum.sort(operations -- collect) == ["ignore"]
    assert collect -- operations == []
  end

  test "each view holds its relation's calls" do
    assert ProcessTable.name_sites() == calls("name_site_api")
    assert ProcessTable.probes() == calls("process_probe_api")
    assert ProcessTable.never_nil_calls() == calls("never_nil_call_api")
    assert ProcessTable.boundary_calls() == calls("boundary_call_api")
    assert ProcessTable.resolver_registrations() == calls("resolver_registration_api")
    assert ProcessTable.name_lookups()[{GenServer, :whereis, 1}] == :any
    assert ProcessTable.remote_answers()[{:syn, :lookup, 2}] == :pair
    assert :global in ProcessTable.remote_registries()
  end
end
