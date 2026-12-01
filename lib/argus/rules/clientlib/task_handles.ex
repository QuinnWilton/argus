defmodule Argus.Rules.Clientlib.TaskHandles do
  @moduledoc """
  Where a task's handle goes — derived in the points-to stage, from what each
  source may point to, and staged for the analyses (`Argus.Rules.Clientlib.StagedProcesses`).

  A Task.async (or Task.Supervisor.async/async_nolink) start allocates a
  process, and the %Task{} it answers holds it under :pid (TermFlow). The
  handle is that term, or any term holding it: a list of tasks, a tuple, a
  server's state. It is handled where a Task operation is handed a term
  holding it (task_operation_var), and it escapes where value flow stops
  following it: handed to code no summary describes (unmodeled_use, or a
  function the program does not define), enumerated as a map or tuple,
  answered to a caller outside the program, or resolved
  field-insensitively by the selective stage. A task neither handled nor escaped is one whose every use
  value flow saw, and none of them handles it.

  Included by `Argus.Rules.Clientlib.PointsToStage`, with `Argus.Rules.Clientlib.Processes`,
  `Argus.Rules.Clientlib.RunsElsewhere` and `Argus.Rules.Clientlib.HubObjects`.
  """

  use Herbrand.Rules

  # task_handled and task_escapes, which the stage publishes, are
  # declared there and derived here.
  include Argus.Rules.Staged.PointsTo

  @doc "A task process: a start the Task API answers a %Task{} for."
  relation task_process(process: object), private: true

  rule task_process(p) do
    process_start(id: id, func: f, process: p, kind: "spawn")
    call_site(id: id, caller: f, callee_mod: m, callee_func: a)
    task_start_api(mod: m, func: a)
  end

  @doc """
  The %Task{} a start answers (TermFlow names it by the start's site), or a
  term holding it. The task's pid alone is no handle: nothing can await it.
  """
  relation task_handle(object: object, process: object), private: true

  rule task_handle(o, p) do
    task_process(p)
    process_start(id: id, process: p)
    o = {:alloc, id}
    term_allocation(term: o, shape: "map")
  end

  rule task_handle(o, p) do
    field_points_to(term: o, object: x)
    task_handle(x, p)
  end

  # task_handled.
  rule task_handled(func: f, site: id, operation: op, process: p) do
    task_operation_var(id: id, func: f, operation: op, source: s)
    var_points_to(func: f, source: s, object: x)
    task_handle(x, p)
  end

  output task_handled, file: "task_handled.facts"

  # task_escapes.
  rule task_escapes(p) do
    unmodeled_use(func: f, source: s)
    var_points_to(func: f, source: s, object: x)
    task_handle(x, p)
  end

  # A call into a function the program does not define: a module not
  # analyzed, or one only the runtime loads.
  rule task_escapes(p) do
    call_arg_var(caller: f, callee: g, via: "call", source: s)
    not function_def(func: g)
    var_points_to(func: f, source: s, object: x)
    task_handle(x, p)
  end

  # An unknown-key read of a map holding it under a literal key: the read follows only
  # the map's unknown-key field (Argus.Rules.Clientlib.Processes), so what it may return goes
  # unfollowed. TermFlow records the same for a map built where it is read (unmodeled_use).
  rule task_escapes(p) do
    field_load(func: f, field: "*", source: s)
    var_points_to(func: f, source: s, object: o)
    term_shape(term: o, kind: "map")
    field_points_to(o, sel, x)
    sel != "*"
    sel != "@key"
    task_handle(x, p)
  end

  # Answered to a caller outside the program.
  rule task_escapes(p) do
    answers_outside(g)
    returns_all(g, x)
    task_handle(x, p)
  end

  # A server callback's answer: its state is the next callback's
  # (Argus.Rules.Clientlib.Processes's state_points_to), anything else in it — a reply — leaves.
  rule task_escapes(p) do
    state_out(func: g)
    returns_all(g, t)
    term_shape(term: t, kind: "tuple", tag: tag, arity: n)
    state_slot(tag, n, sel)
    field_points_to(t, other, x)
    other != sel
    task_handle(x, p)
  end

  # The selective stage resolved the task field-insensitively: what holds
  # it is not known exactly (Argus.Rules.Clientlib.HubObjects).
  rule task_escapes(p) do
    task_process(p)
    hub_object(p)
  end

  output task_escapes, file: "task_escapes.facts"

  @doc """
  A function whose answer goes to a caller value flow does not see.

  An exported function the program never calls, whose every way out hands back
  a call's answer (answers_call, the must-return relation): its callers are
  outside the program. One the program calls hands its answer to those calls,
  which value flow follows, and one handing back something else on some way out
  leaves a task it started there to nobody. A server callback's answer is the
  server's (above).

  A fun run where no element_fun row says what its answer becomes.
  """
  relation answers_outside(func: func_id), private: true

  rule answers_outside(g) do
    function_def(func: g, exported: 1)
    not state_out(func: g)
    not called_in_program(g)
    answers_call(func: g)
  end

  rule answers_outside(g) do
    closure_def(closure_func: g)
    not element_fun(fun: g)
  end

  rule answers_outside(g) do
    fun_handed(id: id, caller: f, callee: g)
    not element_fun(id: id, caller: f, fun: g)
  end

  relation called_in_program(func: func_id), private: true

  rule called_in_program(g) do
    call_edge(f, g)
    f != g
  end
end
