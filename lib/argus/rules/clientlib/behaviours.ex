defmodule Argus.Rules.Clientlib.Behaviours do
  @moduledoc """
  Canonical behaviour names across Erlang and Elixir. `implements_behaviour` uses
  inspect/1 strings, so GenServer and :gen_server differ. Rules should use
  `behaves_as(mod, canonical)` with the Elixir spelling.
  A module may declare a behaviour or be named as its callback module by a start
  (`started_as`). Both establish behaviour membership, including modules with no
  explicit declaration.
  """

  use Herbrand.Rules

  relation behaviour_alias(declared: module_name, canonical: symbol), private: true

  facts behaviour_alias: [
          {"GenServer", "GenServer"},
          {":gen_server", "GenServer"},
          {"gen_server", "GenServer"}
        ]

  facts behaviour_alias: [
          {"Supervisor", "Supervisor"},
          {":supervisor", "Supervisor"},
          {"supervisor", "Supervisor"}
        ]

  facts behaviour_alias: [
          {"GenStateMachine", "GenStateMachine"},
          {":gen_statem", "GenStateMachine"},
          {"gen_statem", "GenStateMachine"}
        ]

  facts behaviour_alias: [
          {"GenEvent", "GenEvent"},
          {":gen_event", "GenEvent"},
          {"gen_event", "GenEvent"}
        ]

  facts behaviour_alias: [
          {"Application", "Application"},
          {":application", "Application"},
          {"application", "Application"}
        ]

  # Erlang supervisor_bridge runs init/1 and terminate/2 in its own supervised process,
  # wrapping a subsystem with a separate lifecycle.
  facts behaviour_alias: [
          {":supervisor_bridge", ":supervisor_bridge"},
          {"supervisor_bridge", ":supervisor_bridge"}
        ]

  # Elixir-only behaviours are listed directly so behaves_as works without requiring an
  # Erlang equivalent.
  facts behaviour_alias: [
          {"GenStage", "GenStage"},
          {"Broadway", "Broadway"},
          {"Phoenix.LiveView", "Phoenix.LiveView"},
          {"Phoenix.Channel", "Phoenix.Channel"},
          {"Task", "Task"},
          {"Agent", "Agent"}
        ]

  # Wrappers exposing GenServer-style init, call, cast, and info callbacks. The same
  # blocking and reply-contract rules apply even if the wrapper internally uses another
  # loop.
  facts behaviour_alias: [
          {"Connection", "GenServer"},
          {"Postgrex.SimpleConnection", "GenServer"},
          {"Postgrex.ReplicationConnection", "GenServer"}
        ]

  relation behaves_as(mod: module_name, canonical: symbol)

  rule behaves_as(mod, canonical) do
    implements_behaviour(mod, declared)
    behaviour_alias(declared, canonical)
  end

  # Preserve behaviour names absent from the alias table so custom behaviours remain
  # queryable through behaves_as.
  rule behaves_as(mod, declared) do
    implements_behaviour(mod, declared)
    not behaviour_alias(declared: declared)
  end

  rule behaves_as(mod, canonical) do
    started_as(mod, named)
    behaviour_alias(named, canonical)
  end

  rule behaves_as(mod, named) do
    started_as(mod, named)
    not behaviour_alias(declared: named)
  end

  @doc """
  Behaviour properties: `loop` owns a mailbox callback loop; `gen_server_like` uses
  GenServer's reply contract; `terminating` runs terminate/2,3. Any listed kind
  identifies a process behaviour, including supervisor_bridge, whose only kind is
  terminating.
  """
  relation process_behaviour(canonical: symbol, kind: symbol)

  facts process_behaviour: [
          {"GenServer", "loop"},
          {"GenStateMachine", "loop"},
          {"GenEvent", "loop"},
          {"GenStage", "loop"},
          {"Broadway", "loop"},
          {"Supervisor", "loop"},
          {"Phoenix.LiveView", "loop"},
          {"Phoenix.LiveComponent", "loop"},
          {"Phoenix.Channel", "loop"}
        ]

  facts process_behaviour: [{"GenServer", "gen_server_like"}, {"GenStage", "gen_server_like"}]

  fact process_behaviour(":supervisor_bridge", "terminating")

  facts process_behaviour: [
          {"GenServer", "terminating"},
          {"GenStage", "terminating"},
          {"GenStateMachine", "terminating"},
          {"GenEvent", "terminating"},
          {"Broadway", "terminating"},
          {"Phoenix.LiveView", "terminating"}
        ]

  @doc """
  Behaviours such as supervisor_bridge set trap_exit before init/1, allowing supervisor
  shutdown to invoke terminate/2.
  """
  relation behaviour_traps_exits(canonical: symbol)

  fact behaviour_traps_exits(":supervisor_bridge")

  @doc """
  A gen_statem: its state functions and its data are the process
  points-to's and the mailbox rules' (`Argus.Rules.Clientlib.ProcessStatem`,
  `Argus.Rules.Clientlib.ProcessKind`).
  """
  relation statem_process(mod: module_name)

  rule statem_process(mod), do: behaves_as(mod, "GenStateMachine")
end
