defmodule Argus.Rules.CallbackReadersTest do
  @moduledoc """
  Rules that read `callback_function` where they named a callback by
  `function_def` with a constant name and arity, and that no saved fact
  set fires: each on the reference engine over a handful of hand-made
  facts, with a function of the callback's name and another arity
  beside the callback, which the rule must pass over.

  The programs are small rule modules that include the library as an
  analysis does, defined here.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Idioms

  defp def_row(mod, name, arity),
    do: [func: "#{mod}:#{name}/#{arity}", mod: mod, name: name, arity: arity, exported: 1]

  defmodule Servers do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Clientlib.Imports
    include Argus.Rules.Clientlib.Otp

    output unlisted_server
    output gen_server_like
  end

  defmodule Clauses do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Clientlib.Imports
    include Argus.Rules.Clientlib.Otp
    include Argus.Rules.Clientlib.ProcessStatem
    include Argus.Rules.Clientlib.Runs

    output otp_callback
    output clause_callback
  end

  defmodule Traps do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Clientlib.Imports
    include Argus.Rules.Clientlib.Otp
    include Argus.Rules.Clientlib.ProcessStatem
    include Argus.Rules.Clientlib.Order
    include Argus.Rules.Clientlib.Trapping

    output module_traps
  end

  defmodule Starts do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Clientlib.Imports
    include Argus.Rules.Clientlib.Otp
    include Argus.Rules.Clientlib.ProcessStatem
    include Argus.Rules.Clientlib.RequestEntry
    include Argus.Rules.Clientlib.Concurrency

    output starts_at
    output starts_elsewhere
  end

  defmodule OwnStarts do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Analyses.Ets

    output own_start
  end

  defmodule Sockets do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Clientlib.Imports
    include Argus.Rules.Clientlib.Otp
    include Argus.Rules.Clientlib.RequestEntry
    include Argus.Rules.Clientlib.SocketActivation
    include Argus.Rules.Clientlib.RequestSocket

    output request_entry
  end

  describe "a module of an unlisted behaviour with server handlers" do
    test "is like a gen_server where it has handle_call/3, and not for a handle_call of another arity" do
      rows =
        Idioms.solve(Servers, %{
          "implements_behaviour" => [
            [mod: "Three", behaviour: "My.Custom"],
            [mod: "Two", behaviour: "My.Custom"]
          ],
          "function_def" => [def_row("Three", "handle_call", 3), def_row("Two", "handle_call", 2)]
        })

      # Both have a server-shaped handler by name; one answers requests
      # as a gen_server does.
      assert rows["unlisted_server"] == [["Three"], ["Two"]]
      assert rows["gen_server_like"] == [["Three"]]
    end
  end

  describe "a LiveView's handle_async" do
    test "is a clause callback of kind async at arity 3 alone" do
      rows =
        Idioms.solve(Clauses, %{
          "implements_behaviour" => [[mod: "Live", behaviour: "Phoenix.LiveView"]],
          "function_def" => [
            def_row("Live", "handle_async", 3),
            def_row("Live", "handle_async", 2)
          ]
        })

      # The behaviour's callback is matched by name at any arity, and
      # the clause callback is the one LiveView calls.
      assert ["Live:handle_async/2", "Live", "handle_async", "Phoenix.LiveView"] in rows[
               "otp_callback"
             ]

      assert rows["clause_callback"] == [["Live", "Live:handle_async/3", "async"]]
    end
  end

  describe "a behaviour that traps exits before init/1" do
    test "makes its module trap, with init/1 the witness" do
      rows =
        Idioms.solve(Traps, %{
          "implements_behaviour" => [
            [mod: "Bridge", behaviour: ":supervisor_bridge"],
            [mod: "Plain", behaviour: "GenServer"]
          ],
          "function_def" => [
            def_row("Bridge", "init", 1),
            def_row("Bridge", "init", 2),
            def_row("Plain", "init", 1)
          ]
        })

      assert rows["module_traps"] == [["Bridge:init/1", "Bridge"]]
    end
  end

  describe "a state field init/1 returns" do
    test "starts at its value where every return agrees, and elsewhere where two differ" do
      rows =
        Idioms.solve(Starts, %{
          "function_def" => [def_row("Srv", "init", 1), def_row("Srv", "init", 2)],
          "state_return" => [
            [func: "Srv:init/1", clause: {:tag, "1"}, key: "mode", value: ":idle"],
            [func: "Srv:init/1", clause: {:tag, "2"}, key: "mode", value: ":busy"],
            [func: "Srv:init/1", clause: {:tag, "1"}, key: "count", value: "0"],
            [func: "Srv:init/1", clause: {:tag, "2"}, key: "count", value: "0"],
            # A helper named init, of another arity: no callback.
            [func: "Srv:init/2", clause: {:tag, "1"}, key: "other", value: "a"],
            [func: "Srv:init/2", clause: {:tag, "2"}, key: "other", value: "b"]
          ]
        })

      assert rows["starts_elsewhere"] == [["Srv", "mode", ":busy"], ["Srv", "mode", ":idle"]]
      assert rows["starts_at"] == [["Srv", "count", "0"]]
    end
  end

  describe "a supervisor_bridge's init/1" do
    test "starts the module's own process where it starts one on the module's code" do
      rows =
        Idioms.solve(OwnStarts, %{
          "implements_behaviour" => [[mod: "Bridge", behaviour: ":supervisor_bridge"]],
          "function_def" => [
            def_row("Bridge", "init", 1),
            def_row("Bridge", "init", 2),
            def_row("Bridge", "loop", 0),
            def_row("Bridge", "aside", 0)
          ],
          "process_start" => [
            [
              id: "Bridge:init/1#4",
              func: "Bridge:init/1",
              process: {:started, "spawn", "p1"},
              kind: "spawn",
              runs: "Bridge:loop/0"
            ],
            # Started by a helper named init of another arity: not the callback's.
            [
              id: "Bridge:init/2#4",
              func: "Bridge:init/2",
              process: {:started, "spawn", "p2"},
              kind: "spawn",
              runs: "Bridge:aside/0"
            ]
          ]
        })

      assert ["Bridge:loop/0", "Bridge"] in rows["own_start"]
      refute ["Bridge:aside/0", "Bridge"] in rows["own_start"]
    end
  end

  describe "a module that opens a socket whose activation is set at run time" do
    test "takes requests in its handle_info/2" do
      rows =
        Idioms.solve(Sockets, %{
          "function_def" => [
            def_row("Conn", "open", 0),
            def_row("Conn", "handle_info", 2),
            def_row("Conn", "handle_info", 3),
            def_row("Other", "handle_info", 2)
          ],
          "socket_active" => [
            [
              id: "Conn:open/0#2",
              func: "Conn:open/0",
              transport: "tcp",
              mode: {:says, "dynamic_active"}
            ]
          ]
        })

      entries = for [func, "raw_socket"] <- rows["request_entry"], do: func
      assert entries == ["Conn:handle_info/2"]
    end
  end
end
