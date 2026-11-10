defmodule Argus.Rules.PointsTo do
  @moduledoc """
  The points-to stage — which objects (processes, tables and the terms
  holding them) a variable can hold, derived once.

  Points-to (clientlib/processes.dl) is a whole-program fixpoint
  over TermFlow's per-function summaries, and on a large program most of
  what a solve costs, the same rows for every analysis that asks. Like
  stage 0 (stage0.dl), this derives them once, and the analyses read the
  result as facts (clientlib/staged_processes.dl).

  It runs after stage 0, whose call graph it reads, into the same facts
  directory, and writes only what an analysis reads: the processes, the
  resolved targets, and of what each variable points to, the processes and
  tables (not the terms that hold them, the bulk of it). For an
  incremental consumer it is a cutoff seam of its own: most edits leave
  every process and target where it was.

  Outputs are written as `.facts`, the format the analyses read.

  This is the stage as it runs by default, the full one: every object
  resolved field-sensitively, within a budget (below). A program whose
  full fixpoint outgrows it runs points_to_selective.dl instead
  (Argus.Analysis.Extraction.derive_points_to/2): this program with
  stage_mode("selective"), which resolves the hub objects a
  field-insensitive pass finds with that pass (clientlib/hub_objects.dl)
  and every other one as here; and one that outgrows even that runs
  points_to_field_insensitive.dl, which resolves every object with it.
  All three write the same relations, and points_to_mode says which one
  wrote them.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Behaviours
  include Argus.Rules.Clientlib.Callbacks
  include Argus.Rules.Clientlib.ProcessStatem
  include Argus.Rules.Clientlib.RunsElsewhere
  include Argus.Rules.Clientlib.Processes
  include Argus.Rules.Clientlib.HubObjects
  include Argus.Rules.Clientlib.TaskHandles

  fact stage_mode("full")

  # ── The budget ──────────────────────────────────────────────────────
  #
  # What a variable may point to (var_points_to) and what a term's field may
  # hold (field_points_to) are the fixpoint's bulk, and each is held to 100,000
  # rows. Over twenty evaluation programs the largest are 45k and 30k
  # rows (the Phoenix stack's 751-module deps; a 1,239-module umbrella
  # takes 5k); where the program's helpers merge most of its terms into
  # one value, the two grow with the square of those terms instead, and
  # past the budget within seconds: Ash's 1,327 modules reach 13 million
  # field rows after thirteen minutes, all of OTP and a 7,104-module
  # deps tree run past ten. The budget is what such a program pays for
  # the full stage before the selective one runs, so it sits at about
  # twice the largest program that fits: on Ash, the full stage outgrows
  # 100,000 rows in 1.4s, where 500,000 took 3.0s; below that, the stage's
  # own start is most of the time.
  #
  # The budget is decided by the rows a relation reaches: one that reaches
  # it overflows, whether the engine stops it as it grows past (`.limitsize`
  # below) or the finished fixpoint counts it, so whether a program outgrows
  # it is a function of the program and its facts, not of how fast the
  # engine ran. points_to_overflow names the relations that reached it, and
  # the caller runs the selective stage in their place. The selective
  # stage is held to the same budget (it includes this file), and the
  # field-insensitive stage, run when the selective one outgrows it, too,
  # though it leaves these two relations nearly empty: its own pass
  # (clientlib/hub_objects.dl's field_insensitive_points_to, 2.8 million
  # rows on Ash's selective stage) has no budget, and a program that
  # outgrows it runs to the solve's timeout. Either way such a program has
  # no points-to, and the analyses that read it degrade.

  relation points_to_budget(rows: number)

  fact points_to_budget(100_000)

  # The budget as the engine reads it: a relation that grows past it stops
  # the solve as it grows, rather than after a fixpoint of millions of rows,
  # and the caller reads the stop as an overflow (Argus.Stages).
  limit var_points_to, 100_000
  limit field_points_to, 100_000

  relation points_to_overflow(relation: symbol, rows: number, budget: number)

  rule points_to_overflow("var_points_to", n, b) do
    points_to_budget(b)
    n = count(var_points_to(func: f, var_kind: k, var: s, object: x))
    n >= b
  end

  rule points_to_overflow("field_points_to", n, b) do
    points_to_budget(b)
    n = count(field_points_to(o, sel, x))
    n >= b
  end

  output points_to_overflow, file: "points_to_overflow.csv"

  @doc """
  Which stage wrote the relations below, staged beside them: a result
  read back from a store says how it was made. The hub objects the
  selective and field-insensitive stages resolved field-insensitively go
  beside it too (none in the full stage).
  """
  relation points_to_mode(mode: symbol)

  rule points_to_mode("full") do
    stage_mode("full")
    not stage_mode("selective")
  end

  rule points_to_mode("selective") do
    stage_mode("selective")
    not stage_mode("field_insensitive")
  end

  rule points_to_mode("field_insensitive"), do: stage_mode("field_insensitive")

  output points_to_mode, file: "points_to_mode.facts"
  output hub_object, file: "hub_object.csv"

  output server_process, file: "server_process.facts"
  output instance, file: "instance.facts"
  output supervised_process, file: "supervised_process.facts"
  output private_process, file: "private_process.facts"
  output process, file: "process.facts"
  output named_pid, file: "named_pid.facts"
  output call_site_target, file: "call_site_target.facts"
  output self_call, file: "self_call.facts"

  @doc """
  The calls, casts and sends, and apart from them the exit signals,
  monitors and links, which only signals.dl reads.
  """
  relation staged_process_call(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             api_kind: symbol,
             process: symbol
           )

  rule staged_process_call(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    process_call(func: f, anchor: a, site: id, api_kind: kind, process: p)
    process_call_var(id: id, api_kind: kind)
  end

  output staged_process_call, file: "process_call.facts"

  relation process_signal(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             signal: symbol,
             process: symbol
           )

  rule process_signal(func: f, anchor: a, site: id, signal: kind, process: p) do
    process_call(func: f, anchor: a, site: id, api_kind: kind, process: p)
    process_signal_var(id: id, signal: kind)
  end

  output process_signal, file: "process_signal.facts"

  @doc """
  The processes a handler hands a call as its first argument (shutdown's
  stops), and the tables an :ets operation names (tables.dl): what a
  variable may point to, for the variables the analyses ask about.
  Staged for those alone, since a variable no rule asks about is most of
  the program, and the points-to of an arbitrary one is what the stage
  otherwise never needs; a rule that asks about other variables adds
  them here.
  """
  relation var_process(func: func_id, var_kind: symbol, var: symbol, process: symbol)

  rule var_process(func: h, var_kind: sk, var: s, process: p) do
    handler_function(func: h)
    call_arg_var(caller: h, arg_pos: "0", via: "call", var_kind: sk, var: s)
    var_points_to(func: h, var_kind: sk, var: s, object: p)
    process(p)
  end

  rule var_process(func: h, var_kind: sk, var: s, process: p) do
    handler_function(func: h)
    call_arg_var(caller: h, arg_pos: "0", via: "call", var_kind: sk, var: s)
    field_insensitive_points_to(func: h, var_kind: sk, var: s, reach: r, object: p)
    reach_top(r)
    hub_object(p)
  end

  output var_process, file: "var_process.facts"

  relation var_table(func: func_id, var_kind: symbol, var: symbol, table: symbol)

  rule var_table(func: f, var_kind: sk, var: s, table: t) do
    table_use(func: f, var_kind: sk, var: s)
    var_points_to(func: f, var_kind: sk, var: s, object: t)
    table_allocation(table: t)
  end

  rule var_table(func: f, var_kind: sk, var: s, table: t) do
    table_use(func: f, var_kind: sk, var: s)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: r, object: t)
    reach_top(r)
    hub_object(t)
    table_allocation(table: t)
  end

  output var_table, file: "var_table.facts"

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
  relation kept_in_dictionary(table: symbol)

  rule kept_in_dictionary(t) do
    dictionary_put(func: g, var_kind: sk, var: s)
    var_points_to(func: g, var_kind: sk, var: s, object: t)
    table_allocation(table: t)
    not leaves_process(t)
  end

  relation leaves_process(table: symbol)

  rule leaves_process(t) do
    field_points_to(object: t)
    table_allocation(table: t)
  end

  rule leaves_process(t) do
    call_arg_var(caller: f, via: via, var_kind: sk, var: s)
    via != "call"
    via != "closure"
    var_points_to(func: f, var_kind: sk, var: s, object: t)
    table_allocation(table: t)
  end

  rule leaves_process(t) do
    call_arg_var(caller: f, callee: g, via: "closure", var_kind: sk, var: s)
    runs_elsewhere(callee: g)
    var_points_to(func: f, var_kind: sk, var: s, object: t)
    table_allocation(table: t)
  end

  output kept_in_dictionary, file: "kept_in_dictionary.facts"

  @doc """
  The tables the selective stage resolved field-insensitively (hub
  objects): its var_table rows for them are a superset, which a rule
  that needs the table an operation surely names must not take as one
  (tables.dl). None in the full stage.
  """
  relation approximated_table(table: symbol)

  rule approximated_table(t) do
    hub_object(t)
    table_allocation(table: t)
  end

  output approximated_table, file: "approximated_table.facts"

  @doc """
  The processes the selective or field-insensitive stage resolved
  field-insensitively: their targets are a superset (hub_objects.dl),
  each a process a call, send or signal may reach, not one it surely
  does. None in the full stage.
  """
  relation approximated_process(process: symbol)

  rule approximated_process(p) do
    hub_object(p)
    process(p)
  end

  output approximated_process, file: "approximated_process.facts"
end
