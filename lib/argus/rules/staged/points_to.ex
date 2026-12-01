defmodule Argus.Rules.Staged.PointsTo do
  @moduledoc """
  The relations the points-to stage publishes (`Argus.Rules.PointsTo`,
  or the selective or field-insensitive program in its place), each
  declared once: for the stage, whose rules derive them
  (`Argus.Rules.Clientlib.Processes`, `Argus.Rules.Clientlib.HubObjects`,
  `Argus.Rules.Clientlib.TaskHandles` and the stage's own), and for the
  analyses, which read them as facts (`Argus.Rules.Staged.Stage0` says
  how one declaration serves both).

  `Argus.Rules.Clientlib.StagedProcesses` includes this module for the
  analyses and derives their views over the staged rows;
  `Argus.Rules.Clientlib.Sends` and `Argus.Rules.Clientlib.Signals`
  extend those without recomputing the fixpoint.

  ## process_call and process_signal

  The stage resolves every use of a pid (a call, cast, send, exit,
  monitor, link or unlink) in one relation, `pid_target`
  (`Argus.Rules.Clientlib.PidUse`), and publishes it in two:
  `process_call`, the calls, casts and sends, and `process_signal`, the
  signals. Each holds the same rows in the stage and in an analysis. An
  analysis that asks about every use reads `pid_target` again, which
  `Argus.Rules.Clientlib.StagedProcesses` derives from `process_call`
  and `Argus.Rules.Clientlib.Signals` from `process_signal`. FlowLog
  prunes `process_signal` from an analysis that does not include it.
  """

  use Herbrand.Rules

  @doc """
  Process identities: callback modules, individual start sites, supervised children,
  privately retained instances and named processes.

  A process running a module's callbacks, identified by an explicit start or a
  supervisor child spec. The spec can identify the callback module even when its own
  start call is not visible.
  """
  relation server_process(process: object, mod: module), shared: true

  @doc "A process and the start site it comes from."
  relation instance(process: object, base: object), shared: true

  @doc """
  A supervisor's child, and (private_process) a process a function keeps
  for itself: the two a rule about siblings must tell apart. A child is
  named in the stage alone, `child <supervisor>#<position>`, and every
  rule about one reads it here: the full and selective stages must name
  it alike.
  """
  relation supervised_process(process: object, supervisor: module_name, pos: number), shared: true

  relation private_process(process: object, func: func_id, site: instr_id), shared: true

  @doc "Every process the program names."
  relation process(process: object), shared: true

  @doc "A registered name may hold a pid of `proc`."
  relation named_pid(name: symbol, process: object), shared: true

  @doc """
  A use of a pid targeting proc: `func` calls, casts or sends info to proc at
  `site`, directly or through a PID-receiving helper. `site` is the actual use;
  `anchor` is func's call into the helper, or the site itself.
  """
  relation process_call(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             api_kind: symbol,
             process: object
           ),
           shared: true

  @doc """
  The call, cast or send at `id` in `func` may target `proc`, whoever
  supplies it.
  """
  relation call_site_target(id: instr_id, func: func_id, api_kind: symbol, process: object),
    shared: true

  @doc """
  A synchronous call provably targets its own process, by self() or a name held
  exclusively by that module's servers. gen exits with calling_self.
  """
  relation self_call(func: func_id, site: instr_id), shared: true

  @doc """
  The processes and tables a demanded variable may hold: the processes a
  handler hands a call as its first argument (shutdown's stops), and the
  tables an :ets operation names (`Argus.Rules.Clientlib.Tables`). What a variable may point
  to, for the variables the analyses ask about.

  Staged for those alone, since a variable no rule asks about is most of
  the program, and the points-to of an arbitrary one is what the stage
  otherwise never needs: do not export intermediate terms or arbitrary
  var_points_to rows. A rule that asks about other variables adds them
  to the stage (`Argus.Rules.Clientlib.PointsToStage`).
  """
  relation var_process(func: func_id, source: source, process: object),
    shared: true

  relation var_table(func: func_id, source: source, table: object), shared: true

  @doc """
  The tables the selective stage resolved field-insensitively (hub
  objects): its var_table rows for them are a superset, which a rule
  that needs the table an operation surely names must not take as one
  (`Argus.Rules.Clientlib.Tables`). None in the full stage.
  """
  relation approximated_table(table: object), shared: true

  @doc """
  The processes the selective or field-insensitive stage resolved
  field-insensitively: their targets are a superset (`Argus.Rules.Clientlib.HubObjects`),
  each a process a call, send or signal may reach, not one it surely
  does. None in the full stage.
  """
  relation approximated_process(process: object), shared: true

  @doc """
  A table the process that made it keeps in its dictionary, whose
  reference never leaves that process: no term holds it (a message, a
  server's state, a reply, a start's argument are all terms), no start,
  spawn or closure another process runs is handed it. Each process that
  runs the code makes and keeps a table of its own, so no other process
  can reach the one a process keeps (`Argus.Rules.Clientlib.Tables` reads it as private to
  its process). A reference handed to code outside the program (stored
  in another table, in :persistent_term, returned to an outside caller)
  is not seen, and `Argus.Rules.Analyses.Ets`'s give_away is asked apart, in
  `Argus.Rules.Clientlib.Tables`.
  """
  relation kept_in_dictionary(table: object), shared: true

  @doc """
  The Task operation at `site` in `func` does `op` to the task `proc`
  (`Argus.Rules.Clientlib.TaskHandles`).
  """
  relation task_handled(func: func_id, site: instr_id, operation: symbol, process: object),
    shared: true

  @doc """
  The tasks whose handle goes where value flow does not follow it
  (`Argus.Rules.Clientlib.TaskHandles`).
  """
  relation task_escapes(process: object), shared: true

  # How much the points-to stage keeps apart: the full stage, the one
  # that merges the fields of hub objects, and the one that merges every
  # object's.
  type points_to_precision :: one_of("full", "selective", "field_insensitive")

  @doc """
  Which stage wrote the relations here, staged beside them: a result
  read back from a store says how it was made. The hub objects the
  selective and field-insensitive stages resolved field-insensitively go
  beside it too (none in the full stage).
  """
  relation points_to_mode(mode: points_to_precision), shared: true

  @doc """
  The exit signals, monitors, links and unlinks, staged apart from the
  calls, casts and sends: only `Argus.Rules.Clientlib.Signals` reads them. Signal kinds
  (exit, monitor, link, unlink) are not call kinds, so a call's rows
  are the same with or without these.
  """
  relation process_signal(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             signal: symbol,
             process: object
           ),
           shared: true
end
