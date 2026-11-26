defmodule Argus.Rules.Clientlib.RunsElsewhere do
  @moduledoc """
  Execution edges leaving the caller's stack: spawned/task/agent bodies and funs stored
  or registered for later. SameProcess walks stop at these edges. Derived from starts
  and the call graph independently of points-to. Requires `Argus.Rules.Clientlib.Imports`.
  Known limit: a fun embedded in a term may run synchronously, but fun_handed cannot
  follow it through that term and treats it as stored.
  """

  use Herbrand.Rules

  @doc """
  Classify fun execution as detached or deferred unless func also calls the target
  directly. Follow helpers receiving a fun and starting a process with it. A sole
  unassigned closure may stand for an unresolved process-start argument; a closure
  explicitly passed to another call does not.
  Registrar-only or unpassed funs count as deferred. async_stream funs and unknown
  higher-order consumers remain on the caller's wait path. A fun is one func builds
  (stage 0's fun_built: a closure or a local capture) or hands on (fun_ref).
  `starts_a_process` identifies non-server starts that run the supplied function.
  """
  relation starts_a_process(call: instr_id)

  rule starts_a_process(call) do
    process_start(id: call, kind: kind)
    kind != "server"
  end

  relation runs_elsewhere(func: func_id, callee: func_id)

  # Started on here, and handed to no call that may run it here: a fun
  # handed both to `Task.start/1` and to a helper that calls it runs on
  # this stack too.
  rule runs_elsewhere(f, g) do
    process_start(func: f, kind: kind, runs: {:runs_function, g})
    kind != "server"
    not runs_beside_start(f, g)
    not call_instr(func: f, callee: g)
    not calls_fun(f)
  end

  @doc """
  func hands g to a call that may run it on func's stack, and that is not
  the start of a process on it.
  """
  relation runs_beside_start(func: func_id, fun: func_id), private: true

  rule runs_beside_start(f, g) do
    fun_handed(id: id, caller: f, callee: g)
    not starts_a_process(id)
    call_site(id: id, callee_mod: mod, callee_func: name, arity: arity)
    h = {:mfa, mod, name, arity}
    not fun_sink(callee: h)
  end

  @doc """
  A function may both start a fun elsewhere and invoke it inline. Preserve
  compiler-resolved direct calls to the closure as same-stack edges.
  """
  relation calls_fun(func: func_id), private: true

  rule calls_fun(f), do: dynamic_call(caller: f, kind: "call_fun")

  # Handed to a helper that starts a process on the fun it is handed, and
  # to no call that may run it here.
  rule runs_elsewhere(f, g) do
    fun_handed_to(f, g, h)
    fun_sink(h, "start")
    not runs_handed(f, g)
    not call_instr(func: f, callee: g)
  end

  # The only closure func builds into a term, beside a start whose fun is
  # not known.
  rule runs_elsewhere(f, g) do
    hands_funs_off(f)
    held_closure(f, g)
    count(held_closure(f, h)) == 1
    not call_instr(func: f, callee: g)
  end

  # A retained function is not run here if no consumer may invoke it inline. Functions
  # handed to process starts are already handled above.
  rule runs_elsewhere(f, g) do
    fun_edge(f, g)
    not runs_handed(f, g)
    not call_instr(func: f, callee: g)
    not calls_fun(f)
  end

  @doc """
  A fun func builds, or one it hands on (fun_ref). A local capture
  (`&start_transport/3`) is a fun value as a closure is: kept as a
  Keyword.get default, it runs when something calls it, not here.
  """
  relation fun_edge(func: func_id, fun: func_id), private: true

  rule fun_edge(f, g), do: fun_built(f, g)
  rule fun_edge(f, g), do: fun_ref(f, g)

  @doc """
  Known fun consumers either start a process ("start") or register the fun for later
  execution elsewhere ("keep"). Unknown consumers may invoke it on the caller's stack.
  """
  relation fun_sink(callee: func_id, how: symbol)

  rule fun_sink(h, "start") do
    process_start(func: h, kind: kind, runs: {:runs_dynamic})
    kind != "server"
  end

  facts fun_sink: [
          {{:mfa, ":telemetry", "attach", 4}, "keep"},
          {{:mfa, ":telemetry", "attach_many", 4}, "keep"},
          {{:mfa, ":persistent_term", "put", 2}, "keep"},
          {{:mfa, "Process", "put", 2}, "keep"},
          {{:mfa, ":erlang", "put", 2}, "keep"},
          {{:mfa, "Application", "put_env", 3}, "keep"},
          {{:mfa, "Application", "put_env", 4}, "keep"},
          {{:mfa, ":application", "set_env", 3}, "keep"},
          {{:mfa, ":application", "set_env", 4}, "keep"}
        ]

  @doc "func hands g to a call that may run it on func's stack."
  relation runs_handed(func: func_id, fun: func_id), private: true

  rule runs_handed(f, g) do
    fun_handed_to(f, g, h)
    not fun_sink(callee: h)
  end

  @doc "A fun func builds and hands to no call: into a term."
  relation held_closure(func: func_id, closure: func_id), private: true

  rule held_closure(f, g) do
    hands_funs_off(f)
    fun_built(f, g)
    not fun_handed_to(caller: f, fun: g)
  end

  relation hands_funs_off(func: func_id)

  rule hands_funs_off(f) do
    process_start(func: f, kind: kind, runs: {:runs_dynamic})
    kind != "server"
  end

  # A child spec built around a fun (`start: {Task, :start_link, [fn ->
  # ... end]}`) runs it in the child.
  rule hands_funs_off(f) do
    call_site(caller: f, callee_mod: m, callee_func: "start_child")
    (m = "Supervisor") or (m = "DynamicSupervisor")
  end

  # Awaited task work still runs in another process, but holds the caller. Wait analyses
  # may cross this boundary through `awaits_task(func, start, runs)`: `func` waits on the
  # task started at `start`, which runs `runs`. Argus.Rules.Clientlib.StagedProcesses derives it
  # from the task's handle, wherever it was started.

  @doc """
  Reply-producing task APIs send `{ref, result}` and :DOWN. Linked variants can also
  crash the caller or deliver :EXIT when it traps. Unlinked variants leave replies and
  monitors to the caller. Fire-and-forget start APIs are excluded.
  """
  relation task_start_api(mod: module_name, func: symbol, link: symbol)

  facts task_start_api: [
          {"Task", "async", "linked"},
          {"Task.Supervisor", "async", "linked"},
          {"Task.Supervisor", "async_nolink", "unlinked"}
        ]

  @doc """
  Task.Supervisor operations start one task per call ("one") or a bounded stream
  ("stream"). Each stream enumerator runs at most max_concurrency tasks at once and
  waits for each result.
  """
  relation task_supervisor_operation(operation: symbol, how: symbol)

  facts task_supervisor_operation: [
          {"start_child", "one"},
          {"async", "one"},
          {"async_nolink", "one"},
          {"async_stream", "stream"},
          {"async_stream_nolink", "stream"}
        ]

  @doc """
  Task waits block until the task returns or the wait expires. Exclude Task.shutdown,
  which stops the task.
  """
  relation task_wait(func: symbol)

  facts task_wait: [{"await"}, {"await_many"}, {"yield"}, {"yield_many"}]

  @doc """
  Task reply consumers include waits and Task.shutdown. Shutdown also flushes the
  stopped task's reply or DOWN.
  """
  relation task_collect(func: symbol)

  rule task_collect(w), do: task_wait(w)
  fact task_collect("shutdown")

  # ── The edges a walk follows (`Argus.Rules.Clientlib.Reach`) ─────────
  #
  # Each is inline: a walk over one reads the relations below directly, and
  # none is a relation of its own.

  @doc """
  `func` runs `callee` on its own stack: a call, closure or fun-reference edge that
  does not leave the process (runs_elsewhere).
  """
  relation own_stack_edge(func: func_id, callee: func_id), inline: true

  rule own_stack_edge(f, g) do
    call_edge(f, g)
    not runs_elsewhere(f, g)
  end

  @doc "A call-graph edge between two functions of one module."
  relation same_module_edge(func: func_id, callee: func_id), inline: true

  rule same_module_edge(f, g) do
    call_edge(f, g)
    function_def(func: f, mod: m)
    function_def(func: g, mod: m)
  end

  @doc """
  `own_stack_edge` inside one module: a server's own stack, without the closures it
  hands to tasks, spawns or registrars, whose receives and monitors belong to other
  execution contexts.
  """
  relation same_module_own_stack_edge(func: func_id, callee: func_id), inline: true

  rule same_module_own_stack_edge(f, g) do
    own_stack_edge(f, g)
    function_def(func: f, mod: m)
    function_def(func: g, mod: m)
  end
end
