defmodule Argus.Rules.Clientlib.StagedProcesses do
  @moduledoc """
  Points-to facts computed once by points_to.dl and consumed by analyses. See
  processes.dl for relation definitions. sends.dl and signals.dl extend these staged
  rows without recomputing the fixpoint. Requires imports.dl; otp.dl includes this
  file.
  """

  use Herbrand.Rules

  @doc """
  Process identities: callback modules, individual start sites, supervised children,
  privately retained instances and named processes.
  """
  relation server_process(process: symbol, mod: symbol), mode: :mutable
  input server_process

  relation instance(process: symbol, base: symbol), mode: :mutable
  input instance

  relation supervised_process(process: symbol, supervisor: symbol, pos: number), mode: :mutable
  input supervised_process

  relation private_process(process: symbol, func: func_id, site: instr_id), mode: :mutable
  input private_process

  relation process(process: symbol), mode: :mutable
  input process

  @doc "A registered name may hold a pid of `proc`."
  relation named_pid(name: symbol, process: symbol), mode: :mutable
  input named_pid

  @doc """
  `func` calls, casts or sends info to proc at site, directly or through a
  PID-receiving helper at anchor. Signals are staged separately.
  """
  relation process_call(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             api_kind: symbol,
             process: symbol
           ),
           mode: :mutable

  input process_call

  @doc """
  The call, cast or send at `id` in `func` may target `proc`, whoever
  supplies it.
  """
  relation call_site_target(id: instr_id, func: func_id, api_kind: symbol, process: symbol),
    mode: :mutable

  input call_site_target

  @doc "A synchronous call that is provably to the calling process itself."
  relation self_call(func: func_id, site: instr_id), mode: :mutable
  input self_call

  @doc """
  The processes and tables a demanded variable may hold: handler call targets and
  ETS operands. Do not export intermediate terms or arbitrary var_points_to rows. New
  variable demands must be added to points_to.dl.
  """
  relation var_process(func: func_id, var_kind: symbol, var: symbol, process: symbol),
    mode: :mutable

  input var_process

  relation var_table(func: func_id, var_kind: symbol, var: symbol, table: symbol), mode: :mutable
  input var_table

  @doc """
  The tables a selective stage resolved field-insensitively: their var_table rows
  are a superset (points_to.dl).
  """
  relation approximated_table(table: symbol), mode: :mutable
  input approximated_table

  @doc """
  The processes a selective stage resolved field-insensitively: a target of one of
  them is one a call, send or signal may reach, not one it surely does
  (points_to.dl).
  """
  relation approximated_process(process: symbol), mode: :mutable
  input approximated_process

  @doc """
  An unnamed table its process keeps in its dictionary and never hands
  to another (points_to.dl).
  """
  relation kept_in_dictionary(table: symbol), mode: :mutable
  input kept_in_dictionary

  @doc """
  The Task operation at `site` in `func` does `op` to the task `proc`,
  and the tasks whose handle goes where value flow does not follow it
  (clientlib/task_handles.dl).
  """
  relation task_handled(func: func_id, site: instr_id, operation: symbol, process: symbol),
    mode: :mutable

  input task_handled

  relation task_escapes(process: symbol), mode: :mutable
  input task_escapes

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
