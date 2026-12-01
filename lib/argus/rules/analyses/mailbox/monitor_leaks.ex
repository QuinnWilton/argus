defmodule Argus.Rules.Analyses.Mailbox.MonitorLeaks do
  @moduledoc """
  Repeated monitors

  `monitor_leak`: repeated acquisition with a previous monitor still live, after an
  incomplete wait (`wait`), removal of its record (`ended`), or an unguarded discarded
  reference (`dropped`).
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Mailbox.Shared

  @doc """
  Repeated monitors

  Report sites that can reacquire a monitor for the same process while a prior monitor
  remains live (`again_code`). One-time monitors and tracked relationships released on
  :DOWN are excluded. See docs/analyses/mailbox.md#repeated-live-monitors.
  `how = wait`: a receive can finish without releasing the monitor.
  `how = ended`: a server removes the relationship record while leaving the monitor
  active.
  `how = dropped`: the reference is discarded and no state check prevents
  reacquisition.
  """
  relation monitor_leak(mod: module_name, func: func_id, site: instr_id, how: symbol)
  output monitor_leak

  @doc """
  A monitor wait returns without releasing the monitor, so a later run may monitor the
  same process again.
  """
  relation monitor_kept_by_wait(monitor: instr_id), private: true

  rule monitor_kept_by_wait(monitor) do
    monitor_taken_again(monitor)
    waits_for_down(monitor)
    not reply_wait_unseen(monitor)
  end

  @doc """
  The monitor ends when its reply is received (`alias: :reply_demonitor`), and the
  function that took it has no receive of its own for the monitor's end: the wait is a
  callee's or a closure's, where the walk does not follow whether the reply was taken.
  A wait in the monitoring function is read clause by clause
  (`monitor_released_after`), the reply's clause among them.
  """
  relation reply_wait_unseen(monitor: instr_id), private: true

  rule reply_wait_unseen(s) do
    monitor_option(id: s, func: f, option: "alias", value: "reply_demonitor")
    not receive_takes_down(func: f)
  end

  @doc """
  The server removes a live process from its records without releasing its monitor.
  Registering it again adds another monitor.
  """
  relation monitor_kept_past_record(monitor: instr_id), private: true

  rule monitor_kept_past_record(monitor) do
    monitor_taken_again(monitor)
    drops_record_of(monitor: monitor)
  end

  @doc """
  The monitor reference is discarded without checking for an existing monitor. Repeated
  registrations add monitors for the same process.
  """
  relation monitor_taken_unasked(monitor: instr_id), private: true

  rule monitor_taken_unasked(monitor) do
    monitor_taken_again(monitor)
    throws_ref_away(monitor)
    taken_without_asking_state(monitor)
  end

  rule monitor_leak(mod: mod, func: func, site: monitor, how: "wait") do
    monitor_kept_by_wait(monitor)
    monitor_in(monitor, mod, func)
  end

  rule monitor_leak(mod: mod, func: func, site: monitor, how: "ended") do
    monitor_kept_past_record(monitor)
    monitor_in(monitor, mod, func)
  end

  rule monitor_leak(mod: mod, func: func, site: monitor, how: "dropped") do
    monitor_taken_unasked(monitor)
    monitor_in(monitor, mod, func)
  end

  @doc "The monitor call `monitor` is in `func`, of `mod`."
  relation monitor_in(monitor: instr_id, mod: module_name, func: func_id), private: true

  rule monitor_in(s, m, f) do
    monitor_call(id: s, func: f)
    function_def(func: f, mod: m)
  end

  @doc """
  Repeatable monitor sites

  Require handwritten repeatable code, a site not proven once-only, a target not newly
  started by this run, and no guaranteed release. A monitor whose options are unknown
  (`monitor_option`) is not asked: its end may arrive under another tag, or at a reply.
  """
  relation monitor_taken_again(monitor: instr_id), private: true

  rule monitor_taken_again(s) do
    monitor_call(id: s, func: f)
    function_def(func: f)
    again_code(f)
    not once_site(s, f)
    not library_written(f)
    not starts_its_target(s)
    not released_by_run(s, f)
    not monitor_option(id: s, option: "unknown")
  end

  @doc """
  Every possible origin of the monitored pid starts a new process. Follow
  `monitor_answer` and wrapper `call_origin` rows, excluding lookups and
  already_started payloads. A fresh target on each run cannot accumulate repeated
  monitors on the same process.
  """
  relation starts_its_target(site: instr_id), private: true

  rule starts_its_target(s) do
    monitor_answer(id: s)
    not target_maybe_old(s)
  end

  rule answer_demand(c, f), do: monitor_answer(func: f, call: c)

  @doc """
  The monitored PID may refer to a process this run did not start, including unresolved
  origins, deeply nested payloads or incompletely known call results.
  """
  relation target_maybe_old(site: instr_id), private: true

  rule target_maybe_old(s) do
    monitor_answer(id: s, call: c)
    call_opaque(c)
  end

  rule target_maybe_old(s) do
    monitor_answer(id: s, call: c, depth: k)
    call_origin(site: c, depth: j)
    k + j > 1
  end

  rule target_maybe_old(s) do
    monitor_answer(id: s, call: c)
    call_origin(site: c, origin: o)
    not process_starting_call(o)
  end

  @doc "The call at `site` starts a process and answers it."
  relation process_starting_call(site: instr_id), private: true

  rule process_starting_call(o), do: process_start(id: o)

  rule process_starting_call(o) do
    remote_call(id: o, mod: m, func: name)
    not program_module(m)
    # Named like a start: `start*`, `spawn*`, or a client library's `open`
    # (`:gun.open`). Any module's function so named: no table lists them,
    # so this reads the call fact for the name.
    matches?(name, "start.*") or matches?(name, "spawn.*") or (name = "open")
  end

  @doc """
  Every return path consumes DOWN or demonitors the reference, or every incoming path
  passes a caller that releases it after the call.
  """
  relation released_by_run(site: instr_id, func: func_id), private: true

  rule released_by_run(s, f) do
    monitor_call(id: s, func: f)
    monitor_released(s)
  end

  rule released_by_run(s, f) do
    monitor_call(id: s, func: f)
    collected_by_callers(f)
  end

  # A closure handing its monitor back to a library call that keeps what it answers
  # (`refs = Enum.map(pids, fn pid -> Process.monitor(pid) end)`): released when, at
  # every such call, the function making it releases what the call answers
  # (`monitor_released_after`, which follows the list into a releasing closure run on
  # every element).
  rule released_by_run(s, g) do
    monitor_call(id: s, func: g)
    hands_back_monitor(s, g)
    element_fun(fun: g, answers: "kept")
    not run_unreleased(g)
  end

  relation hands_back_monitor(site: instr_id, func: func_id), private: true

  rule hands_back_monitor(s, g) do
    monitor_call(id: s, func: g)
    tail_call(s)
  end

  rule hands_back_monitor(s, g) do
    monitor_call(id: s, func: g)
    answers_call(g, s, 0)
  end

  relation run_unreleased(func: func_id), private: true

  rule run_unreleased(g) do
    element_fun(id: c, caller: f, fun: g)
    not monitor_released_after(f, c)
  end

  # Caller-released monitors
  #
  # A live monitor returned to a caller is safe when every entry path includes a call
  # followed by guaranteed collection or demonitoring (`monitor_released_after`). Walk
  # backward over uncovered paths. Exports, uncalled functions, and spawned entries leave
  # it exposed. An uncovered cycle is not sufficient proof: at least one covered entry
  # must exist.
  instance uncollected = BackwardUnguarded

  rule uncollected.seed(g, g), do: monitor_call(func: g)
  rule uncollected.guarded(id), do: monitor_released_after(call: id)

  relation collection_exposed(func: func_id), private: true

  rule collection_exposed(g) do
    uncollected.reaches(f, g)
    api_export(f)
  end

  rule collection_exposed(g) do
    uncollected.reaches(f, g)
    not call_edge(callee: f)
  end

  rule collection_exposed(g) do
    uncollected.reaches(h, g)
    runs_elsewhere(callee: h)
  end

  relation collected_by_callers(func: func_id), private: true

  rule collected_by_callers(g) do
    uncollected.reaches(h, g)
    call_instr(f, h, id)
    monitor_released_after(f, id)
    not collection_exposed(g)
  end

  rule collected_by_callers(g) do
    uncollected.reaches(h, g)
    fun_handed(id: id, caller: f, callee: h)
    monitor_released_after(f, id)
    not collection_exposed(g)
  end

  # Wait exits that retain a monitor
  #
  # A reachable receive accepts :DOWN, but some returning path leaves the monitor active:
  # a timeout, another clause, or a path skipping the receive. If the monitor reference
  # is tail-returned, the wait may belong to the caller, and it does where the caller's
  # receive is marked with the reference the helper bound (receive_marker).
  instance down_wait = BackwardSet

  rule down_wait.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule down_wait.seed(f), do: receive_takes_down(func: f)

  relation waits_for_down(monitor: instr_id), private: true

  rule waits_for_down(s) do
    monitor_call(id: s, func: f)
    down_wait.reaches(f)
  end

  rule waits_for_down(s) do
    monitor_call(id: s, func: f)
    tail_call(s)
    call_edge(g, f)
    not runs_elsewhere(g, f)
    down_wait.reaches(g)
  end

  # The helper's monitor is no tail call where a caller's receive
  # matches the reference: the compiler binds a receive marker to the
  # monitor's answer before it returns, and the caller's receive starts
  # from the mark of what the call into the helper answered
  # (receive_marker). That is the caller waiting for this monitor, and
  # not for another one it holds.
  rule waits_for_down(s) do
    answers_marked_ref(h, s)
    local_call(id: c, caller: g, target: h)
    receive_marker(c, g, "used")
    not runs_elsewhere(g, h)
    down_wait.reaches(g)
  end

  @doc """
  `func` answers the reference of the monitor at `monitor` with a
  receive marker bound to it: the function that takes the monitor and
  binds the marker, or one whose last call is to such a function.
  """
  relation answers_marked_ref(func: func_id, monitor: instr_id), private: true

  rule answers_marked_ref(f, s) do
    monitor_call(id: s, func: f)
    receive_marker(s, f, "bound")
    not receive_marker(s, f, "used")
  end

  rule answers_marked_ref(g, s) do
    answers_marked_ref(f, s)
    local_call(id: c, caller: g, target: f)
    tail_call(c)
  end

  # Discarded references without state checks
  #
  # A repeatable root reaches a dropped-reference monitor without a state-dependent call
  # guarding it. Repeated registration of the same process can add monitors. Whether the
  # protocol actually repeats the pid is unknown, so this is informational.
  instance unasked = BackwardUnguardedSameProcess[target: symbol], guarded: state_decided

  rule unasked.seed(f, s) do
    monitor_ref_dropped(s, f)
    not state_decided(s)
  end

  # A call in a clause that runs once is no way from code that runs again
  # (once_site, Argus.Rules.Clientlib.Runs).
  rule unasked.guarded(c), do: once_site(site: c)

  relation taken_without_asking_state(monitor: symbol), private: true

  rule taken_without_asking_state(s) do
    unasked.reaches(r, s)
    again_root(func: r)
  end

  @doc "The monitor's ref is thrown away (monitor_ref_dropped)."
  relation throws_ref_away(monitor: instr_id), inline: true, private: true

  rule throws_ref_away(s), do: monitor_ref_dropped(id: s)

  @doc """
  Stored monitor records

  Identify a returned state field or ETS table containing the monitor reference or
  whole target pid. Follow returned helper results to their callers' storage. Track by
  field or table, not record key. `holds` distinguishes references needed for
  demonitoring from pid-only records; unrelated updated fields do not count.
  """
  relation monitor_record_holding(
             site: instr_id,
             mod: module_name,
             record: symbol,
             holds: monitor_holds
           ),
           private: true

  rule monitor_record_holding(site: s, mod: m, record: k, holds: held) do
    monitor_kept(id: s, func: f, kind: "field", where: k, holds: held)
    function_def(func: f, mod: m)
  end

  rule monitor_record_holding(site: s, mod: m, record: "table " <> t, holds: held) do
    monitor_kept(id: s, func: f, kind: "table", where: x, holds: held)
    ets_operation(id: x, func: f, table_ref: t, kind: "write")
    function_def(func: f, mod: m)
  end

  rule monitor_record_holding(site: s, mod: m, record: k, holds: held) do
    kept_through(site: s, func: g, piece: piece, holds: held)
    answered_at(h, g, c)
    returned_field_from(func: h, key: k, site: c, how: how)
    # The returned field retains the monitor only when it holds the relevant whole
    # result or tuple piece. Unrelated or deeper pieces do not establish retention.
    (how = "whole") or (how = "argument") or (piece != "" and (how = piece)) or
      ((piece = "") and how != "part")

    function_def(func: h, mod: m)
  end

  relation monitor_record(site: instr_id, mod: module_name, record: symbol),
    inline: true,
    private: true

  rule monitor_record(s, m, k), do: monitor_record_holding(site: s, mod: m, record: k)

  @doc """
  A function returns the monitor's reference or pid, optionally in a known tuple
  element. Follow helpers returning that result; otherwise preserve unknown element
  location.
  """
  relation kept_through(site: instr_id, func: func_id, piece: symbol, holds: monitor_holds),
    private: true

  rule kept_through(site: s, func: f, piece: p, holds: held) do
    monitor_kept(id: s, func: f, kind: "returned", where: p, holds: held)
  end

  rule kept_through(site: s, func: h, piece: "", holds: held) do
    kept_through(site: s, func: g, holds: held)
    answered_at(h, g, c)
    returns_from(h, c)
  end

  @doc """
  A call returns callee's result directly or through a higher-order consumer whose
  result contains the passed fun's return, such as a fold.
  """
  relation answered_at(func: func_id, callee: func_id, site: instr_id),
    inline: true,
    private: true

  rule answered_at(h, g, c), do: call_instr(h, g, c)
  rule answered_at(h, g, c), do: fun_handed(id: c, caller: h, callee: g)

  @doc """
  The monitor is acquired only when `store` lacks the target process
  (`acquired_if_absent`). Reacquisition requires removing that process from the checked
  store; dropping another record is insufficient. Without such a check, removing any
  relationship record may allow repeated acquisition.
  """
  relation monitor_asks(site: instr_id, mod: module_name, store: symbol), private: true

  rule monitor_asks(s, m, k) do
    monitored_arg(s, f, j)
    acquired_if_absent(site: s, func: f, store: k, arg: j)
    function_def(func: f, mod: m)
  end

  @doc """
  The argument of the monitor call that names the process, as `monitor_api`
  places it: `:erlang.monitor/2,3`'s second, which `Process.monitor/1,2`
  compiles to.
  """
  relation monitored_arg(site: instr_id, func: func_id, arg: number), private: true

  rule monitored_arg(s, f, p) do
    monitor_call(id: s, func: f)
    monitor_target_arg(s, f, p)
  end

  @doc """
  Stores whose removal permits another monitor: the store checked by registration, or
  every record when registration checks none.
  """
  relation consulted_store(site: instr_id, mod: module_name, store: symbol),
    prefer: [by: [:site]],
    private: true

  rule consulted_store(s, m, k), do: monitor_asks(s, m, k)
  rule consulted_store(s, m, k), tier: 1, do: monitor_record(s, m, k)

  @doc """
  A repeatable callback removes a monitor record while its target may live. For fields,
  require the returned field to contain the removal result itself or a part of it, not
  merely depend on it through another call's arguments. Exclude ordinary :DOWN
  removals, but include whole-store clearing even on :DOWN. Resets to nil, undefined,
  or false are handled separately.
  """
  relation record_drop(
             mod: module_name,
             record: symbol,
             func: func_id,
             callback: func_id,
             tag: clause_tag
           ),
           private: true

  rule record_drop(mod: m, record: k, func: h, callback: h, tag: {:tag, tag}) do
    consulted_store(mod: m, store: k)
    again_root(func: h)
    function_def(func: h, mod: m)
    remote_call(id: x, caller: h, mod: rm, func: op)
    removal_api(rm, op)
    clause_call(x, h, tag)
    not down_clause(h, tag)
    returned_field_from(func: h, key: k, site: x, how: how)
    how != "argument"
  end

  rule record_drop(mod: m, record: k, func: g, callback: h, tag: {:tag, tag}) do
    consulted_store(mod: m, store: k)
    k != "*"
    again_root(func: h)
    function_def(func: h, mod: m)
    call_instr(h, g, c)
    clause_call(c, h, tag)
    not down_clause(h, tag)
    function_def(func: g, mod: m)
    remote_call(id: y, caller: g, mod: rm, func: op)
    removal_api(rm, op)
    returned_field_from(func: g, key: k, site: y, how: how)
    how != "argument"
  end

  rule record_drop(mod: m, record: k, func: h, callback: h, tag: tag) do
    consulted_store(mod: m, store: k)
    again_root(func: h)
    function_def(func: h, mod: m)
    returned_update(func: h, key: k, value: v, tag: tag)
    emptied(v)
  end

  rule record_drop(mod: m, record: "table " <> t, func: h, callback: h, tag: {:tag, tag}) do
    consulted_store(mod: m, store: store)
    store = "table " <> t
    again_root(func: h)
    function_def(func: h, mod: m)
    ets_operation(id: x, func: h, table_ref: t, operation: op)
    ets_removal_operation(op)
    clause_call(x, h, tag)
    not down_clause(h, tag)
  end

  rule record_drop(mod: m, record: "table " <> t, func: g, callback: h, tag: {:tag, tag}) do
    consulted_store(mod: m, store: store)
    store = "table " <> t
    again_root(func: h)
    function_def(func: h, mod: m)
    call_instr(h, g, c)
    clause_call(c, h, tag)
    not down_clause(h, tag)
    function_def(func: g, mod: m)
    ets_operation(func: g, table_ref: t, operation: op)
    ets_removal_operation(op)
  end

  @doc """
  Resetting a consulted field forgets the monitor only if no retained record can
  demonitor it. This holds when it was the sole reference record, or when it held only
  the pid and the reference was discarded. Other retained reference records prevent
  this conclusion.
  """
  relation forgotten_at_reset(site: instr_id, mod: module_name, record: symbol), private: true

  rule forgotten_at_reset(s, m, k) do
    consulted_store(s, m, k)
    monitor_record_holding(site: s, mod: m, record: k, holds: "ref")
    not ref_kept_elsewhere(s, k)
  end

  rule forgotten_at_reset(s, m, k) do
    consulted_store(s, m, k)
    monitor_record_holding(site: s, mod: m, record: k, holds: "pid")
    monitor_ref_dropped(id: s)
  end

  @doc "A record of the monitor at `site` other than `record` holds its ref."
  relation ref_kept_elsewhere(site: instr_id, record: symbol), private: true

  rule ref_kept_elsewhere(s, k) do
    monitor_record_holding(site: s, record: k, holds: "ref")
    monitor_record_holding(site: s, record: other, holds: "ref")
    other != k
  end

  @doc """
  A callback clause or returned helper resets the last monitor record. Exclude resets
  in the monitor's own :DOWN clause because that target has already exited.
  """
  relation reset_forgets(site: instr_id, func: func_id, callback: func_id, tag: clause_tag),
    private: true

  rule reset_forgets(site: s, func: h, callback: h, tag: tag) do
    forgotten_at_reset(s, m, k)
    again_root(func: h)
    function_def(func: h, mod: m)
    field_reset(func: h, key: k, tag: tag)
    not in_down_clause(h, tag)
  end

  rule reset_forgets(site: s, func: g, callback: h, tag: {:tag, tag}) do
    forgotten_at_reset(s, m, k)
    again_root(func: h)
    function_def(func: h, mod: m)
    returns_call(h, g)
    call_instr(h, g, c)
    clause_call(c, h, tag)
    not down_clause(h, tag)
    function_def(func: g, mod: m)
    field_reset(func: g, key: k)
  end

  @doc """
  A DOWN handler clause, identified by its calls or returned state. For gen_statem, use
  :info/:DOWN clause_event facts.
  """
  relation down_clause(func: func_id, tag: symbol), private: true

  @doc """
  The clause a return is in is a DOWN clause. A return every clause shares (`any()`)
  is in none.
  """
  relation in_down_clause(func: func_id, tag: clause_tag), private: true

  rule in_down_clause(h, {:tag, t}), do: down_clause(h, t)

  rule down_clause(h, ":DOWN"), do: clause_call(func: h, tag: ":DOWN")
  rule down_clause(h, ":DOWN"), do: returned_update(func: h, tag: {:tag, ":DOWN"})
  rule down_clause(h, t), do: clause_event(func: h, tag: t, type: ":info", content: ":DOWN")

  # A monitor taken with `tag: t` ends with a message tagged `t` in place of :DOWN: the
  # clause of its module that takes that tag is its DOWN clause.
  rule down_clause(h, t) do
    down_tag(m, t)
    function_def(func: h, mod: m)
    clause_call(func: h, tag: t)
  end

  rule down_clause(h, t) do
    down_tag(m, t)
    function_def(func: h, mod: m)
    returned_update(func: h, tag: {:tag, t})
  end

  rule down_clause(h, t) do
    down_tag(m, content)
    function_def(func: h, mod: m)
    clause_event(func: h, tag: t, type: ":info", content: content)
  end

  @doc "A tag a monitor taken in `mod` names for the message of its end (`monitor_option`)."
  relation down_tag(mod: module_name, tag: symbol), private: true

  rule down_tag(m, t) do
    monitor_option(func: f, option: "tag", value: t)
    function_def(func: f, mod: m)
  end

  @doc "A field set to an empty collection: every record in it goes."
  relation emptied(value: symbol), private: true

  facts emptied: [{"%{}"}, {"[]"}, {"\#{}"}]

  # Treat removal as releasing the monitor if its clause or helper demonitors or stops
  # the target process, including supervisor termination and exit signals.
  instance release_reach = BackwardSet

  rule release_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule release_reach.seed(g), do: demonitor_call(func: g)
  rule release_reach.seed(g), do: stop_site(func: g)

  relation stop_site(site: instr_id, func: func_id), private: true

  rule stop_site(x, g), do: supervisor_call(id: x, func: g, operation: "terminate_child")
  rule stop_site(x, g), do: process_signal_var(id: x, func: g, signal: "exit")

  rule stop_site(x, g), do: server_stop_call(x, g)

  relation clause_releases(callback: func_id, tag: symbol), private: true

  @doc """
  The clause of `callback` a return or a site is in releases the monitor. A return
  every clause shares (`any()`) is in no one clause, and none releases for it.
  """
  relation releases_in(callback: func_id, tag: clause_tag), private: true

  rule releases_in(h, {:tag, tag}), do: clause_releases(h, tag)

  rule clause_releases(h, tag) do
    demonitor_call(id: x, func: h)
    clause_call(x, h, tag)
  end

  rule clause_releases(h, tag) do
    stop_site(x, h)
    clause_call(x, h, tag)
  end

  rule clause_releases(h, tag) do
    call_instr(h, g, c)
    clause_call(c, h, tag)
    release_reach.reaches(g)
  end

  # A closure the clause hands to a call (`for {ref, _} <- entries, do:
  # Process.demonitor(ref)`, an `Enum.each/2`) is run from the clause as a helper is.
  rule clause_releases(h, tag) do
    fun_handed(id: c, caller: h, callee: g)
    clause_call(c, h, tag)
    release_reach.reaches(g)
  end

  @doc """
  A callback or helper drops the consulted store or last monitor record while the
  target may live, without releasing the monitor in that function or clause.
  """
  relation drops_record_of(func: func_id, monitor: instr_id), private: true

  rule drops_record_of(g, s) do
    ends_record_of(site: s, func: g, callback: h, tag: tag)
    not releases_in(h, tag)
    not release_reach.reaches(g)
    g != h
  end

  rule drops_record_of(h, s) do
    ends_record_of(site: s, func: h, callback: h, tag: tag)
    not releases_in(h, tag)
  end

  @doc """
  `func`, in `callback`'s clause for `tag`, drops a store the monitor at
  `site` consults (record_drop), or resets a field that forgets it
  (reset_forgets).
  """
  relation ends_record_of(site: instr_id, func: func_id, callback: func_id, tag: clause_tag),
    private: true

  rule ends_record_of(site: s, func: g, callback: h, tag: tag) do
    consulted_store(s, m, k)
    record_drop(mod: m, record: k, func: g, callback: h, tag: tag)
  end

  rule ends_record_of(site: s, func: g, callback: h, tag: tag) do
    reset_forgets(site: s, func: g, callback: h, tag: tag)
  end

  @doc """
  Related evidence: record-removal functions (`drop`) and callbacks that repeat the
  acquisition (`runs`). Repetition paths exclude once-only sites; dropped-reference
  paths also exclude state-guarded calls.
  """
  relation monitor_leak_frame(
             mod: module_name,
             site: instr_id,
             how: symbol,
             role: symbol,
             func: func_id
           )

  output monitor_leak_frame

  rule monitor_leak_frame(mod: m, site: s, how: "ended", role: "drop", func: g) do
    monitor_leak(mod: m, site: s, how: "ended")
    drops_record_of(g, s)
  end

  instance again_toward = BackwardUnguardedSameProcess[target: func_id]

  rule again_toward.seed(f, f) do
    monitor_taken_again(s)
    monitor_call(id: s, func: f)
  end

  rule again_toward.guarded(c), do: once_site(site: c)

  rule monitor_leak_frame(mod: m, site: s, how: how, role: "runs", func: r) do
    monitor_leak(mod: m, func: f, site: s, how: how)
    how != "dropped"
    again_toward.reaches(r, f)
    r != f
    again_root(func: r)
  end

  rule monitor_leak_frame(mod: m, site: s, how: "dropped", role: "runs", func: r) do
    monitor_leak(mod: m, func: f, site: s, how: "dropped")
    unasked.reaches(r, s)
    r != f
    again_root(func: r)
  end
end
