defmodule Argus.Rules.Analyses.Shutdown.SiblingCalls do
  @moduledoc """
  Synchronous sibling calls during terminate

  Reverse shutdown order can leave a sibling unavailable, causing :noproc and aborting
  remaining cleanup. A matching try may cover the peer call or a helper on its path.
  Accept a general exit catch or tuple `{:noproc, _}`; bare :noproc matches stop
  failures, not GenServer.call's wrapped reason.
  """

  use Herbrand.Rules

  relation exit_guarded(call: instr_id), private: true

  rule exit_guarded(call), do: covered_by_catch(call: call, class: "exit")

  rule exit_guarded(call) do
    try_covers(id: t, func: f, call: call, kind: "try")
    catch_tuple_tag(id: t, func: f, class: "exit", tag: {:tag, ":noproc"})
  end

  @doc """
  For dependencies or fun edges without a call site, any matching exit handler in the
  function suppresses the finding. This fallback may over-suppress.
  """
  relation catches_exit(func: func_id), private: true

  rule catches_exit(f), do: catches_class(f, "exit")
  rule catches_exit(f), do: catch_tuple_tag(func: f, class: "exit", tag: {:tag, ":noproc"})

  @doc """
  A synchronous dependency on another module's server. Exclude private connections the
  module started for itself (private_dependency).
  """
  relation waits_on(func: func_id, mod: module), private: true

  rule waits_on(f, m) do
    sync_dependency(f, m)
    not private_dependency(f, m)
  end

  @doc """
  The call that invokes a function value, either through a receiving API such as
  Enum.each or a resolved apply.
  """
  relation fun_site(func: func_id, callee: func_id, id: instr_id), private: true

  rule fun_site(f, g, id), do: fun_handed(id: id, caller: f, callee: g)
  rule fun_site(f, g, id), do: resolved_apply(id, f, g)

  @doc """
  The call waiting on mod, resolved directly, by message tag, or through a passed
  synchronous-API fun. For a fun, use its receiving call for try coverage.
  """
  relation wait_site(func: func_id, mod: module, id: instr_id), private: true

  rule wait_site(f, m, id), do: sync_site(f, m, id)

  rule wait_site(f, {:mod, m}, id) do
    genserver_sync_api(g, m)
    fun_site(f, g, id)
    not call_instr(func: f, callee: g)
    function_def(func: f, mod: fm)
    fm != m
  end

  rule wait_site(f, {:mod, m}, id), do: tag_attributed_call(id: id, func: f, mod: m)

  @doc """
  Shutdown call paths

  Follow at most three same-process calls reachable for :shutdown, stopping at
  exit-catching handlers. `pos` tracks the reason parameter; `first` records
  terminate's first call site. For fun edges, test the receiving call's coverage
  (`fun_site`); use function-wide catches only when no such site exists. Spawned funs
  are outside terminate's exception scope. Funs enter without a tracked reason.
  """
  relation stop_path(terminate: func_id, func: func_id, pos: number, first: where), private: true

  rule stop_path(terminate: t, func: t, pos: 0, first: {:nowhere}), do: is_terminate(func: t)

  rule stop_path(terminate: t, func: f, pos: pos, first: first) do
    stop_step(terminate: t, func: f, pos: pos, first: first)
  end

  # The longest path followed from terminate, in calls. Both rules that
  # lengthen a path stop at it: a wait further down is not read as
  # terminate's.
  @max_stop_depth 3

  @doc "Calls one or more from terminate, at the fewest calls."
  relation stop_step(
             terminate: func_id,
             func: func_id,
             pos: number,
             first: where,
             depth: min(number)
           ),
           private: true

  rule stop_step(terminate: t, func: g, pos: arg, first: {:at, call}, depth: 1) do
    is_terminate(func: t)
    stop_call_edge(func: t, pos: 0, callee: g, arg: arg, call: call)
  end

  rule stop_step(terminate: t, func: g, pos: -1, first: {:nowhere}, depth: 1) do
    is_terminate(func: t)
    stop_fun_edge(t, 0, g)
  end

  rule stop_step(terminate: t, func: h, pos: arg, first: first, depth: d + 1) do
    stop_step(terminate: t, func: g, pos: pos, first: first, depth: d)
    d < @max_stop_depth
    stop_call_edge(func: g, pos: pos, callee: h, arg: arg)
  end

  rule stop_step(terminate: t, func: h, pos: -1, first: first, depth: d + 1) do
    stop_step(terminate: t, func: g, pos: pos, first: first, depth: d)
    d < @max_stop_depth
    stop_fun_edge(g, pos, h)
  end

  @doc """
  An unguarded shutdown-path call from func to callee, forwarding the shutdown reason
  from pos to arg when applicable.
  """
  relation stop_call_edge(
             func: func_id,
             pos: number,
             callee: func_id,
             arg: number,
             call: instr_id
           ),
           private: true

  rule stop_call_edge(func: f, pos: pos, callee: g, arg: arg, call: call) do
    stop_path(func: f, pos: pos)
    call_instr(f, g, call)
    shutdown_runs(call, f, pos) or not shutdown_chooses(f, pos)
    not exit_guarded(call)

    shutdown_handed(id: call, func: f, pos: pos, arg: arg) or
      ((arg = -1) and not shutdown_handed(id: call, func: f, pos: pos))
  end

  @doc """
  A site-less fun edge runs during shutdown if its receiving call is reached,
  unguarded, and same-process. Without such a call, require no function-wide exit
  handler.
  """
  relation stop_fun_edge(func: func_id, pos: number, callee: func_id), private: true

  rule stop_fun_edge(f, pos, g) do
    stop_path(func: f, pos: pos)
    fun_site(f, g, call)
    not call_instr(func: f, callee: g)
    shutdown_runs(call, f, pos) or not shutdown_chooses(f, pos)
    not exit_guarded(call)
    not starts_a_process(call)
    not runs_elsewhere(f, g)
  end

  rule stop_fun_edge(f, pos, g) do
    stop_path(func: f, pos: pos)
    call_edge(f, g)
    not call_instr(func: f, callee: g)
    not fun_site(func: f, callee: g)
    not catches_exit(f)
    not runs_elsewhere(f, g)
  end

  @doc """
  An unguarded synchronous wait reached on the shutdown path. Use an empty site when
  only a function-level dependency is available and no exit catch exists there.
  Reason-aware client APIs count only if their :shutdown path waits.
  """
  relation stop_wait(terminate: func_id, func: func_id, mod: module, site: where), private: true

  rule stop_wait(terminate: t, func: f, mod: {:mod, m}, site: {:at, id}) do
    stop_path(terminate: t, func: f, pos: pos)
    waits_on(f, {:mod, m})
    wait_site(f, {:mod, m}, id)
    shutdown_runs(id, f, pos) or not shutdown_chooses(f, pos)
    not exit_guarded(id)
    not api_handed(func: f, pos: pos, id: id, mod: m)
  end

  rule stop_wait(terminate: t, func: f, mod: {:mod, m}, site: {:at, id}) do
    stop_path(terminate: t, func: f, pos: pos)
    waits_on(f, {:mod, m})
    wait_site(f, {:mod, m}, id)
    shutdown_runs(id, f, pos) or not shutdown_chooses(f, pos)
    not exit_guarded(id)
    api_handed(func: f, pos: pos, id: id, mod: m, api: g, arg: arg)
    api_waits_holding(g, arg, m)
  end

  rule stop_wait(terminate: t, func: f, mod: m, site: {:nowhere}) do
    stop_path(terminate: t, func: f)
    waits_on(f, m)
    not wait_site(func: f, mod: m)
    not catches_exit(f)
  end

  @doc """
  The call at `id`, where `func` holds the reason in `pos`, hands it to
  mod's client API `api` (genserver_sync_api) as argument `arg`.
  """
  relation api_handed(
             func: func_id,
             pos: number,
             id: instr_id,
             mod: module_name,
             api: func_id,
             arg: number
           ),
           private: true

  rule api_handed(func: f, pos: pos, id: id, mod: m, api: g, arg: arg) do
    stop_path(func: f, pos: pos)
    shutdown_handed(id: id, func: f, pos: pos, arg: arg)
    call_instr(f, g, id)
    genserver_sync_api(g, m)
  end

  @doc """
  Follow mod's client API with :shutdown in parameter pos. Retain only selected calls
  while forwarding the reason; calls losing it enter with all clauses possible.
  """
  relation api_waits_holding(func: func_id, pos: number, mod: module_name),
    private: true,
    demand: [:func, :pos, :mod]

  # What api_waits_holding is asked of: the APIs a stop's call hands the
  # reason to, and what they hand it on to.
  #

  rule api_waits_holding_asked(g, arg, m), do: api_handed(mod: m, api: g, arg: arg)

  rule api_waits_holding_asked(h, arg, m) do
    api_waits_holding_asked(g, pos, m)
    call_instr(g, h, id)
    shutdown_runs(id, g, pos) or not shutdown_chooses(g, pos)
    shutdown_handed(id: id, func: g, pos: pos, arg: arg)
  end

  rule api_waits_holding(g, pos, m) do
    function_def(func: g, mod: m)
    sync_call_site(id: id, caller_func: g)
    shutdown_runs(id, g, pos) or not shutdown_chooses(g, pos)
    not calls_other_server(g, m)
  end

  rule api_waits_holding(g, pos, m) do
    call_instr(g, h, id)
    shutdown_runs(id, g, pos) or not shutdown_chooses(g, pos)
    not shutdown_handed(id: id, func: g, pos: pos)
    sync_caller_in(h, m)
  end

  rule api_waits_holding(g, pos, m) do
    call_instr(g, h, id)
    shutdown_runs(id, g, pos) or not shutdown_chooses(g, pos)
    shutdown_handed(id: id, func: g, pos: pos, arg: arg)
    api_waits_holding(h, arg, m)
  end

  rule api_waits_holding(g, pos, m) do
    call_edge(g, h)
    not call_instr(func: g, callee: h)
    sync_caller_in(h, m)
  end

  @doc """
  `func` is a function of mod's that makes a synchronous call, or reaches
  one (reaches_sync_caller_in, `Argus.Rules.Clientlib.Calls`), whatever it holds.
  """
  relation sync_caller_in(func: func_id, mod: module_name), private: true

  rule sync_caller_in(h, m) do
    function_def(func: h, mod: m)
    sync_call(caller_func: h)
    not calls_other_server(h, m)
  end

  rule sync_caller_in(h, m), do: reaches_sync_caller_in(h, m)

  @doc """
  Sibling teardown output. `phase = terminate` describes waits on possibly stopped
  siblings; `handler` describes stopping a sibling still owned by its supervisor.
  `handler` identifies the callback, `via` the waiting function, `site` its direct
  unguarded call when known, and `sup_site` their common supervision site.
  """
  relation teardown_touches_sibling(
             mod: module_name,
             sibling: module_name,
             phase: symbol,
             kind: symbol,
             via: func_id,
             supervisor: module_name,
             handler: func_id,
             site: where,
             supervisor_site: where
           )

  output teardown_touches_sibling

  # When the sibling is already gone
  #
  # `call`: reverse shutdown order stops later sibling branches first.
  # `call_restart`: an earlier direct child crashes under rest_for_one or one_for_all,
  # triggering this module's teardown. A crash contained by a nested supervisor does not
  # qualify.
  # Use the common supervisor's branch order, and require exit trapping so terminate runs
  # on :shutdown. Unknown order or strategy yields the less certain `call_unordered`.
  # Limits: unmodeled brutal_kill specs can produce false reports; escalated failures
  # from nested supervisors can be missed. Tests of transformed shutdown reasons and
  # opaque calls lose the tracked reason and retain every reachable call.

  @doc """
  terminate/2 calls a sibling with no try taking the exit, its process
  traps exits, and the supervisor's shutdown stops that sibling first.
  """
  relation call_to_stopped_sibling(
             mod: module_name,
             terminate: func_id,
             via: func_id,
             sibling: module_name,
             supervisor: module_name
           ),
           private: true

  rule call_to_stopped_sibling(
         mod: mod,
         terminate: terminate,
         via: via,
         sibling: sibling,
         supervisor: sup
       ) do
    terminate_waits_unguarded(mod: mod, terminate: terminate, via: via, other: {:mod, sibling})
    server_traps(mod)
    stops_before(sup, sibling, mod)
  end

  @doc """
  A trapping server's terminate/2 calls an earlier sibling without catching exits.
  Under rest_for_one, that sibling's crash triggers this cleanup after the sibling is
  gone.
  """
  relation call_to_crashed_sibling(
             mod: module_name,
             terminate: func_id,
             via: func_id,
             sibling: module_name,
             supervisor: module_name
           ),
           private: true

  rule call_to_crashed_sibling(
         mod: mod,
         terminate: terminate,
         via: via,
         sibling: sibling,
         supervisor: sup
       ) do
    terminate_waits_unguarded(mod: mod, terminate: terminate, via: via, other: {:mod, sibling})
    server_traps(mod)
    stops_before(sup, mod, sibling)
    crash_restarts_later(sup, sibling)
  end

  @doc """
  A trapping server's terminate/2 calls a sibling without catching exits, and
  supervision order or strategy does not establish whether the sibling remains alive.
  """
  relation call_to_sibling_in_unknown_order(
             mod: module_name,
             terminate: func_id,
             via: func_id,
             sibling: module_name,
             supervisor: module_name
           ),
           private: true

  rule call_to_sibling_in_unknown_order(
         mod: mod,
         terminate: terminate,
         via: via,
         sibling: sibling,
         supervisor: sup
       ) do
    terminate_waits_unguarded(mod: mod, terminate: terminate, via: via, other: {:mod, sibling})
    server_traps(mod)
    order_unsettled(sup, sibling, mod)
  end

  @doc """
  During shutdown, mod waits on other without catching exits. `via` identifies
  terminate/2 or the helper making the wait.
  """
  relation terminate_waits_unguarded(
             mod: module_name,
             terminate: func_id,
             via: func_id,
             other: module
           ),
           private: true

  rule terminate_waits_unguarded(mod: mod, terminate: t, via: via, other: other) do
    is_terminate(t, mod)
    stop_wait(terminate: t, func: via, mod: other)
  end

  @doc """
  `later` sits in a branch of sup listed after one that holds
  `earlier`: the branch is `later` itself, or a supervisor above it.
  """
  relation started_after(supervisor: module_name, later: module_name, earlier: module_name),
    private: true

  rule started_after(sup, later, earlier) do
    starts_before(supervisor: sup, earlier: earlier, later: later)
    later != earlier
  end

  @doc """
  sup's shutdown stops `first` before `other`: first's branch was
  started after other's, and never before it.
  """
  relation stops_before(supervisor: module_name, first: module_name, other: module_name),
    private: true

  rule stops_before(sup, first, other) do
    started_after(sup, first, other)
    not started_after(sup, other, first)
  end

  @doc """
  A strategy under which a child's crash makes the supervisor terminate
  the children started after it.
  """
  relation restarts_later_siblings(supervisor: module_name), private: true, inline: true

  rule restarts_later_siblings(sup), do: supervisor(sup, "rest_for_one")
  rule restarts_later_siblings(sup), do: supervisor(sup, "one_for_all")

  @doc """
  `child`'s crash makes sup terminate the children started after it:
  child is sup's own, under rest_for_one or one_for_all.
  """
  relation crash_restarts_later(supervisor: module_name, child: module_name), private: true

  rule crash_restarts_later(sup, child) do
    supervisor_child(supervisor: sup, child_mod: child)
    restarts_later_siblings(sup)
  end

  @doc """
  sup's strategy is one argus read: one_for_one, rest_for_one or
  one_for_all.
  """
  relation strategy_known(supervisor: module_name), private: true

  rule strategy_known(sup), do: supervisor(sup, "one_for_one")
  rule strategy_known(sup), do: restarts_later_siblings(sup)

  @doc """
  Shutdown order is uncertain when module placements overlap or an earlier direct
  sibling's restart effect depends on an unread supervisor strategy.
  """
  relation order_unsettled(supervisor: module_name, sibling: module_name, mod: module_name),
    private: true

  rule order_unsettled(sup, sibling, mod) do
    started_after(sup, sibling, mod)
    started_after(sup, mod, sibling)
  end

  rule order_unsettled(sup, sibling, mod) do
    stops_before(sup, mod, sibling)
    supervisor_child(supervisor: sup, child_mod: sibling)
    not strategy_known(sup)
  end

  rule teardown_touches_sibling(
         mod: mod,
         sibling: sibling,
         phase: "terminate",
         kind: "call",
         via: via,
         supervisor: sup,
         handler: func,
         site: site,
         supervisor_site: sup_site
       ) do
    call_to_stopped_sibling(
      mod: mod,
      terminate: func,
      via: via,
      sibling: sibling,
      supervisor: sup
    )

    stop_wait(terminate: func, func: via, mod: {:mod, sibling}, site: site)
    supervisor_site_or_empty(sup, sup_site)
  end

  rule teardown_touches_sibling(
         mod: mod,
         sibling: sibling,
         phase: "terminate",
         kind: "call_restart",
         via: via,
         supervisor: sup,
         handler: func,
         site: site,
         supervisor_site: sup_site
       ) do
    call_to_crashed_sibling(
      mod: mod,
      terminate: func,
      via: via,
      sibling: sibling,
      supervisor: sup
    )

    stop_wait(terminate: func, func: via, mod: {:mod, sibling}, site: site)
    supervisor_site_or_empty(sup, sup_site)
  end

  rule teardown_touches_sibling(
         mod: mod,
         sibling: sibling,
         phase: "terminate",
         kind: "call_unordered",
         via: via,
         supervisor: sup,
         handler: func,
         site: site,
         supervisor_site: sup_site
       ) do
    call_to_sibling_in_unknown_order(
      mod: mod,
      terminate: func,
      via: via,
      sibling: sibling,
      supervisor: sup
    )

    stop_wait(terminate: func, func: via, mod: {:mod, sibling}, site: site)
    supervisor_site_or_empty(sup, sup_site)
  end

  @doc """
  Anchor at the earliest terminate call toward the sibling wait. With no call
  instruction, use terminate itself unless the anonymous helper's location already
  supplies the anchor.
  """
  relation terminate_path(handler: func_id, via: func_id, call: where),
    prefer: [by: [:handler, :via]]

  output terminate_path

  relation terminate_step(handler: func_id, via: func_id, call: instr_id), private: true

  rule terminate_step(t, via, call) do
    teardown_touches_sibling(phase: "terminate", via: via, handler: t)
    stop_path(terminate: t, func: via, first: {:at, call})
  end

  rule terminate_path(t, via, {:at, call}), do: terminate_step(t, via, call)

  rule terminate_path(t, via, {:nowhere}), tier: 1 do
    teardown_touches_sibling(phase: "terminate", via: via, handler: t)
    via != t
    not closure_in_terminate(t, via)
  end

  @doc """
  The helper is an anonymous function written inside terminate/2
  (`M:-terminate/2-fun-0-/1`): its line is inside terminate/2's source.
  """
  relation closure_in_terminate(handler: func_id, via: func_id), private: true

  rule closure_in_terminate(t, via) do
    teardown_touches_sibling(phase: "terminate", via: via, handler: t)
    closure_of(closure: via, parent: t)
  end

  @doc """
  A supervisor the facts place without the instruction that defines its
  tree anchors with an empty site: every rule's `sup` has a row here.
  """
  relation supervisor_site_or_empty(supervisor: module_name, site: where),
    prefer: [by: [:supervisor]]

  rule supervisor_site_or_empty(sup, site), do: supervisor_site(sup, site)
  rule supervisor_site_or_empty(sup, {:nowhere}), tier: 1, do: sibling(supervisor: sup)

  rule supervisor_site_or_empty(sup, {:nowhere}),
    tier: 1,
    do: dynamic_child(supervisor: {:mod, sup})
end
