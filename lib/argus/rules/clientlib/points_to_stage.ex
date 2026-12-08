defmodule Argus.Rules.Clientlib.PointsToStage do
  @moduledoc """
  The points-to stage's program, whole but for which of its programs it
  is: what `Argus.Rules.PointsTo`, `Argus.Rules.PointsToSelective` and
  `Argus.Rules.PointsToFieldInsensitive` each include, so that the three
  derive and write the same relations within the same budget.
  """

  use Herbrand.Rules

  # What the stage publishes: each relation is declared, with what it
  # means, there, and derived and written here and in the modules below.
  include Argus.Rules.Staged.PointsTo

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Behaviours
  include Argus.Rules.Clientlib.Callbacks
  include Argus.Rules.Clientlib.ProcessStatem
  include Argus.Rules.Clientlib.RunsElsewhere
  include Argus.Rules.Clientlib.Processes
  include Argus.Rules.Clientlib.HubObjects
  include Argus.Rules.Clientlib.TaskHandles

  # ── The budget ──────────────────────────────────────────────────────
  #
  # What a variable may point to (var_points_to) and what a term's field may
  # hold (field_points_to) are the fixpoint's bulk, and each is held to the
  # budget below. The programs the evaluation sets hold fit well inside
  # it, the largest at about half; where a program's helpers merge most
  # of its terms into one value, the two grow with the square of those
  # terms instead, and past the budget within seconds, toward millions
  # of rows (Ash's dependencies, all of OTP). The budget is what such a
  # program pays for the full stage before the selective one runs, so it
  # sits at about twice the largest program that fits: a larger one
  # only makes the programs that outgrow it wait longer to.
  #
  # The budget is stated once, as the limits below, and the engine enforces
  # it: a solve in which either relation holds more rows than its limit is
  # refused as the relation grows past it, rather than after a fixpoint
  # many times its size, and nothing in the program counts the rows. A
  # relation at exactly its limit fits; one row more is refused. The caller
  # reads the refusal as the budget outgrown and runs the selective stage
  # in the full one's place (Argus.StageFallback). So whether a program
  # outgrows the budget is a function of the program and its facts, not
  # of how fast the engine ran. The selective stage is held to the same
  # budget (it includes this module), and the field-insensitive stage, run
  # when the selective one outgrows it, too, though it leaves these two
  # relations nearly empty: its own pass
  # (Argus.Rules.Clientlib.HubObjects's field_insensitive_points_to, the
  # bulk of a selective stage) has no budget, and a program that
  # outgrows it runs to the solve's timeout. Either way such a program has
  # no points-to, and the analyses that read it degrade.
  #
  # The budget protects every program from the full stage's worst case: a
  # program that outgrows it is refused within seconds of doing so, where
  # an unbounded solve would hold millions of rows before it failed.
  @points_to_rows 100_000

  limit var_points_to, @points_to_rows
  limit field_points_to, @points_to_rows

  # points_to_mode: each of the stage's programs states its own, a fact
  # beside its include of this module.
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

  # process_call and process_signal: the stage resolves every use of a pid
  # in one relation (pid_target) and publishes it in two, the calls, casts
  # and sends apart from the exit signals, monitors and links, which only
  # Argus.Rules.Clientlib.Signals reads.
  rule process_call(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    pid_target(func: f, anchor: a, site: id, kind: kind, process: p)
    process_call_var(id: id, api_kind: kind)
  end

  output process_call, file: "process_call.facts"

  rule process_signal(func: f, anchor: a, site: id, signal: kind, process: p) do
    pid_target(func: f, anchor: a, site: id, kind: kind, process: p)
    process_signal_var(id: id, signal: kind)
  end

  output process_signal, file: "process_signal.facts"

  # var_process.
  rule var_process(func: h, source: s, process: p) do
    handler_function(func: h)
    call_arg_var(caller: h, arg_pos: 0, via: "call", source: s)
    var_points_to(func: h, source: s, object: p)
    process(p)
  end

  rule var_process(func: h, source: s, process: p) do
    handler_function(func: h)
    call_arg_var(caller: h, arg_pos: 0, via: "call", source: s)
    field_insensitive_points_to(func: h, source: s, reach: r, object: p)
    reach_top(r)
    hub_object(p)
  end

  output var_process, file: "var_process.facts"

  # var_table.
  rule var_table(func: f, source: s, table: t) do
    table_use(func: f, source: s)
    var_points_to(func: f, source: s, object: t)
    table_allocation(table: t)
  end

  rule var_table(func: f, source: s, table: t) do
    table_use(func: f, source: s)
    field_insensitive_points_to(func: f, source: s, reach: r, object: t)
    reach_top(r)
    hub_object(t)
    table_allocation(table: t)
  end

  output var_table, file: "var_table.facts"

  # kept_in_dictionary.
  rule kept_in_dictionary(t) do
    dictionary_put(func: g, source: s)
    var_points_to(func: g, source: s, object: t)
    table_allocation(table: t)
    not leaves_process(t)
  end

  relation leaves_process(table: object), private: true

  rule leaves_process(t) do
    field_points_to(object: t)
    table_allocation(table: t)
  end

  rule leaves_process(t) do
    call_arg_var(caller: f, via: via, source: s)
    via != "call"
    via != "closure"
    var_points_to(func: f, source: s, object: t)
    table_allocation(table: t)
  end

  rule leaves_process(t) do
    call_arg_var(caller: f, callee: g, via: "closure", source: s)
    runs_elsewhere(callee: g)
    var_points_to(func: f, source: s, object: t)
    table_allocation(table: t)
  end

  output kept_in_dictionary, file: "kept_in_dictionary.facts"

  # approximated_table.
  rule approximated_table(t) do
    hub_object(t)
    table_allocation(table: t)
  end

  output approximated_table, file: "approximated_table.facts"

  # approximated_process.
  rule approximated_process(p) do
    hub_object(p)
    process(p)
  end

  output approximated_process, file: "approximated_process.facts"
end
