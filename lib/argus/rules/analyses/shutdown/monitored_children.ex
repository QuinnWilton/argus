defmodule Argus.Rules.Analyses.Shutdown.MonitoredChildren do
  @moduledoc "══ Teardown that hurts a monitored child ═══════════════════════════"

  use Herbrand.Rules

  @doc """
  Stopping a monitored child

  A server stops a pid while retaining its monitor. The resulting :DOWN can enter
  crash-recovery logic and undo the deliberate stop. Require no release of that monitor
  on the path to the kill.
  """
  relation kills_monitored_child(mod: module_name, site: instr_id, kill_site: instr_id)
  output kills_monitored_child

  @doc """
  The server stops a monitored process without releasing its monitor. The resulting
  DOWN reaches the handler intended for unexpected crashes.
  """
  relation kill_of_monitored_child(mod: module_name, monitor: instr_id, kill: instr_id),
    private: true

  rule kill_of_monitored_child(mod, monitor, kill) do
    server_monitors(mod, monitor)
    server_kills(mod, kill)
    kills_what_it_monitors(monitor, kill)
    not released_with_kill(kill)
  end

  @doc """
  The monitor belongs to the server's stack. Monitors created in detached tasks or
  spawns belong to those processes instead.
  """
  relation server_monitors(mod: module_name, monitor: instr_id), private: true

  rule server_monitors(mod, monitor) do
    server_side(mod, f)
    monitor_call(id: monitor, func: f)
  end

  @doc """
  The server causes the stop, directly or through a spawned process, from a callback it
  lives on after. DOWN still goes to the server that owns the monitor. A stop
  terminate/2 alone makes is no such stop: the server exits once terminate/2 returns, so
  no callback ever sees the DOWN it causes.
  """
  relation server_kills(mod: module_name, kill: instr_id), private: true

  rule server_kills(mod, kill) do
    live_server_reach.reaches(mod, g)
    kill_call(kill, g)
  end

  # Same-module work the server's callbacks other than terminate cause, spawned closures
  # included.
  instance live_server_reach = Forward[root: module_name], edge: same_module_edge

  rule live_server_reach.root(mod, func) do
    process_entry(mod, func)
    not terminate_callback(func: func, mod: mod)
  end

  @doc """
  A stop of a process: a supervisor's terminate_child, and every call `process_stop_api`
  lists (`GenServer.stop`, and the stops of `Agent`, `:gen_server`, `:gen_statem` and
  `:proc_lib`, which are the same stop by other names).
  """
  relation kill_call(site: instr_id, func: func_id), private: true, inline: true

  rule kill_call(x, g), do: supervisor_call(id: x, func: g, operation: "terminate_child")

  rule kill_call(x, g) do
    remote_call(id: x, caller: g, mod: mod, func: name, arity: arity)
    process_stop_api(mod: mod, name: name, arity: arity)
  end

  @doc """
  Pair a kill with a monitor when their targets overlap or either is unresolved.
  Distinct resolved processes do not qualify, nor a stop of processes born after the
  pid the monitor watches (born_apart).
  """
  relation kills_what_it_monitors(monitor: instr_id, kill: instr_id), private: true

  rule kills_what_it_monitors(m, k) do
    signal_target(id: m, signal: "monitor", process: p)
    signal_target(id: k, signal: "stop", process: p)
  end

  rule kills_what_it_monitors(m, k) do
    monitor_call(id: m, func: f)
    kill_call(site: k)
    not signal_target(id: m, func: f, signal: "monitor")
    not born_apart(m, k)
  end

  rule kills_what_it_monitors(m, k) do
    monitor_call(id: m)
    kill_call(k, g)
    not signal_target(id: k, func: g, signal: "stop")
  end

  @doc """
  The monitor watches a pid init/1 is handed, and the kill stops only processes the
  server starts itself, on its own stack (volt's watcher: the owner from its options,
  and the file watchers it start_links). A process started once init/1 runs is not one
  its arguments already named. A kill whose target is unresolved stays paired.
  """
  relation born_apart(monitor: instr_id, kill: instr_id), private: true

  rule born_apart(m, k) do
    monitors_init_arg(m, mod)
    kill_call(k, g)
    signal_target(id: k, func: g, signal: "stop")
    not stops_unborn(k, mod)
  end

  @doc "The monitor in `mod`'s init/1 watches only what init/1's arguments hold."
  relation monitors_init_arg(monitor: instr_id, mod: module_name), private: true

  rule monitors_init_arg(m, mod) do
    init_function(mod, f)
    monitor_call(id: m, func: f)
    process_signal_var(id: m, func: f, signal: "monitor")
    not monitor_beyond_init_arg(m, f)
  end

  relation monitor_beyond_init_arg(monitor: instr_id, func: func_id), private: true

  rule monitor_beyond_init_arg(m, f) do
    init_function(func: f)
    process_signal_var(id: m, func: f, signal: "monitor", source: s)
    not init_arg_var(f, s)
  end

  @doc "A variable init/1 reads from its argument: the argument, or a field of it at any depth."
  relation init_arg_var(func: func_id, source: source), private: true

  rule init_arg_var(f, {:param, "0"}), do: init_function(func: f)

  rule init_arg_var(f, {:load, l}) do
    init_function(func: f)
    field_load(func: f, load: l, source: bs)
    init_arg_var(f, bs)
  end

  @doc "The kill may stop a process other than one `mod`'s server starts on its own stack."
  relation stops_unborn(kill: instr_id, mod: module_name), private: true

  rule stops_unborn(k, mod) do
    monitors_init_arg(mod: mod)
    kill_call(k, g)
    signal_target(id: k, func: g, signal: "stop", process: p)
    not born_on_server(mod, p)
  end

  @doc """
  `p` is started by a function on `mod`'s server stack and kept there
  (private_process): not a pid any caller handed the server.
  """
  relation born_on_server(mod: module_name, process: object), private: true

  rule born_on_server(mod, p) do
    private_process(process: p, func: g)
    server_side(mod, g)
  end

  @doc """
  A demonitor in the kill's function, a caller, a callee, or another function the caller
  calls in the same clause can release the monitor on that path. Unrelated callbacks and
  other clauses do not qualify.
  """
  relation released_with_kill(kill: instr_id), private: true

  rule released_with_kill(k) do
    kill_call(k, g)
    demonitor_call(func: g)
  end

  rule released_with_kill(k) do
    kill_call(k, g)
    call_edge(c, g)
    demonitor_call(func: c)
  end

  rule released_with_kill(k) do
    kill_call(k, g)
    call_edge(g, h)
    demonitor_call(func: h)
  end

  # The stop in one helper and the release in another, both called by the same clause
  # (Anubis's session server stops a task in one helper and forgets it, demonitoring, in
  # the next). Two clauses of one function are two paths: a release that only another
  # message reaches is not on the kill's.
  rule released_with_kill(k) do
    kill_call(k, g)
    released_beside(g)
  end

  @doc """
  A function calls `stops` and, in the same clause, a function that demonitors: by the
  tag both calls are reached under (`clause_call`), or with neither call under any.
  """
  relation released_beside(stops: func_id), private: true

  rule released_beside(g) do
    local_call(id: x, caller: c, target: g)
    local_call(id: y, caller: c, target: h)
    demonitor_call(func: h)
    clause_call(x, c, t)
    clause_call(y, c, t)
  end

  rule released_beside(g) do
    local_call(id: x, caller: c, target: g)
    local_call(id: y, caller: c, target: h)
    demonitor_call(func: h)
    not clause_call(id: x, func: c)
    not clause_call(id: y, func: c)
  end

  # The kill runs in a process the server spawns for it, in the closure handed to the
  # start or in what that closure calls: a demonitor in the function that hands the
  # closure off releases the monitor on that path (quickbeam's context demonitors its
  # worker with :flush, then stops it from a Task.start).
  rule released_with_kill(k) do
    kill_call(k, g)
    (c = g) or call_edge(c, g)
    runs_elsewhere(b, c)
    demonitor_call(func: b)
  end

  rule kills_monitored_child(mod, site, kill_site) do
    kill_of_monitored_child(mod, site, kill_site)
  end
end
