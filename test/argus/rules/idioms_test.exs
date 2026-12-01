defmodule Argus.Rules.IdiomsTest do
  @moduledoc """
  Rules that say with a table or a shared relation what they once
  spelled out, answered on the reference engine over hand-written facts
  that fire each rule (`Argus.Test.Idioms`), so the claim does not rest
  on a project that happens to.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Idioms

  describe "callback_function" do
    setup do
      pairs = [
        {"init", 1},
        {"init", 2},
        {"handle_call", 3},
        {"handle_call", 2},
        {"handle_cast", 2},
        {"handle_info", 2},
        {"handle_info", 3},
        {"handle_continue", 2},
        {"handle_demand", 2},
        {"handle_params", 3},
        {"handle_async", 3},
        {"join", 3},
        {"join", 2},
        {"code_change", 3},
        {"helper", 2}
      ]

      defs =
        for {name, arity} <- pairs, mod <- ["Server", "Plain"] do
          [func: "#{mod}:#{name}/#{arity}", mod: mod, name: name, arity: arity, exported: 1]
        end

      rows =
        Idioms.solve(Idioms.Callbacks, %{
          "function_def" => defs,
          "implements_behaviour" => [[mod: "Server", behaviour: "GenServer"]]
        })

      %{rows: rows}
    end

    test "is function_def at each callback's name and arity", %{rows: rows} do
      # Whatever the module is: a rule that needs a behaviour asks for it.
      assert ["Plain", "handle_info", "Plain:handle_info/2"] in rows["callback_function"]
      # A function of a callback's name at another arity is a helper.
      refute Enum.any?(rows["callback_function"], &match?([_, _, "Server:handle_info/3"], &1))
      refute Enum.any?(rows["callback_function"], &match?([_, _, "Server:init/2"], &1))
    end

    test "gives state_setter the pairs it listed", %{rows: rows} do
      assert rows["state_setter"] == [
               ["Server", "Server:code_change/3"],
               ["Server", "Server:handle_call/3"],
               ["Server", "Server:handle_cast/2"],
               ["Server", "Server:handle_continue/2"],
               ["Server", "Server:handle_info/2"]
             ]
    end
  end

  describe "a spelled target that names no module" do
    setup do
      sites =
        for {target, index} <- Enum.with_index(["Srv", "dynamic", ":dynamic", "via:Registry"]) do
          [id: "F:f/0##{index}", caller_func: "F:f/0", callee_mod: target, timeout: {:ms, 5000}]
        end

      # A wrapper hands its first parameter to a call as the target, and
      # one caller spells each kind of target into it.
      # `via:Elsewhere` is a target no call or cast site holds: the test
      # of a spelling does not rest on an input holding it.
      origins =
        for {target, index} <-
              Enum.with_index(["Other", "dynamic", ":dynamic", "via:Registry", "via:Elsewhere"]) do
          [func: "W:w/1", pos: 0, caller: "G:g/0", site: "G:g/0##{index}", value: target]
        end

      rows =
        Idioms.solve(Idioms.Targets, %{
          "sync_call_site" => sites,
          "sync_call" => Enum.map(sites, &Keyword.take(&1, [:caller_func, :callee_mod])),
          "sync_call_timeout" =>
            Enum.map(sites, &Keyword.take(&1, [:caller_func, :callee_mod, :timeout])),
          "async_cast_site" =>
            Enum.map(sites, &Keyword.take(&1, [:id, :caller_func, :callee_mod])),
          "async_cast" => Enum.map(sites, &Keyword.take(&1, [:caller_func, :callee_mod])),
          "process_call_var" => [
            [id: "W:w/1#0", func: "W:w/1", api_kind: "call", source: {:param, 0}]
          ],
          "param_origin" => origins
        })

      %{rows: rows}
    end

    test "is no dependency, site, request or timeout", %{rows: rows} do
      assert rows["sync_dependency"] == [["F:f/0", "Srv"], ["G:g/0", "Other"]]
      assert rows["async_dependency"] == [["F:f/0", "Srv"]]
      assert rows["sync_dependency_timeout"] == [["F:f/0", "Srv", {:ms, 5000}]]
      assert rows["async_request_at"] == [["F:f/0", {:at, "F:f/0#0"}, "Srv", "any"]]
    end

    test "is none where a wrapper's caller spells it either", %{rows: rows} do
      assert rows["sync_site"] == [["F:f/0", "Srv", "F:f/0#0"], ["G:g/0", "Other", "G:g/0#0"]]

      assert rows["sync_request_at"] == [
               ["F:f/0", {:at, "F:f/0#0"}, "Srv", "any"],
               ["G:g/0", {:at, "G:g/0#0"}, "Other", "any"]
             ]
    end
  end

  describe "a site's clause, found inside a recursion" do
    setup do
      defs =
        for {func, mod, name, arity} <- [
              {"F:asks/0", "F", "asks", 0},
              {"G:init/1", "G", "init", 1}
            ] do
          [func: func, mod: mod, name: name, arity: arity, exported: 1]
        end

      sites =
        for index <- [1, 2] do
          [
            id: "F:asks/0##{index}",
            caller_func: "F:asks/0",
            callee_mod: "Srv",
            timeout: {:ms, 5000}
          ]
        end

      rows =
        Idioms.solve(Idioms.Clauses, %{
          "function_def" => defs,
          "sync_call_site" => sites,
          "sync_call" => [[caller_func: "F:asks/0", callee_mod: "Srv"]],
          "global_operation" => [
            [id: "G:init/1#1", func: "G:init/1"],
            [id: "G:init/1#2", func: "G:init/1"]
          ],
          "clause_call" => [
            [id: "F:asks/0#1", func: "F:asks/0", tag: "ping"],
            [id: "G:init/1#2", func: "G:init/1", tag: "sync"],
            [id: "G:init/1#2", func: "G:init/1", tag: "again"]
          ]
        })

      %{rows: rows}
    end

    test "is every tag of its clause, and \"any\" only where it is in none", %{rows: rows} do
      assert rows["site_clause"] == [
               ["F:asks/0", {:at, "F:asks/0#1"}, "ping"],
               ["F:asks/0", {:at, "F:asks/0#2"}, "any"]
             ]

      assert rows["clause_of"] == [
               ["G:init/1", {:at, "G:init/1#1"}, "any"],
               ["G:init/1", {:at, "G:init/1#2"}, "again"],
               ["G:init/1", {:at, "G:init/1#2"}, "sync"]
             ]
    end
  end

  describe "a table of constants read by a rule no project fires" do
    test "a catch expression covers every exception class" do
      rows =
        Idioms.solve(Idioms.Caught, %{
          "try_covers" => [[id: "F:f/0#1", func: "F:f/0", call: "F:f/0#2", kind: "catch"]]
        })

      assert rows["covered_by_catch"] ==
               for(class <- ~w[error exit throw], do: ["F:f/0#2", "F:f/0", "F:f/0#1", class])
    end

    test "a server nobody asks may be asked anything of each request kind, and an application's start is an entry" do
      defs =
        for mod <- ["App", "Lib"], {name, arity} <- [{"start", 2}, {"helper", 0}] do
          [func: "#{mod}:#{name}/#{arity}", mod: mod, name: name, arity: arity, exported: 1]
        end

      rows =
        Idioms.solve(Idioms.Concurrent, %{
          "function_def" => defs,
          "implements_behaviour" => [[mod: "App", behaviour: "Application"]],
          "call_edge" => [
            [caller: "App:start/2", callee: "App:helper/0"],
            [caller: "Lib:start/2", callee: "Lib:helper/0"]
          ],
          "server_process" => [[process: {:started, "server", "Srv"}, mod: "Srv"]]
        })

      # `start/2` of a module that is no application is no entry.
      assert rows["entry_reaches"] == [["App", "App:helper/0"]]
      assert rows["requested"] == [["Srv", "call", {:any}], ["Srv", "cast", {:any}]]
    end
  end

  describe "the uses of a pid the points-to stage publishes" do
    setup do
      %{
        calls: [
          [
            func: "F:f/0",
            anchor: "F:f/0#1",
            site: "F:f/0#1",
            api_kind: "call",
            process: {:started, "server", "S"}
          ],
          [
            func: "F:f/0",
            anchor: "F:f/0#2",
            site: "H:h/1#1",
            api_kind: "info",
            process: {:started, "server", "S"}
          ]
        ],
        signals: [
          [
            func: "F:f/0",
            anchor: "F:f/0#3",
            site: "F:f/0#3",
            signal: "monitor",
            process: {:started, "server", "S"}
          ]
        ]
      }
    end

    test "are one relation, signals included, for an analysis that includes signals.dl", ctx do
      rows =
        Idioms.solve(Idioms.Uses, %{"process_call" => ctx.calls, "process_signal" => ctx.signals})

      assert rows["pid_target"] == [
               ["F:f/0", "F:f/0#1", "F:f/0#1", "call", "server S"],
               ["F:f/0", "F:f/0#2", "H:h/1#1", "info", "server S"],
               ["F:f/0", "F:f/0#3", "F:f/0#3", "monitor", "server S"]
             ]

      # process_call holds no signal on this side of the stage either, so
      # what is derived from it alone does not.
      assert rows["call_target"] == [["F:f/0", "call", "server S"], ["F:f/0", "info", "server S"]]
    end

    test "are the calls, casts and sends alone for one that does not", ctx do
      rows = Idioms.solve(Idioms.Calls, %{"process_call" => ctx.calls})

      assert rows["pid_target"] == [
               ["F:f/0", "F:f/0#1", "F:f/0#1", "call", "server S"],
               ["F:f/0", "F:f/0#2", "H:h/1#1", "info", "server S"]
             ]

      assert rows["call_target"] == [["F:f/0", "call", "server S"], ["F:f/0", "info", "server S"]]
    end
  end
end
