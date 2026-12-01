defmodule Argus.Rules.Analyses.Shutdown.Cleanup do
  @moduledoc """
  Shutdown trapping requirements. Use server_traps: some process entry leaves trap_exit
  set, allowing supervisor shutdown signals to reach terminate/2.
  """

  use Herbrand.Rules

  # Follow the supervisor shutdown reason
  #
  # Supervisors stop children with bare :shutdown. Start terminate/2 or terminate/3 with
  # that value in parameter 0, follow only selected calls (`shutdown_runs`), and
  # propagate unchanged arguments (`shutdown_handed`). `pos = -1` means no tracked
  # reason, so all calls remain reachable. Closure/reference edges without sites are also
  # followed. Tuple shutdown reasons describe different stop paths.

  # The rules below and in Argus.Rules.Analyses.Shutdown.SiblingCalls state two conditions inline.
  # The call at `id` in `func` runs when func holds the reason in `pos`: `shutdown_runs(id, func,
  # pos) or not shutdown_chooses(func, pos)`. It forwards the reason from func's parameter `pos` to
  # callee argument `arg`, or `arg = -1` when it does not: `shutdown_handed(id, func, pos, arg) or
  # (arg = -1 and not shutdown_handed(id, func, pos, _))`.

  @doc """
  Cleanup that matters on supervisor shutdown

  Count durable writes other than logging. Reads and resources automatically released
  at process exit are excluded. Follow only calls reachable with reason :shutdown;
  cleanup for other stop reasons is not expected on this path.
  """
  relation runs_on_shutdown(terminate: func_id, callee: func_id), private: true

  rule runs_on_shutdown(t, g) do
    terminate_callback(func: t)
    call_instr(t, g, id)
    shutdown_runs(id, t, 0) or not shutdown_chooses(t, 0)
  end

  rule runs_on_shutdown(t, g) do
    terminate_callback(func: t)
    call_edge(t, g)
    not call_instr(func: t, callee: g)
  end

  # Limit cleanup evidence to three calls from terminate: the direct shutdown call plus
  # two further hops. This captures nearby cleanup APIs without attributing deep
  # client-library internals to the terminating module.
  instance terminate_reach = Bounded[root: func_id], edge: call_edge, root: runs_on_shutdown

  fact terminate_reach.limit(2)

  # ── Cleanup a supervisor shutdown skips ──────────────────────────

  @doc """
  terminate/2 performs cleanup, but the server does not trap exits, so supervisor
  shutdown skips it. Unknown trap flags (may_trap) suppress this finding.
  """
  relation skipped_cleanup(mod: module_name, terminate: func_id, cleanup: instr_id), private: true

  rule skipped_cleanup(mod, terminate, cleanup) do
    terminate_callback(func: terminate, mod: mod)
    does_cleanup(terminate, cleanup)
    not may_trap(mod)
  end

  @doc """
  Cleanup at write has effects beyond the process's lifetime. Exclude resources the
  runtime automatically releases on exit.
  """
  relation does_cleanup(terminate: func_id, write: instr_id), private: true

  rule does_cleanup(terminate, write) do
    writes_on_shutdown(terminate, write)
    outlasts_process(write)
    not released_by_exit(write, terminate)
  end

  @doc """
  A cleanup write reachable during supervisor shutdown, directly in terminate/2 or
  through terminate_reach helpers.
  """
  relation writes_on_shutdown(terminate: func_id, write: instr_id), private: true

  rule writes_on_shutdown(t, id) do
    terminate_callback(func: t)
    impure_call(id: id, caller: t, mode: "write")
    shutdown_runs(id, t, 0) or not shutdown_chooses(t, 0)
  end

  rule writes_on_shutdown(t, id) do
    terminate_callback(func: t)
    terminate_reach.reaches(t, via)
    via != t
    impure_call(id: id, caller: via, mode: "write")
  end

  @doc """
  The call's effect leaves the process and stays done when it exits
  (durable_effect, `Argus.Rules.Clientlib.EffectModel`).
  """
  relation outlasts_process(call: instr_id), private: true

  rule outlasts_process(id) do
    impure_call(id: id, category: category)
    durable_effect(category)
  end

  @doc """
  Automatic release includes APIs in released_at_exit and writes to an owner-held ETS
  table that dies with the process. Classify the concrete call's effect API.
  """
  relation released_by_exit(call: instr_id, terminate: func_id), private: true

  rule released_by_exit(id, t) do
    writes_on_shutdown(t, id)
    impure_call(id: id, api: api)
    released_at_exit(api)
  end

  rule released_by_exit(id, t) do
    writes_on_shutdown(t, id)
    terminate_callback(func: t, mod: mod)
    own_table_released(mod, id)
  end

  @doc """
  Writes to named tables created by the module's init are released at exit when no heir
  preserves them. This includes table deletion. Unknown names, other owners, and
  heir-backed tables may survive, so their writes remain cleanup.
  """
  relation own_table_released(mod: module_name, id: instr_id), private: true

  rule own_table_released(mod, id) do
    cleanup_candidate(mod, id)
    ets_operation(id: id, table_ref: t)
    own_named_table(mod, t)
  end

  @doc "An ETS call terminate/2's cleanup rules ask about."
  relation cleanup_candidate(mod: module_name, id: instr_id), private: true

  rule cleanup_candidate(mod, id) do
    terminate_callback(func: t, mod: mod)
    impure_call(id: id, caller: t, category: "ets", mode: "write")
  end

  rule cleanup_candidate(mod, id) do
    terminate_callback(func: t, mod: mod)
    terminate_reach.reaches(t, via)
    impure_call(id: id, caller: via, category: "ets", mode: "write")
  end

  @doc """
  A named table created by init/1 remains owned until exit when its fully known options
  specify no heir and no operation transfers, renames or reconfigures it.
  """
  relation own_named_table(mod: module_name, table: symbol), private: true

  rule own_named_table(m, t) do
    init_function(m, i)
    ets_new(n, i, t)
    t != "dynamic"
    ets_options_known(n)
    named_site(n)
    not has_heir(n)
    not passed_on(t)
  end

  @doc "Ownership or options the table's code can change after it is made."
  relation passed_on(table: symbol), private: true

  rule passed_on(t), do: ets_operation(table_ref: t, operation: "give_away")
  rule passed_on(t), do: ets_operation(table_ref: t, operation: "rename")
  rule passed_on(t), do: ets_operation(table_ref: t, operation: "setopts")

  @doc """
  Cleanup findings: `never_runs` for known durable cleanup skipped without exit
  trapping, `unclear` for unclassified work skipped the same way, and `truncated` for
  trapping processes with cleanup unbounded by the shutdown timeout. Report once per
  module and kind; `cleanup_site` supplies call locations.
  """
  relation cleanup_defect(
             mod: module_name,
             behaviour: symbol,
             kind: symbol,
             category: symbol,
             api: func_id,
             via: func_id
           )

  output cleanup_defect

  # The headline: cleanup that a supervisor shutdown will skip entirely.
  rule cleanup_defect(
         mod: mod,
         behaviour: behaviour,
         kind: "never_runs",
         category: category,
         api: api,
         via: via
       ) do
    skipped_cleanup(mod, terminate, cleanup)
    terminate_callback(terminate, mod, behaviour)
    impure_call(id: cleanup, caller: via, api: api, category: category)
  end

  # Report unclassified terminate work separately and with lower confidence. The rule
  # establishes that supervisor shutdown skips it, but cannot establish what cleanup the
  # call performs.

  @doc """
  A non-trapping server's terminate/2 contains unclassified work but no known cleanup.
  Supervisor shutdown may skip required cleanup.
  """
  relation unclear_cleanup(mod: module_name, terminate: func_id, work: instr_id), private: true

  rule unclear_cleanup(mod, terminate, work) do
    terminate_callback(func: terminate, mod: mod)
    does_unclassified_work(terminate, work)
    not may_trap(mod)
    not terminate_does_cleanup(mod)
  end

  @doc """
  An unclassified call reachable during :shutdown, directly or within the bounded
  cleanup traversal. Exclude structural helper calls such as constructing structs or
  messages.
  """
  relation does_unclassified_work(terminate: func_id, work: instr_id), private: true

  rule does_unclassified_work(t, id) do
    terminate_callback(func: t)
    unknown_call(id: id, caller: t)
    shutdown_runs(id, t, 0) or not shutdown_chooses(t, 0)
  end

  rule does_unclassified_work(t, id) do
    terminate_callback(func: t)
    terminate_reach.reaches(t, via)
    via != t
    unknown_call(id: id, caller: via, api: api)
    not structural_call(api)
  end

  @doc """
  Known terminate/2 cleanup is already reported as never_runs. Suppress the weaker
  unclear finding for the same module.
  """
  relation terminate_does_cleanup(mod: module_name), private: true

  rule terminate_does_cleanup(mod) do
    terminate_callback(func: t, mod: mod)
    does_cleanup(terminate: t)
  end

  rule cleanup_defect(
         mod: mod,
         behaviour: behaviour,
         kind: "unclear",
         category: "",
         api: api,
         via: via
       ) do
    unclear_cleanup(mod, terminate, work)
    terminate_callback(terminate, mod, behaviour)
    unknown_call(id: work, caller: via, api: api)
  end

  # Slow work inside terminate, for a module that DOES trap exits — so the
  # callback is reached, but may not finish.

  @doc """
  A trapping server's terminate/2 performs unbounded cleanup, which may exceed the
  supervisor's shutdown timeout.
  """
  relation truncated_cleanup(mod: module_name, terminate: func_id, cleanup: instr_id),
    private: true

  rule truncated_cleanup(mod, terminate, cleanup) do
    terminate_callback(func: terminate, mod: mod)
    does_cleanup(terminate, cleanup)
    server_traps(mod)
    unbounded(cleanup)
  end

  @doc """
  The call has no bound of its own inside the shutdown timeout: network
  and port calls (slow_effect, `Argus.Rules.Clientlib.EffectModel`).
  """
  relation unbounded(call: instr_id), private: true

  rule unbounded(id) do
    impure_call(id: id, category: category)
    slow_effect(category)
  end

  rule cleanup_defect(
         mod: mod,
         behaviour: behaviour,
         kind: "truncated",
         category: category,
         api: api,
         via: via
       ) do
    truncated_cleanup(mod, terminate, cleanup)
    terminate_callback(terminate, mod, behaviour)
    impure_call(id: cleanup, caller: via, api: api, category: category)
  end

  @doc """
  Every call a cleanup_defect finding is about, where it is: the frames
  of the module's finding of that kind.
  """
  relation cleanup_site(
             mod: module_name,
             kind: symbol,
             api: func_id,
             via: func_id,
             site: instr_id
           )

  output cleanup_site

  rule cleanup_site(mod: mod, kind: "never_runs", api: api, via: via, site: id) do
    skipped_cleanup(mod: mod, cleanup: id)
    impure_call(id: id, caller: via, api: api)
  end

  rule cleanup_site(mod: mod, kind: "unclear", api: api, via: via, site: id) do
    unclear_cleanup(mod: mod, work: id)
    unknown_call(id: id, caller: via, api: api)
  end

  rule cleanup_site(mod: mod, kind: "truncated", api: api, via: via, site: id) do
    truncated_cleanup(mod: mod, cleanup: id)
    impure_call(id: id, caller: via, api: api)
  end
end
