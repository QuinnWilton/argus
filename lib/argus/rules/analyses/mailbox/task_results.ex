defmodule Argus.Rules.Analyses.Mailbox.TaskResults do
  @moduledoc """
  Uncollected linked-task messages

  Task.async and Task.Supervisor.async send reply and :DOWN messages to their starter.
  async_nolink messages are checked separately by unhandled_info.
  `task_result_defect`: a task never awaited, yielded while linked without exit
  trapping, or linked to a library caller.
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Mailbox.Shared

  relation task_result_defect(func: func_id, site: instr_id, kind: symbol)
  output task_result_defect

  # ── A task never awaited ──

  @doc """
  A linked task whose handle value flow follows to every use, none of which awaits,
  yields, shuts down or ignores it, and no matching server callback consumes its
  reply. The handle is followed wherever it goes — out of the closure a comprehension
  or an Enum callback starts it in, through lists and other terms, through calls and
  returns, into a server's state — and a task whose handle goes where value flow
  cannot follow (task_escapes, `Argus.Rules.Clientlib.TaskHandles`), such as an answer to a
  caller outside the program, is not reported. Partial handlers can crash; logging
  catch-alls discard the result.
  """
  relation unawaited_task(func: func_id, start: instr_id), private: true

  rule unawaited_task(func, start) do
    starts_linked_task(func, start)
    process_start(id: start, func: func, process: p)
    not task_handled(process: p)
    not task_escapes(p)
    not reply_taken(func)
  end

  rule task_result_defect(func, start, "never_awaited"), do: unawaited_task(func, start)

  @doc """
  `func`, or a function it calls, awaits, yields or shuts down a task
  (task_collect): any task, not only the one it starts.
  """
  relation collects_a_task(func: func_id), inline: true

  rule collects_a_task(func), do: await_reach.reaches(func)

  instance await_reach = BackwardSet, edge: call_edge

  rule await_reach.seed(func) do
    remote_call(caller: func, mod: "Task", func: w)
    task_collect(w)
  end

  @doc """
  A callback accepts the task reply: a reference-headed handle_info clause or
  task-collection call in the starter's module, or a matching handler in the server
  running the task start. Server handlers may also accept tuples of any tag, including
  gen_statem :info clauses.
  """
  relation reply_taken(func: func_id)

  rule reply_taken(f) do
    starts_linked_task(func: f)
    function_def(func: f, mod: m)
    callback_function(m, "handle_info", h)
    callback_ref_head(h, "handle_info")
  end

  rule reply_taken(f) do
    starts_linked_task(func: f)
    function_def(func: f, mod: m)
    callback_function(m, "handle_info", h)
    collects_a_task(h)
  end

  rule reply_taken(f) do
    starts_linked_task(func: f)
    task_runs_in(m, f)
    callback_function(m, "handle_info", h)
    takes_task_reply(h)
  end

  rule reply_taken(f) do
    starts_linked_task(func: f)
    task_runs_in(m, f)
    statem_info_open(mod: m, shape: "tuple")
  end

  relation task_runs_in(mod: module_name, func: func_id)

  rule task_runs_in(m, f) do
    starts_linked_task(func: f)
    server_side(m, f)
  end

  rule task_runs_in(m, f) do
    starts_linked_task(func: f)
    runs_in_server(m, f)
  end

  relation takes_task_reply(handler: func_id), inline: true

  rule takes_task_reply(h), do: callback_ref_head(h, "handle_info")

  rule takes_task_reply(h) do
    callback_open(func: h, callback: "handle_info", shape: "tuple", arity: 2)
  end

  rule takes_task_reply(h) do
    callback_open(func: h, callback: "handle_info", shape: "tuple", arity: -1)
  end

  # Yielding linked tasks
  #
  # Without exit trapping, a task crash kills the linked caller before yield can return
  # an exit result. Unlinked tasks support collecting such failures.

  @doc """
  Yielding on linked tasks does not protect a caller that is not trapping exits: a task
  crash kills it before yield can report the failure, and the code that expects that
  report is dead.
  """
  relation yield_on_linked_task(owner: func_id, start: instr_id), private: true

  rule yield_on_linked_task(owner, start) do
    starts_linked_task_in(owner, start)
    yields_on_task(owner: owner)
    expects_yield_exit(owner)
    not starts_trapping(start)
    task_can_fail(start)
  end

  @doc """
  The owner expects a yield to report a crashed task as `{:exit, reason}`: it or a
  closure it defines, a function it may hand the result to (redix#317's
  __collect_group_results__/1), or a caller it may hand the result back to, each with
  the closures they define, compares a term with :exit (compares_exit). Without that,
  `Task.yield(t, ms) || Task.shutdown(t)` taking only a reply or nil crashes with the
  task as Task.await would, and nothing is dead. The comparison is function-level, so
  one made for another value counts too.
  """
  relation expects_yield_exit(owner: func_id), private: true

  rule expects_yield_exit(owner) do
    yields_on_task(owner: owner)
    enclosing_function(g, owner)
    compares_exit(g)
  end

  # A callee of the owner's own code, not of the task's body, which runs in the task.
  rule expects_yield_exit(owner) do
    yields_on_task(owner: owner)
    enclosing_function(f, owner)
    not process_start(runs: {:runs_function, f})
    call_edge(f, callee)
    enclosing_function(g, callee)
    compares_exit(g)
  end

  rule expects_yield_exit(owner) do
    yields_on_task(owner: owner)
    call_edge(caller, owner)
    enclosing_function(g, caller)
    compares_exit(g)
  end

  @doc """
  The task started at `start` can exit abnormally, which the link carries
  to its caller. A body that only sends and receives (tm_mercury's stop
  task), that runs wholly under a handler taking every class (ash_onetime's
  safe_callback), or that makes one call reporting failure in its result
  (ash_hooks' :inet.gethostbyname/2) cannot. A start whose body is not
  known can.
  """
  relation task_can_fail(start: instr_id), private: true

  rule task_can_fail(start) do
    starts_linked_task(start: start)
    process_start(id: start, runs: runs)
    task_body_fails(f)
    runs = {:runs_function, f}
  end

  rule task_can_fail(start) do
    starts_linked_task(start: start)
    process_start(id: start, runs: runs)
    not runs_defined(runs)
  end

  rule task_can_fail(start) do
    starts_linked_task(start: start)
    not process_start(id: start)
  end

  @doc """
  Code a linked task runs that a raise can escape from: the function the
  task starts on, and the callees of its calls no catch-all covers
  (raise_source).
  """
  relation task_body(func: func_id), private: true

  rule task_body(f) do
    starts_linked_task(start: start)
    process_start(id: start, runs: runs)
    function_def(func: f)
    runs = {:runs_function, f}
  end

  rule task_body(g) do
    task_body(f)
    raise_source(f, {:callee, g})
    function_def(func: g)
  end

  @doc """
  A function of a task's body raises out of itself: an instruction of its
  own, a call through a fun, a library call that may raise, or a call to
  a function of the program that does.
  """
  relation task_body_fails(func: func_id), private: true

  rule task_body_fails(f) do
    task_body(f)
    raise_source(f, {:own_code})
  end

  rule task_body_fails(f) do
    task_body(f)
    raise_source(f, {:dynamic_callee})
  end

  rule task_body_fails(f) do
    task_body(f)
    raise_source(f, {:callee, g})
    not function_def(func: g)
    not raises_nothing(g)
  end

  rule task_body_fails(f) do
    task_body(f)
    raise_source(f, {:callee, g})
    task_body_fails(g)
  end

  rule task_result_defect(owner, start, "yield_linked"), do: yield_on_linked_task(owner, start)

  @doc """
  The linked task's owner is its starting function or the enclosing function of its
  starting closure, allowing collection outside an Enum callback to match the start.
  """
  relation starts_linked_task_in(owner: func_id, start: instr_id), private: true

  rule starts_linked_task_in(owner, start) do
    starts_linked_task(f, start)
    enclosing_function(f, owner)
    not closure_def(closure_func: owner)
  end

  @doc """
  `owner`, or a closure it defines, calls Task.yield or Task.yield_many
  at `site`.
  """
  relation yields_on_task(owner: func_id, site: instr_id), private: true

  rule yields_on_task(owner, id) do
    remote_call(id: id, caller: g, mod: "Task", func: "yield")
    enclosing_function(g, owner)
  end

  rule yields_on_task(owner, id) do
    remote_call(id: id, caller: g, mod: "Task", func: "yield_many")
    enclosing_function(g, owner)
  end

  @doc """
  The caller traps exits at the task start, through a preceding flag set or server
  callback context. A trapping module's client API does not imply its callers trap.
  """
  relation starts_trapping(start: instr_id), private: true

  rule starts_trapping(start) do
    starts_linked_task(f, start)
    flag_set_before(f, start) or (entered_trapping(f) and not cleared_before(start))
  end

  @doc "── Evidence: where a task is yielded ─────────────────────────────────"
  relation task_yield_site(func: func_id, kind: symbol, site: instr_id)
  output task_yield_site

  rule task_yield_site(owner, "yield_linked", id) do
    task_result_defect(func: owner, kind: "yield_linked")
    yields_on_task(owner, id)
  end

  # Linked tasks in library code
  #
  # A linked task can crash its caller; in an exit-trapping caller, even its normal exit
  # leaves an :EXIT message that Task.await does not consume. Check functions running in
  # their callers, including process-module client APIs. Exclude callbacks and
  # same-module code reached on the server's own stack.

  @doc """
  A library function starts a linked task in its caller's process and the program
  collects it, exposing that caller to exits. Answering the task to the caller instead
  (an escape: task_escapes) makes the link part of the explicit API result.
  """
  relation linked_task_in_library(owner: func_id, start: instr_id), private: true

  rule linked_task_in_library(owner, start) do
    starts_linked_task_in(owner, start)
    runs_in_callers(owner)
    process_start(id: start, process: p)
    task_handled(operation: op, process: p)
    task_collect(op)
    not task_escapes(p)
  end

  rule task_result_defect(owner, start, "linked_in_library") do
    linked_task_in_library(owner, start)
  end

  @doc """
  The task starts in the caller's process: its function is library code or a process
  module's client API, outside that module's server stack.
  """
  relation runs_in_callers(func: func_id), private: true

  rule runs_in_callers(func) do
    task_owner(func, mod)
    not behaviour_module(mod)
  end

  rule runs_in_callers(func) do
    task_owner(func, mod)
    process_behaviour_module(mod)
    not server_side(mod, func)
  end

  relation task_owner(func: func_id, mod: module_name), private: true

  rule task_owner(owner, mod) do
    starts_linked_task(func: f)
    enclosing_function(f, owner)
    function_def(func: owner, mod: mod)
  end
end
