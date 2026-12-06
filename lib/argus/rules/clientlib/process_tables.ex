defmodule Argus.Rules.Clientlib.ProcessTables do
  @moduledoc """
  What the host's walks know of the calls that act on a process or a
  registered name, as facts: the lookups of a name and what they
  answer, the calls that stop or probe a process, the operations on a
  task, how a call fails when its process is not there.

  The calls the rules join are in `Argus.Rules.Clientlib.ApiTables`
  (`sync_call_api`, `async_cast_api`, `exit_api`, `monitor_api`,
  `link_api`). The relations here are what the host alone asks, but
  for `process_stop_api`, which the shutdown rules join as well; and
  where a walk's list was those tables' calls and more, only the more
  is stated here. The host's views are generated from the facts when
  argus is compiled (`Argus.ProcessTable`), and a fact a package adds
  does not reach them.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both. A position is 0-based.
  """

  use Herbrand.Rules, library: true

  @doc """
  How a call fails when the process it is handed is `nil`, the answer
  of a lookup that found no name (`Argus.Extractors.ProcessRegistry`),
  for the calls the other tables do not say it of: a BIF given it
  raises (`error`: badarg, and Elixir's `Process` functions a
  FunctionClauseError), and a stop or a `:sys` call exits with
  `:noproc` (`exit`), as `:gen.call` under every behaviour's does. A
  call is named by its module and function at every arity.

  The synchronous calls exit so too, the casts drop the message and a
  monitor answers with a `:DOWN`: those are the calls of
  `sync_call_api`, `async_cast_api` and `monitor_api`, read from
  there. `Agent.cast` drops its message (`none`) and is stated here:
  `async_cast_api` does not hold it.
  """
  relation nil_target_api(mod: symbol, name: symbol, fails: symbol)

  facts nil_target_api: [
          {":erlang", "send", "error"},
          {":erlang", "process_info", "error"},
          {":erlang", "link", "error"},
          {":erlang", "unlink", "error"},
          {":erlang", "exit", "error"},
          {":erlang", "is_process_alive", "error"},
          {":erlang", "group_leader", "error"},
          {":erlang", "suspend_process", "error"},
          {":erlang", "resume_process", "error"},
          {":erlang", "register", "error"},
          {":erlang", "garbage_collect", "error"},
          {"Process", "send", "error"},
          {"Process", "info", "error"},
          {"Process", "link", "error"},
          {"Process", "unlink", "error"},
          {"Process", "exit", "error"},
          {"Process", "alive?", "error"},
          {"Process", "group_leader", "error"},
          {"Process", "register", "error"},
          {"GenServer", "stop", "exit"},
          {":gen_server", "stop", "exit"},
          {":gen_statem", "stop", "exit"},
          {":gen", "call", "exit"},
          {":proc_lib", "stop", "exit"},
          {":sys", "get_state", "exit"},
          {":sys", "get_status", "exit"},
          {"Agent", "cast", "none"}
        ]

  @doc """
  A call the host reads a lookup, a claim or a release of a registered
  name from (`Argus.Extractors.ProcessRegistry`): the lookups and
  registrations, and the starts that take a name. A shared-state site
  to `Argus.Extractors.Dependence`.
  """
  relation name_site_api(mod: symbol, name: symbol, arity: number)

  facts name_site_api: [
          {"Process", "whereis", 1},
          {":erlang", "whereis", 1},
          {"GenServer", "whereis", 1},
          {"Process", "registered", 0},
          {":erlang", "registered", 0},
          {"Registry", "lookup", 2},
          {"Process", "register", 2},
          {":erlang", "register", 2},
          {"Process", "unregister", 1},
          {":erlang", "unregister", 1},
          {"Registry", "register", 3},
          {"GenServer", "start_link", 3},
          {"GenServer", "start", 3},
          {":gen_server", "start_link", 4},
          {":gen_server", "start", 4},
          {"GenStateMachine", "start_link", 3},
          {"GenStateMachine", "start", 3},
          {":gen_statem", "start_link", 4},
          {":gen_statem", "start", 4},
          {"Supervisor", "start_link", 2},
          {"Supervisor", "start_link", 3},
          {":supervisor", "start_link", 3},
          {":gen_event", "start_link", 1},
          {":gen_event", "start_link", 2},
          {":gen_event", "start", 1},
          {":gen_event", "start", 2},
          {"Agent", "start_link", 2},
          {"Agent", "start_link", 4},
          {"Agent", "start", 2},
          {"Agent", "start", 4},
          {"DynamicSupervisor", "start_child", 2},
          {"Supervisor", "start_child", 2},
          {":supervisor", "start_child", 2},
          {"DynamicSupervisor", "start_link", 1},
          {"DynamicSupervisor", "start_link", 3},
          {"ExUnit.Callbacks", "start_supervised", 1},
          {"ExUnit.Callbacks", "start_supervised", 2},
          {"ExUnit.Callbacks", "start_supervised!", 1},
          {"ExUnit.Callbacks", "start_supervised!", 2}
        ]

  @doc """
  A lookup of a name whose answer the host follows to the process
  registered under it (`Argus.Extractors.TermFlow`), by the registry
  the name lives in: `local`, `global`, a `registry` (`Registry`'s
  `:via` lookup), or `any` for `GenServer.whereis/1`, which takes a
  name of every form.
  """
  relation name_lookup_api(mod: symbol, name: symbol, arity: number, registry: symbol)

  facts name_lookup_api: [
          {"GenServer", "whereis", 1, "any"},
          {"Process", "whereis", 1, "local"},
          {"Registry", "whereis_name", 1, "registry"},
          {":erlang", "whereis", 1, "local"},
          {":global", "whereis_name", 1, "global"}
        ]

  @doc """
  A call whose answer may be a pid of another node, and how the answer
  holds it: the `pid` itself, a `{pid, meta}` `pair`, a list of pids
  (`list`) or of pairs (`pairs`). A cluster-wide registry answers with
  whichever node's process holds the name, and a process group with
  every node's members.
  """
  relation remote_answer_api(mod: symbol, name: symbol, arity: number, holds: symbol)

  facts remote_answer_api: [
          {"Horde.Registry", "lookup", 2, "pairs"},
          {"Horde.Registry", "whereis_name", 1, "pid"},
          {"Swarm", "members", 1, "list"},
          {"Swarm", "whereis_name", 1, "pid"},
          {":global", "whereis_name", 1, "pid"},
          {":pg", "get_members", 1, "list"},
          {":pg", "get_members", 2, "list"},
          {":pg2", "get_members", 1, "list"},
          {":syn", "get_members", 1, "list"},
          {":syn", "lookup", 2, "pair"},
          {":syn", "members", 2, "pairs"},
          {":syn", "whereis", 1, "pid"},
          {":syn", "whereis_name", 1, "pid"}
        ]

  @doc "A registry of `{:via, registry, name}` names that spans nodes."
  relation remote_registry(mod: symbol)

  facts remote_registry: [{":global"}, {":syn"}, {"Horde.Registry"}, {"Swarm"}]

  @doc """
  A registration that takes a conflict resolver, which the registry
  calls with the name and the two pids that hold it on two nodes.
  """
  relation resolver_registration_api(mod: symbol, name: symbol, arity: number)

  facts resolver_registration_api: [
          {":global", "register_name", 3},
          {":global", "re_register_name", 3}
        ]

  @doc """
  A call that stops a process: a behaviour's stop of the process its
  argument `target` names, or a supervisor's `terminate_child` of the
  child's pid (a `Supervisor.terminate_child/2` of a child id names no
  process).
  """
  relation process_stop_api(mod: symbol, name: symbol, arity: number, target: number)

  facts process_stop_api: [
          {"Agent", "stop", 1, 0},
          {"Agent", "stop", 2, 0},
          {"Agent", "stop", 3, 0},
          {"DynamicSupervisor", "terminate_child", 2, 1},
          {"GenServer", "stop", 1, 0},
          {"GenServer", "stop", 2, 0},
          {"GenServer", "stop", 3, 0},
          {"Supervisor", "terminate_child", 2, 1},
          {":gen_server", "stop", 1, 0},
          {":gen_server", "stop", 3, 0},
          {":gen_statem", "stop", 1, 0},
          {":gen_statem", "stop", 3, 0},
          {":proc_lib", "stop", 1, 0},
          {":proc_lib", "stop", 3, 0},
          {":supervisor", "terminate_child", 2, 1}
        ]

  @doc "A call that removes the link between the calling process and the one its first argument names."
  relation unlink_api(mod: symbol, name: symbol, arity: number)

  facts unlink_api: [{"Process", "unlink", 1}, {":erlang", "unlink", 1}]

  @doc """
  A BIF that acts on a process of this node only, the pid its first
  argument, and raises badarg when handed a pid of another node.
  """
  relation process_probe_api(mod: symbol, name: symbol, arity: number)

  facts process_probe_api: [
          {":erlang", "is_process_alive", 1},
          {"Process", "alive?", 1},
          {":erlang", "process_info", 1},
          {":erlang", "process_info", 2},
          {"Process", "info", 1},
          {"Process", "info", 2},
          {":erlang", "garbage_collect", 1},
          {":erlang", "garbage_collect", 2},
          {":erlang", "suspend_process", 1},
          {":erlang", "suspend_process", 2},
          {":erlang", "resume_process", 1},
          {":erlang", "process_display", 2}
        ]

  @doc """
  An operation on a task the caller started, the task (or the tasks)
  its first argument, by what it does with it. The waits and the
  shutdown are the functions `task_collect` names
  (`Argus.Rules.Clientlib.RunsElsewhere`); `ignore` is here alone.
  """
  relation task_operation_api(mod: symbol, name: symbol, arity: number, operation: symbol)

  facts task_operation_api: [
          {"Task", "await", 1, "await"},
          {"Task", "await", 2, "await"},
          {"Task", "await_many", 1, "await_many"},
          {"Task", "await_many", 2, "await_many"},
          {"Task", "ignore", 1, "ignore"},
          {"Task", "shutdown", 1, "shutdown"},
          {"Task", "shutdown", 2, "shutdown"},
          {"Task", "yield", 1, "yield"},
          {"Task", "yield", 2, "yield"},
          {"Task", "yield_many", 1, "yield_many"},
          {"Task", "yield_many", 2, "yield_many"}
        ]

  @doc """
  A call whose answer is never `nil`: a pid, a port, a reference, a
  node (`Argus.Extractors.ProcessRegistry`). A lookup's answer
  compared with one asks a question of its own and checks nothing
  about a missing name.
  """
  relation never_nil_call_api(mod: symbol, name: symbol, arity: number)

  facts never_nil_call_api: [
          {"Kernel", "spawn", 1},
          {"Kernel", "spawn", 3},
          {"Kernel", "spawn_link", 1},
          {"Kernel", "spawn_link", 3},
          {"Port", "open", 2},
          {"Process", "group_leader", 0},
          {":erlang", "group_leader", 0},
          {":erlang", "make_ref", 0},
          {":erlang", "node", 0},
          {":erlang", "node", 1},
          {":erlang", "open_port", 2},
          {":erlang", "self", 0},
          {":erlang", "spawn", 1},
          {":erlang", "spawn", 2},
          {":erlang", "spawn", 3},
          {":erlang", "spawn", 4},
          {":erlang", "spawn_link", 1},
          {":erlang", "spawn_link", 2},
          {":erlang", "spawn_link", 3},
          {":erlang", "spawn_link", 4},
          {":erlang", "spawn_opt", 2},
          {":erlang", "spawn_opt", 3},
          {":erlang", "spawn_opt", 4},
          {":erlang", "spawn_opt", 5}
        ]

  @doc """
  A call whose failure is the state of something else: a process, a
  node, a port, a registered name (`Argus.Extractors.ErrorHandling.Boundary`).
  The premise is that the peer logged its own crash, and what reaches
  the caller is a dead peer, a timeout or a taken name. Two calls
  break it and are not here: `:erpc.call/4,5` hands the caller the
  remote function's own exception, and Elixir's
  `Supervisor.start_child/2` builds the child spec in the caller.
  """
  relation boundary_call_api(mod: symbol, name: symbol, arity: number)

  facts boundary_call_api: [
          {":proc_lib", "stop", 3},
          {":supervisor", "terminate_child", 2},
          {":gen_server", "stop", 3},
          {":gen_server", "call", 2},
          {":gen_server", "cast", 2},
          {"GenServer", "stop", 1},
          {"GenServer", "stop", 2},
          {"GenServer", "call", 3},
          {":erlang", "demonitor", 2},
          {":gen_fsm", "sync_send_event", 3},
          {":supervisor", "count_children", 1},
          {":supervisor", "delete_child", 2},
          {"Supervisor", "terminate_child", 2},
          {":gen_server", "call", 3},
          {"Supervisor", "delete_child", 2},
          {":gen_fsm", "sync_send_all_state_event", 2},
          {":erlang", "unlink", 1},
          {":gen_fsm", "send_all_state_event", 2},
          {":erlang", "send", 3},
          {":gen_fsm", "sync_send_event", 2},
          {":global", "send", 2},
          {":gen", "call", 4},
          {":erlang", "whereis", 1},
          {":gen_statem", "call", 3},
          {":erlang", "demonitor", 1},
          {":supervisor", "start_child", 2},
          {":gen_statem", "stop", 3},
          {":supervisor", "which_children", 1},
          {":erlang", "exit", 2},
          {":erlang", "exit", 3},
          {":erlang", "link", 2},
          {":gen", "stop", 1},
          {":gen", "stop", 3},
          {":erlang", "unregister", 1},
          {":gen_statem", "stop", 1},
          {":erlang", "monitor", 2},
          {":erlang", "monitor", 3},
          {"GenServer", "call", 2},
          {":erlang", "register", 2},
          {":gen_server", "stop", 1},
          {"Supervisor", "which_children", 1},
          {"Supervisor", "count_children", 1},
          {"GenServer", "stop", 3},
          {":gen_fsm", "send_event", 2},
          {":gen_statem", "cast", 2},
          {":gen_fsm", "sync_send_all_state_event", 3},
          {":erlang", "port_close", 1},
          {":gen", "call", 3},
          {":gen_statem", "call", 2},
          {":erlang", "send", 2},
          {":erlang", "link", 1},
          {":ets", "new", 2},
          {":proc_lib", "stop", 1},
          {"Supervisor", "restart_child", 2},
          {":supervisor", "restart_child", 2},
          {"GenServer", "cast", 2}
        ]
end
