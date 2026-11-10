defmodule Argus.Rules.Clientlib.StagedProcesses do
  @moduledoc """
  Points-to facts computed once by points_to.dl and consumed by analyses, and the
  views analyses derive over them. The relations are declared in
  `Argus.Rules.Staged.PointsTo`; see processes.dl for how the stage derives them.
  sends.dl and signals.dl extend these staged rows without recomputing the fixpoint.
  Requires imports.dl; otp.dl includes this file.
  """

  use Herbrand.Rules

  # The stage's relations, each an input here: declared once, for the
  # stage and for its readers.
  include Argus.Rules.Staged.PointsTo

  @doc """
  `func` waits on the task started at `start`, which runs `runs`: an await, yield or
  await_many it makes is handed that task (see runs_elsewhere.dl).
  """
  relation awaits_task(func: func_id, start: instr_id, runs: symbol)

  rule awaits_task(f, start, g) do
    task_handled(func: f, operation: op, process: p)
    task_wait(op)
    process_start(id: start, process: p, kind: "spawn", runs: g)
  end

  # ── Derived here, over the staged rows ─────────────────────────────

  @doc """
  Everything that goes to a process: a call, cast or send; signals.dl
  adds the signals.
  """
  relation pid_use(id: instr_id, func: func_id, kind: symbol, var_kind: symbol, var: symbol)

  rule pid_use(id: id, func: f, kind: kind, var_kind: sk, var: s) do
    process_call_var(id: id, func: f, api_kind: kind, var_kind: sk, var: s)
  end

  @doc "`func` calls or casts to `proc`, itself or through a helper."
  relation call_target(func: func_id, api_kind: symbol, process: symbol)

  rule call_target(f, kind, p), do: process_call(func: f, api_kind: kind, process: p)

  @doc "The module whose code starts a process."
  relation started_by_module(process: symbol, mod: symbol)

  rule started_by_module(p, m) do
    process_start(func: f, process: p)
    function_def(func: f, mod: m)
  end

  rule started_by_module(p, m) do
    private_process(process: p, func: f)
    function_def(func: f, mod: m)
  end
end
