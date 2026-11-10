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

  ## process_call

  `process_call` is one relation with two extents. In the stage it is
  every use of a pid: a call, cast, send, exit, monitor, link or unlink.
  The stage writes it in two parts: the calls, casts and sends, which it
  derives as `staged_process_call` and writes to `process_call.facts`,
  and the signals, as `process_signal`. An analysis therefore reads
  `process_call` holding the calls, casts and sends alone, and one that
  asks about signals includes `Argus.Rules.Clientlib.Signals`, whose
  rule adds `process_signal`'s rows back (`extends_input: true`).
  FlowLog prunes `process_signal` from an analysis that does not.
  """

  use Herbrand.Rules

  @doc """
  Process identities: callback modules, individual start sites, supervised children,
  privately retained instances and named processes.

  A process running a module's callbacks, identified by an explicit start or a
  supervisor child spec. The spec can identify the callback module even when its own
  start call is not visible.
  """
  relation server_process(process: symbol, mod: symbol), shared: true

  @doc "A process and the start site it comes from."
  relation instance(process: symbol, base: symbol), shared: true

  @doc """
  A supervisor's child, and (private_process) a process a function keeps
  for itself: the two a rule about siblings must tell apart. A child is
  named in the stage alone, `child <supervisor>#<position>`, and every
  rule about one reads it here: the full and selective stages must name
  it alike.
  """
  relation supervised_process(process: symbol, supervisor: symbol, pos: number), shared: true

  relation private_process(process: symbol, func: func_id, site: instr_id), shared: true

  @doc "Every process the program names."
  relation process(process: symbol), shared: true

  @doc "A registered name may hold a pid of `proc`."
  relation named_pid(name: symbol, process: symbol), shared: true

  @doc """
  A use of a pid targeting proc: `func` calls, casts or sends info to proc at
  `site`, directly or through a PID-receiving helper. `site` is the actual use;
  `anchor` is func's call into the helper, or the site itself.

  In the stage, an exit, monitor, link or unlink is one too. The stage exports
  calls/casts/sends as process_call and signals as process_signal, staged
  separately; signals.dl combines them (see the module's note).
  """
  relation process_call(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             api_kind: symbol,
             process: symbol
           ),
           shared: true

  @doc """
  The call, cast or send at `id` in `func` may target `proc`, whoever
  supplies it.
  """
  relation call_site_target(id: instr_id, func: func_id, api_kind: symbol, process: symbol),
    shared: true

  @doc """
  A synchronous call provably targets its own process, by self() or a name held
  exclusively by that module's servers. gen exits with calling_self.
  """
  relation self_call(func: func_id, site: instr_id), shared: true

  @doc """
  The processes and tables a demanded variable may hold: the processes a
  handler hands a call as its first argument (shutdown's stops), and the
  tables an :ets operation names (tables.dl). What a variable may point
  to, for the variables the analyses ask about.

  Staged for those alone, since a variable no rule asks about is most of
  the program, and the points-to of an arbitrary one is what the stage
  otherwise never needs: do not export intermediate terms or arbitrary
  var_points_to rows. A rule that asks about other variables adds them
  to the stage (`Argus.Rules.PointsTo`).
  """
  relation var_process(func: func_id, var_kind: symbol, var: symbol, process: symbol),
    shared: true

  relation var_table(func: func_id, var_kind: symbol, var: symbol, table: symbol), shared: true

  @doc """
  The tables the selective stage resolved field-insensitively (hub
  objects): its var_table rows for them are a superset, which a rule
  that needs the table an operation surely names must not take as one
  (tables.dl). None in the full stage.
  """
  relation approximated_table(table: symbol), shared: true

  @doc """
  The processes the selective or field-insensitive stage resolved
  field-insensitively: their targets are a superset (hub_objects.dl),
  each a process a call, send or signal may reach, not one it surely
  does. None in the full stage.
  """
  relation approximated_process(process: symbol), shared: true

  @doc """
  A table the process that made it keeps in its dictionary, whose
  reference never leaves that process: no term holds it (a message, a
  server's state, a reply, a start's argument are all terms), no start,
  spawn or closure another process runs is handed it. Each process that
  runs the code makes and keeps a table of its own, so no other process
  can reach the one a process keeps (tables.dl reads it as private to
  its process). A reference handed to code outside the program (stored
  in another table, in :persistent_term, returned to an outside caller)
  is not seen, and ets.dl's give_away is asked apart, in tables.dl.
  """
  relation kept_in_dictionary(table: symbol), shared: true

  @doc """
  The Task operation at `site` in `func` does `op` to the task `proc`
  (clientlib/task_handles.dl).
  """
  relation task_handled(func: func_id, site: instr_id, operation: symbol, process: symbol),
    shared: true

  @doc """
  The tasks whose handle goes where value flow does not follow it
  (clientlib/task_handles.dl).
  """
  relation task_escapes(process: symbol), shared: true

  @doc """
  Which stage wrote the relations here, staged beside them: a result
  read back from a store says how it was made. The hub objects the
  selective and field-insensitive stages resolved field-insensitively go
  beside it too (none in the full stage).
  """
  relation points_to_mode(mode: symbol), shared: true

  @doc """
  The exit signals, monitors, links and unlinks, staged apart from the
  calls, casts and sends: only signals.dl reads them. Signal kinds
  (exit, monitor, link, unlink) are not call kinds, so a call's rows
  are the same with or without these.
  """
  relation process_signal(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             signal: symbol,
             process: symbol
           ),
           shared: true
end
