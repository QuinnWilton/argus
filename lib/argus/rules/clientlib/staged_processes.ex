defmodule Argus.Rules.Clientlib.StagedProcesses do
  @moduledoc """
  Points-to facts computed once by `Argus.Rules.PointsTo` and consumed by analyses, and the
  views analyses derive over them. The relations are declared in
  `Argus.Rules.Staged.PointsTo`; see `Argus.Rules.Clientlib.Processes` for how the stage derives
  them. `Argus.Rules.Clientlib.Sends` and `Argus.Rules.Clientlib.Signals` extend these staged rows
  without recomputing the fixpoint. Requires `Argus.Rules.Clientlib.Imports`;
  `Argus.Rules.Clientlib.Otp` includes this module.
  """

  use Herbrand.Rules

  # The stage's relations, each an input here: declared once, for the
  # stage and for its readers.
  include Argus.Rules.Staged.PointsTo

  # pid_use: the calls, casts and sends; Argus.Rules.Clientlib.Signals adds the signals.
  include Argus.Rules.Clientlib.PidUse

  @doc """
  `func` waits on the task started at `start`, which runs `runs`: an await, yield or
  await_many it makes is handed that task (see `Argus.Rules.Clientlib.RunsElsewhere`).
  """
  relation awaits_task(func: func_id, start: instr_id, runs: runs)

  rule awaits_task(f, start, g) do
    task_handled(func: f, operation: op, process: p)
    task_wait(op)
    process_start(id: start, process: p, kind: "spawn", runs: g)
  end

  # ── Derived here, over the staged rows ─────────────────────────────

  # pid_target, for a rule that asks about every kind of use.
  rule pid_target(func: f, anchor: a, site: id, kind: kind, process: p) do
    process_call(func: f, anchor: a, site: id, api_kind: kind, process: p)
  end

  @doc "`func` calls, casts or sends to `proc`, itself or through a helper."
  relation call_target(func: func_id, api_kind: symbol, process: object)

  rule call_target(f, kind, p), do: process_call(func: f, api_kind: kind, process: p)

  @doc "The module whose code starts a process."
  relation started_by_module(process: object, mod: module_name)

  rule started_by_module(p, m) do
    process_start(func: f, process: p)
    function_def(func: f, mod: m)
  end

  rule started_by_module(p, m) do
    private_process(process: p, func: f)
    function_def(func: f, mod: m)
  end

  # ── The edges a walk follows that wait for a task ────────────────────
  #
  # Inline, as the edges of `Argus.Rules.Clientlib.RunsElsewhere` are, which
  # these extend.

  @doc """
  `func` does not return before `callee` has: its own stack, and a task it waits
  for (awaits_task).
  """
  relation holding_edge(func: func_id, callee: func_id), inline: true

  rule holding_edge(f, g), do: own_stack_edge(f, g)
  # The task's function is the reader's: a walk reads this edge from a function it
  # has reached, and `runs` is that function or none.
  rule holding_edge(f, g), do: awaits_task(func: f, runs: {:runs_function, g})

  @doc "`holding_edge` inside one module: what holds a function up until it returns."
  relation same_module_holding_edge(func: func_id, callee: func_id), inline: true

  rule same_module_holding_edge(f, g) do
    holding_edge(f, g)
    function_def(func: f, mod: m)
    function_def(func: g, mod: m)
  end
end
