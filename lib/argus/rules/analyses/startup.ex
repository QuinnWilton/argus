defmodule Argus.Rules.Analyses.Startup do
  @moduledoc """
  Startup ordering and blocking defects: waits during init, dependencies on later
  siblings, unretriable connects, global locks, continuation races, and state
  initialized after children begin serving.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.SiteCalls
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.ProcessStatem
  include Argus.Rules.Clientlib.ResolvedCalls
  include Argus.Rules.Clientlib.Vocabulary
  include Argus.Rules.Clientlib.GlobalReach
  include Argus.Rules.Clientlib.Order
  include Argus.Rules.Clientlib.Trapping
  include Argus.Rules.Clientlib.TimerFlush
  include Argus.Rules.Clientlib.Tooling

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  @doc """
  Outputs
  `blocks_on_peer`: an init or continue phase depending on a peer. Kinds cover calls,
  casts, supervisor operations, blocking handlers, parent calls, global locks
  (unbounded, assumed, or bounded), and remote operations. `dependency` is the peer
  (`peer(module)`), a lock's nodes or `unnamed()`; `detail` identifies the operation
  or conditionality, a constructor for each kind's. `ordering` is later, earlier,
  parent, unknown, or empty; `sup` identifies the tree. Later-sibling findings anchor at the tree, others at the
  call.
  `unbounded_effect_in_init`: an infinity socket receive, unbounded receive,
  peer-lifetime-bounded receive (`down`), enter_loop before acknowledgement, or connect
  without retry.
  `deferral_defect`: a cancellable init timeout or a continuation catch turning a
  deadlock into a restart loop. Detail gives the timeout or supervisor.
  """
  relation blocks_on_peer(
             mod: symbol,
             phase: symbol,
             dependency: waited_on,
             kind: dependency_kind,
             ordering: symbol,
             supervisor: symbol,
             site: where,
             detail: peer_detail
           )

  output blocks_on_peer

  @doc """
  Priors may classify receive/down waits as local. Set peer to "local" with confidence
  permille; otherwise use an empty peer and zero confidence.
  """
  relation unbounded_effect_in_init(
             mod: module_name,
             kind: init_effect_kind,
             api: func_id,
             site: where,
             peer: symbol,
             permille: number
           )

  output unbounded_effect_in_init

  # What an init does that may not end: a wait it starts with.
  type init_effect_kind :: one_of("connect", "down", "enter_loop", "receive", "recv")

  @doc """
  What the rules below find, before a prior says whether the peer answers. `api` is
  the function that waits, the one that enters the loop, or the connect called.
  """
  relation init_effect(mod: module_name, kind: init_effect_kind, api: func_id, site: where)

  relation deferral_defect(mod: module_name, kind: symbol, site: where, detail: symbol)
  output deferral_defect

  # Work holding startup
  #
  # The starter waits until init returns or calls init_ack. Same-process work before that
  # point holds startup; subsequent work belongs to the running server.

  @doc """
  An operation or function on a process init's stack before acknowledgement, including
  supervisor/distributed calls, socket waits, receives, and server loops.
  """
  relation holds_start(init: func_id, what: symbol)

  rule holds_start(init, what) do
    is_init(init)
    own_stack.reaches(init, what)
  end

  # RPCs on init/1's own stack before acknowledgement. Argus.Rules.Analyses.Blocking excludes
  # these sites so startup reports each wait once; see rpc_during_init.
  rule holds_start(init, rpc), do: rpc_during_init(init, rpc)

  # Distributed operations called directly by init/1. Only RPC tracking follows helpers;
  # helper-local registrations, node operations and store operations are not covered
  # here.
  rule holds_start(init, op) do
    is_init(init)
    distributed_operation(operation: op, func: init)
    not start_acked(op, init)
  end

  # Same-process work before startup acknowledgement (a walk over `before_ack_edge`). Exclude
  # detached funs, post-ack calls, and logging/telemetry side paths. Traverse backward
  # from supervisor calls, unbounded socket/receive waits, and server loops.
  instance own_stack = Backward[target: symbol], edge: before_ack_edge

  rule own_stack.seed(g, site) do
    supervisor_management_call(id: site, func: g)
    not start_acked(site, g)
  end

  rule own_stack.seed(f, text) do
    reads_socket_without_timeout(f)
    func_text(f, text)
  end

  rule own_stack.seed(f, text) do
    receives_without_timeout(func: f)
    func_text(f, text)
  end

  rule own_stack.seed(f, text) do
    enters_loop_at(func: f)
    func_text(f, text)
  end

  # ══ Synchronous calls from init/1 ═══════════════════════════════════

  @doc """
  init/1 waits on a process not known to start earlier in any supervision tree. That
  process may be unavailable during startup.
  """
  relation call_to_unplaced_peer_during_init(mod: module_name, peer: module)

  rule call_to_unplaced_peer_during_init(mod, {:mod, peer}) do
    calls_during_init(mod, {:mod, peer})
    not already_running(mod, peer)
    not later_sibling_call(mod, peer)
  end

  @doc """
  mod's init/1 holds its start on a synchronous call to `peer`: on its own
  stack, before it acknowledges its start (init_dependency "call",
  `Argus.Rules.Clientlib.Entries`).
  """
  relation calls_during_init(mod: module_name, peer: module), inline: true

  rule calls_during_init(mod, peer), do: init_dependency(mod: mod, to_mod: peer, kind: "call")

  @doc """
  The peer is running when mod's init/1 calls it: it starts earlier under
  the same supervisor, or under another supervision tree.
  """
  relation already_running(mod: module_name, peer: module_name)

  rule already_running(mod, peer), do: init_safe_sibling(mod, peer)
  rule already_running(mod, peer), do: init_safe_cross_supervisor(mod, peer)

  @doc """
  Later-sibling and post-tree dependencies are reported by start-order rules with their
  ordering evidence. Do not also report them as unordered calls.
  """
  relation later_sibling_call(child: module_name, dependency: module_name)

  rule later_sibling_call(child, dep) do
    later_sibling_dependency(child: child, dependency: dep, kind: "call")
  end

  rule later_sibling_call(child, dep), do: after_tree_dependency(child: child, dependency: dep)

  # ── Supervision-aware filtering ────────────────────────────────────────

  @doc "True when both modules appear under a common supervisor's subtree."
  relation shares_supervisor(child: module_name, dependency: module_name)

  rule shares_supervisor(child, dep) do
    child_subtree(supervisor: sup, mod: child)
    child_subtree(supervisor: sup, mod: dep)
    child != dep
  end

  @doc """
  A module with a behaviour and start_link/1 is very likely supervised,
  even when we can't statically determine which supervisor owns it.
  """
  relation likely_supervised(mod: module_name)

  rule likely_supervised(mod), do: child_subtree(mod: mod)

  rule likely_supervised(mod) do
    behaves_as(mod: mod)
    function_def(mod: mod, name: "start_link", arity: 1)
  end

  @doc """
  The callee starts earlier under the same supervisor, so it is running
  when this init runs.
  """
  relation init_safe_sibling(child: module_name, dependency: module_name)

  rule init_safe_sibling(child, dep) do
    calls_during_init(child, {:mod, dep})
    starts_before(earlier: dep, later: child)
  end

  @doc """
  Assume a dependency in a disjoint supervision tree is already running. Require at
  least one module to have positive supervision evidence so missing facts alone cannot
  suppress a wait.
  """
  relation init_safe_cross_supervisor(child: module_name, dependency: module_name)

  rule init_safe_cross_supervisor(child, dep) do
    calls_during_init(child, {:mod, dep})
    child_subtree(mod: child)
    likely_supervised(dep)
    not shares_supervisor(child, dep)
  end

  rule init_safe_cross_supervisor(child, dep) do
    calls_during_init(child, {:mod, dep})
    likely_supervised(child)
    child_subtree(mod: dep)
    not shares_supervisor(child, dep)
  end

  # ── Conditional paths ──────────────────────────────────────────────────

  @doc """
  The dependency holds on every path through init: the first hop out of
  init is not control-dependent on a branch.
  """
  relation unconditional_sync_call_in_init(mod: module_name, callee: module)

  # Require the specific dependency call to be unconditional and before acknowledgement.
  # An unrelated unconditional call or post-ack edge cannot establish this.
  rule unconditional_sync_call_in_init(mod, callee) do
    init_function(mod, func)
    sync_site(func, callee, id)
    not conditional_call(id)
    not start_acked(id, func)
  end

  rule unconditional_sync_call_in_init(mod, {:mod, callee}) do
    init_function(mod, func)
    tag_resolved_site(id: id, func: func, kind: "call", mod: callee)
    sync_call_site(id: id, caller_func: func, callee_mod: t)
    unresolved_target(t)
    not conditional_call(id)
    not start_acked(id, func)
  end

  rule unconditional_sync_call_in_init(mod, callee) do
    init_function(mod, func)
    unconditional_call_edge(func, g)
    not acked_edge(func, g)
    reaches_sync_dependency(g, callee)
  end

  rule unconditional_sync_call_in_init(mod, {:mod, callee}) do
    init_function(mod, func)
    unconditional_call_edge(func, g)
    not acked_edge(func, g)
    genserver_sync_api(g, callee)
    mod != callee
  end

  @doc """
  The pre-ack call in init leading to the wait, directly or through a helper/API.
  Prefer an unconditional site when available. Use an empty site, falling back to
  init's head, when no call instruction represents the path.
  """
  relation init_wait_site(mod: module_name, callee: module, site: instr_id)

  rule init_wait_site(mod, callee, id) do
    calls_during_init(mod, callee)
    init_function(mod, f)
    sync_site(f, callee, id)
    not start_acked(id, f)
  end

  rule init_wait_site(mod, {:mod, callee}, id) do
    calls_during_init(mod, {:mod, callee})
    init_function(mod, f)
    tag_resolved_site(id: id, func: f, kind: "call", mod: callee)
    not start_acked(id, f)
  end

  rule init_wait_site(mod, callee, id) do
    calls_during_init(mod, callee)
    init_function(mod, f)
    call_instr(f, g, id)
    not start_acked(id, f)
    not side_call(f, g)
    reaches_sync_dependency(g, callee)
  end

  # A task init/1 awaits (awaits_task): the wait is at its start.
  rule init_wait_site(mod, callee, id) do
    calls_during_init(mod, callee)
    init_function(mod, f)
    awaits_task(f, id, runs)
    not start_acked(id, f)
    reaches_sync_dependency(g, callee)
    runs = {:function, g}
  end

  @doc """
  Where init waits on `callee`: at its unconditional sites when it has
  any, else at every site, else at no site (the empty one).
  """
  relation init_wait(mod: module_name, callee: module, site: where), prefer: [by: [:mod, :callee]]

  rule init_wait(mod, callee, {:at, id}) do
    init_wait_site(mod, callee, id)
    not conditional_call(id)
  end

  rule init_wait(mod, callee, {:at, id}), tier: 1, do: init_wait_site(mod, callee, id)
  rule init_wait(mod, callee, {:nowhere}), tier: 2, do: calls_during_init(mod, callee)

  # ── The report ─────────────────────────────────────────────────────────

  # `detail` is unconditional if some path reaches the call on every init run. It is
  # conditional if every path crosses a branch-guarded call in init.
  rule blocks_on_peer(
         mod: mod,
         phase: "init",
         dependency: {:peer, peer},
         kind: "call",
         ordering: "unknown",
         supervisor: "",
         site: site,
         detail: {:unconditional}
       ) do
    call_to_unplaced_peer_during_init(mod, peer)
    unconditional_sync_call_in_init(mod, peer)
    init_wait(mod, peer, site)
  end

  rule blocks_on_peer(
         mod: mod,
         phase: "init",
         dependency: {:peer, peer},
         kind: "call",
         ordering: "unknown",
         supervisor: "",
         site: site,
         detail: {:conditional}
       ) do
    call_to_unplaced_peer_during_init(mod, peer)
    not unconditional_sync_call_in_init(mod, peer)
    init_wait(mod, peer, site)
  end

  # Supervisor management calls during init
  #
  # These synchronous calls hold startup: start_child waits for the new child's init,
  # terminate_child for shutdown, and a call to the parent can deadlock. Include every
  # management operation because any may wait on the startup sequence it blocks, but a
  # task start (answers_without_init).

  @doc """
  Before acknowledging startup, init/1 calls a supervisor. Startup waits for that call
  and for any child initialization it triggers.
  """
  relation supervisor_call_during_init(mod: module_name, call: instr_id)

  rule supervisor_call_during_init(mod, call) do
    init_function(mod, init)
    holds_start(init, call)
    manages_supervisor(call)
    not answers_without_init(mod, call)
  end

  @doc """
  The supervisor answers without waiting on a child's init/1 or on anyone
  mod's start waits for. A Task.Supervisor start spawns the task, which
  acknowledges its start before it runs its function: the call returns
  once the supervisor has spawned it, whatever the task then does, and a
  Task.Supervisor has no other children to wait on. Only one that starts
  mod itself (a named dynamic_child) is mid-start of mod and does not
  answer.
  """
  relation answers_without_init(mod: module_name, call: instr_id)

  rule answers_without_init(mod, call) do
    init_function(mod: mod)

    supervisor_management_call(id: call, api: "Task.Supervisor", operation: op, target: sup)
    child_creating_operation(op)
    not started_under(mod, sup)
  end

  @doc "mod is started under the supervisor a call's target names."
  relation started_under(mod: module_name, supervisor: module)

  rule started_under(mod, {:mod, sup}), do: starts_under(mod, sup)

  @doc "mod is started under the supervisor named `sup`."
  relation starts_under(mod: module_name, supervisor: module_name)

  rule starts_under(mod, sup) do
    dynamic_child(supervisor: {:mod, sup}, child_mod: mod)
  end

  @doc """
  The call is Supervisor.start_child/2 or one of its relatives, a
  GenServer.call into a supervisor (supervisor_management_call,
  `Argus.Rules.Clientlib.Supervision`).
  """
  relation manages_supervisor(call: instr_id), inline: true

  rule manages_supervisor(call), do: supervisor_management_call(id: call)

  rule blocks_on_peer(
         mod: mod,
         phase: "init",
         dependency: {:peer, target},
         kind: "sup",
         ordering: "",
         supervisor: "",
         site: {:at, call},
         detail: {:management, api, op}
       ) do
    supervisor_call_during_init(mod, call)
    supervisor_management_call(id: call, api: api, operation: op, target: target)
  end

  # ── A server that blocks in its handler ────────────────────────────────

  @doc """
  init/1 calls an existing server whose handler may wait indefinitely, leaving startup
  dependent on that wait.
  """
  relation call_to_blocking_server_during_init(
             mod: module_name,
             server: module_name,
             handler: func_id,
             wait: symbol
           )

  rule call_to_blocking_server_during_init(mod: mod, server: server, handler: handler, wait: wait) do
    calls_during_init(mod, {:mod, server})
    already_running(mod, server)
    handler_blocks(server, handler, wait)
  end

  rule blocks_on_peer(
         mod: mod,
         phase: "init",
         dependency: {:peer, {:mod, server}},
         kind: "blocking_server",
         ordering: "earlier",
         supervisor: "",
         site: {:at, as(wait, instr_id)},
         detail: {:handler, handler}
       ) do
    call_to_blocking_server_during_init(mod: mod, server: server, handler: handler, wait: wait)
  end

  @doc """
  A target server handler with a provably unbounded wait, including infinity peer calls
  and unbounded supervisor operations. Any callback can block the request from init.
  This reporting predicate requires evidence of a wait; blocking's suppression
  predicate `answers_straight_away` instead requires proof that the handler answers.
  """
  relation handler_blocks(mod: module_name, handler: func_id, operation_site: symbol)

  rule handler_blocks(mod, h, site) do
    handler_function(mod, h)
    supervisor_management_call(id: site, func: h, operation: op)
    unbounded_supervisor_operation(op)
  end

  rule handler_blocks(mod, h, site) do
    handler_function(mod, h)
    own_stack.reaches(h, site)
    supervisor_management_call(id: site, operation: op)
    unbounded_supervisor_operation(op)
  end

  rule handler_blocks(mod, h, site) do
    handler_function(mod, h)
    sync_call_site(id: site, caller_func: h, timeout: {:forever})
  end

  instance infinite_call_reach = Backward[target: symbol]

  rule infinite_call_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule infinite_call_reach.seed(g, site) do
    sync_call_site(id: site, caller_func: g, timeout: {:forever})
  end

  rule handler_blocks(mod, h, site) do
    handler_function(mod, h)
    infinite_call_reach.reaches(h, site)
  end

  # Unbounded socket reads during init
  #
  # An infinity receive waiting for a remote greeting holds both the child start and its
  # supervisor's startup sequence while the peer remains silent.

  @doc """
  Before acknowledging startup, init/1 reads a socket without a timeout. A silent peer
  can hold up the supervisor indefinitely.
  """
  relation socket_read_during_init(mod: module_name, reader: func_id)

  rule socket_read_during_init(mod, reader) do
    init_function(mod, init)
    holds_start(init, text)
    reads_socket_without_timeout(reader)
    func_text(reader, text)
  end

  @doc """
  An infinite socket read timeout, omitted by arity, given literally, or forwarded
  through a wrapper parameter (infinity_into_receive), at a site the function has
  not acknowledged its start before. A read after `:proc_lib.init_ack` in the
  acknowledging function is the running process's, as a receive after it is
  (receives_without_timeout).
  """
  relation reads_socket_without_timeout(func: func_id)

  rule reads_socket_without_timeout(f) do
    unbounded_socket_read(f, id)
    not start_acked(id, f)
  end

  @doc """
  A socket read with no timeout, at its call: `recv/2`; `recv/3` in a function that
  hands one `:infinity`; or the call that spells `:infinity` into a wrapper's timeout.
  """
  relation unbounded_socket_read(func: func_id, site: instr_id)

  rule unbounded_socket_read(f, id) do
    socket_read_call(id: id, func: f, api: api, timeout: {:arg, p})
    call_arg(caller: f, callee: api, arg_pos: p, value: ":infinity")
  end

  rule unbounded_socket_read(f, id) do
    socket_read_call(id: id, func: f, timeout: {:absent})
  end

  rule unbounded_socket_read(f, id), do: infinity_into_receive(f, id)

  @doc """
  `func` spells :infinity at `site` into the timeout of a wrapper's socket recv,
  through any chain of wrappers handing it on (the values stage's param_origin).
  """
  relation infinity_into_receive(func: func_id, site: instr_id)

  rule infinity_into_receive(f, id) do
    recv_timeout_param(g, p)
    param_origin(func: g, pos: p, caller: f, site: id, value: ":infinity")
  end

  @doc "The wrapper's parameter at `pos` is the timeout of a socket recv it makes."
  relation recv_timeout_param(func: func_id, pos: number)

  rule recv_timeout_param(g, n) do
    call_arg_forward(caller: g, callee: {:mfa, ":gen_tcp", "recv", 3}, arg_pos: 2, forward_pos: n)
  end

  rule recv_timeout_param(g, n) do
    call_arg_forward(caller: g, callee: {:mfa, ":ssl", "recv", 3}, arg_pos: 2, forward_pos: n)
  end

  rule init_effect(mod: mod, kind: "recv", api: reader, site: site) do
    socket_read_during_init(mod, reader)
    receive_site_or_empty(reader, site)
  end

  # Unbounded receives during init
  #
  # `receive`: no guaranteed completion message.
  # `down`: a pinned monitor :DOWN or linked peer :EXIT bounds the wait by that peer's
  # lifetime. Exit messages require both trapping and a link.
  # A confirmed timer-flush message is already delivered and introduces no wait.

  @doc """
  Before acknowledging startup, init/1 receives without an after clause or peer-exit
  escape. The expected message may never arrive.
  """
  relation endless_receive_during_init(mod: module_name, waiter: func_id, receive: instr_id)

  rule endless_receive_during_init(mod, waiter, recv) do
    init_function(mod, init)
    holds_start(init, text)
    receives_without_timeout(waiter, recv)
    func_text(waiter, text)
    not ends_with_peer(recv)
  end

  @doc """
  An untimed startup receive ends only on a reply or peer exit. A live but unresponsive
  peer can block startup indefinitely.
  """
  relation receive_until_peer_exits_during_init(
             mod: module_name,
             waiter: func_id,
             receive: instr_id
           )

  rule receive_until_peer_exits_during_init(mod, waiter, recv) do
    init_function(mod, init)
    holds_start(init, text)
    receives_without_timeout(waiter, recv)
    func_text(waiter, text)
    ends_with_peer(recv)
  end

  @doc """
  An unbounded receive before the function's acknowledgement, excluding confirmed timer
  flushes. Post-ack waits belong to the running server; pre-ack enter_loop has its own
  finding.
  """
  relation receives_without_timeout(func: func_id, receive: instr_id)

  rule receives_without_timeout(f, id) do
    receive_start(id: id, caller: f, blocking: 1)
    not start_acked(id, f)
    not flush_receive(id)
  end

  @doc """
  The receive accepts its monitored peer's DOWN or, while trapping exits, its linked
  peer's EXIT.
  """
  relation ends_with_peer(receive: instr_id)

  rule ends_with_peer(recv), do: down_bounded(recv)
  rule ends_with_peer(recv), do: ends_with_linked_exit(recv)

  @doc """
  A pinned linked-peer :EXIT bounds the receive only when exit trapping is active at
  the wait, accounting for preceding sets and clears.
  """
  relation ends_with_linked_exit(receive: instr_id)

  rule ends_with_linked_exit(recv) do
    exit_pinned(recv, f)
    flag_set_before(f, recv) or (entered_trapping(f) and not cleared_before(recv))
  end

  rule init_effect(mod: mod, kind: "receive", api: waiter, site: {:at, recv}) do
    endless_receive_during_init(mod, waiter, recv)
  end

  rule init_effect(mod: mod, kind: "down", api: waiter, site: {:at, recv}) do
    receive_until_peer_exits_during_init(mod, waiter, recv)
  end

  # Entering the server loop before acknowledgement
  #
  # Behaviour enter_loop calls do not return. Reaching one before init returns or
  # acknowledges leaves the starter waiting indefinitely.

  @doc """
  An init/1 enters a server loop before it acknowledges its start, and a
  starter waits on it, so the start never returns.
  """
  relation loop_entered_during_init(mod: module_name, func: func_id, entry: instr_id)

  rule loop_entered_during_init(mod, func, entry) do
    init_function(mod, init)
    holds_start(init, text)
    enters_loop_at(func, entry)
    func_text(func, text)
    not started_by_bare_spawn(mod)
  end

  @doc """
  The function calls :gen_server's or :gen_statem's enter_loop at `entry`,
  before its own ack.
  """
  relation enters_loop_at(func: func_id, entry: instr_id)

  rule enters_loop_at(f, id) do
    loop_entry_call(id, f)
    not start_acked(id, f)
  end

  @doc """
  The process runs a bare spawn of init/1
  (`:proc_lib.spawn_link(M, :init, [args])`): no starter waits on it.
  """
  relation started_by_bare_spawn(mod: module_name)

  rule started_by_bare_spawn(m) do
    spawn_call(mod: {:mod, m}, func: "init", arity: 1, variant: v)
    (v = "spawn") or (v = "spawn_link") or (v = "spawn_monitor")
  end

  rule init_effect(mod: mod, kind: "enter_loop", api: func, site: {:at, entry}) do
    loop_entered_during_init(mod, func, entry)
  end

  # ── Where the waits are ──────────────────────────────────────────────

  @doc """
  The receive that waits: the recv call, the `receive`, or the call
  that forwards :infinity into a helper's recv.
  """
  relation receive_site(func: func_id, id: instr_id)

  rule receive_site(f, id) do
    call_site(id: id, caller: f, callee_mod: ":gen_tcp", callee_func: "recv")
  end

  rule receive_site(f, id) do
    call_site(id: id, caller: f, callee_mod: ":ssl", callee_func: "recv")
  end

  rule receive_site(f, id), do: infinity_into_receive(f, id)

  @doc """
  A receiving function with no such site of its own is anchored at the
  function, its site empty.
  """
  relation receive_site_or_empty(func: func_id, site: where), prefer: [by: [:func]]

  rule receive_site_or_empty(f, {:at, id}), do: receive_site(f, id)
  rule receive_site_or_empty(f, {:nowhere}), tier: 1, do: reads_socket_without_timeout(f)

  @doc """
  Report once per receiving function with reaching inits as evidence. Use init's
  earliest call toward it, or an empty call for direct/site-less paths.
  """
  relation init_reaches_receive(mod: module_name, api: func_id, call: where),
    prefer: [by: [:mod, :api]]

  output init_reaches_receive

  @doc """
  A socket read or a receive an init/1 of mod waits in ("recv", "receive"
  or "down").
  """
  relation reported_wait(mod: module_name, api: func_id), inline: true

  rule reported_wait(mod, r), do: init_effect(mod: mod, kind: "recv", api: r)
  rule reported_wait(mod, r), do: init_effect(mod: mod, kind: "receive", api: r)
  rule reported_wait(mod, r), do: init_effect(mod: mod, kind: "down", api: r)

  @doc """
  Apply phase cuts to the first edge out of init/1 as well. Post-acknowledgement calls
  do not hold up startup.
  """
  relation init_receive_step(mod: module_name, api: func_id, call: instr_id)

  rule init_receive_step(mod, r, call) do
    reported_wait(mod, r)
    init_function(mod, f)
    call_instr(f, g, call)
    not acked_edge(f, g)
    own_stack.reaches(g, text)
    func_text(r, text)
  end

  rule init_reaches_receive(mod, r, {:at, call}), do: init_receive_step(mod, r, call)
  rule init_reaches_receive(mod, r, {:nowhere}), tier: 1, do: reported_wait(mod, r)

  # Connections without a retry path
  #
  # A failed connect in init can consume the supervisor's restart intensity before the
  # dependency becomes available. Look for a later retry path, such as a timer or
  # continuation with backoff.

  @doc """
  init/1 connects to a service without a later retry path. An unavailable service can
  exhaust the supervisor's restart budget.
  """
  relation connect_without_retry(mod: module_name, api: func_id)

  rule connect_without_retry(mod, api) do
    init_function(mod, init)
    connects_in_process(init, api)
    not retries_later(mod)
  end

  @doc """
  A connect reached on the function's own process stack. Do not stop at init_ack: a
  post-ack connection failure can still crash-loop the newly started child.
  """
  relation connects_in_process(func: func_id, api: func_id), inline: true

  rule connects_in_process(f, api), do: connect_reach.reaches(f, api)

  instance connect_reach = Backward[target: func_id]

  rule connect_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule connect_reach.seed(f, api) do
    impure_call(caller: f, api: api, category: "network")
    connect_api(api)
  end

  @doc """
  A network call that reaches a service, which may be down. Opening a UDP socket is
  none: it binds a local port and fails for local causes, which a later try does not
  mend.
  """
  relation connect_api(api: func_id)

  rule connect_api(api) do
    impure_call(api: api, category: "network")
    api = {:mfa, m, "connect", _}
    (m = ":gen_tcp") or (m = ":ssl")
  end

  rule connect_api(api) do
    impure_call(api: api, category: "network")
    api = {:mfa, ":httpc", "request", _}
  end

  @doc """
  A later retry path: a timer, self-message or handle_continue of the module
  (deferral_path) with a callback other than init/1 that reaches a connect on its own
  stack, or a gen_statem timeout, whose state functions are not asked which of them
  connects. A deferral that never connects again (a metrics tick) retries nothing.
  """
  relation retries_later(mod: module_name)

  rule retries_later(mod) do
    deferral_path(mod: mod)
    callback_function(mod, callback, later)
    callback != "init"
    connects_in_process(later, _)
  end

  rule retries_later(mod), do: deferral_path(mod, "statem_timeout")

  rule init_effect(mod: mod, kind: "connect", api: api, site: {:nowhere}) do
    connect_without_retry(mod, api)
  end

  # ══ Start order ═════════════════════════════════════════════════════

  # Dependencies on later siblings
  #
  # A pre-ack synchronous wait blocks the supervisor from starting its target. Casts,
  # post-ack calls, and detached startup work instead race the target's start. Keep
  # witnesses but deduplicate by child and dependency, preferring the synchronous
  # finding.

  @doc """
  A child's init/1 depends on a process that its supervisor starts after
  it, so the process is not there yet when init/1 needs it.
  """
  relation later_sibling_dependency(
             child: module_name,
             dependency: module_name,
             kind: dependency_kind,
             supervisor: module_name,
             supervisor_site: where,
             witness: func_id
           )

  rule later_sibling_dependency(
         child: child,
         dependency: dep,
         kind: kind,
         supervisor: sup,
         supervisor_site: sup_site,
         witness: witness
       ) do
    depends_during_startup(mod: child, dependency: {:mod, dep}, kind: kind, witness: witness)
    starts_after(dep, child, sup)
    child != dep
    tree_defined_at(sup, sup_site)
  end

  @doc """
  A call or cast dependency from mod's init/1, either before acknowledgement (init_dependency)
  or in the subsequent startup window (init_window_dependency). `witness` makes the
  dependency.
  """
  relation depends_during_startup(
             mod: module_name,
             dependency: module,
             kind: dependency_kind,
             witness: func_id
           ),
           inline: true

  rule depends_during_startup(mod: mod, dependency: dep, kind: kind, witness: witness) do
    init_dependency(mod: mod, to_mod: dep, kind: kind, witness: witness)
  end

  rule depends_during_startup(mod: mod, dependency: dep, kind: kind, witness: witness) do
    init_window_dependency(mod: mod, to_mod: dep, kind: kind, witness: witness)
  end

  @doc """
  `later` starts after `earlier` under `sup`, in another branch of its
  child list (boots_before, `Argus.Rules.Clientlib.Supervision`).
  """
  relation starts_after(later: module_name, earlier: module_name, supervisor: module_name),
    inline: true

  rule starts_after(later, earlier, sup) do
    boots_before(supervisor: sup, earlier: earlier, later: later)
  end

  @doc """
  The tree `sup` starts is defined at `site` (supervisor_site): the
  finding anchors there, and a supervisor with no known site is not
  reported.
  """
  relation tree_defined_at(supervisor: module_name, site: where), inline: true

  rule tree_defined_at(sup, site), do: supervisor_site(sup, site)

  rule blocks_on_peer(
         mod: child,
         phase: "init",
         dependency: {:peer, {:mod, dep}},
         kind: kind,
         ordering: "later",
         supervisor: sup,
         site: sup_site,
         detail: {:witness, witness}
       ) do
    later_sibling_dependency(
      child: child,
      dependency: dep,
      kind: kind,
      supervisor: sup,
      supervisor_site: sup_site,
      witness: witness
    )
  end

  # Dependencies started after the tree
  #
  # A child cannot depend during init on a process started only after its enclosing
  # Supervisor.start_link returns. `post_start_call` captures this ordering even across
  # separate trees; the missing target can fail the child and the tree's start.

  @doc """
  A child waits for dep, but the tree's start function starts dep only after the tree
  returns. `site` is the later start of dep.
  """
  relation after_tree_dependency(
             child: module_name,
             dependency: module_name,
             start: func_id,
             site: instr_id,
             witness: func_id
           )

  rule after_tree_dependency(
         child: child,
         dependency: dep,
         start: start,
         site: site,
         witness: witness
       ) do
    starts_tree(start, sup)
    in_tree(child, sup)
    starts_after_tree(start, site, dep)
    calls_during_init_by(child, {:mod, dep}, witness)
    child != dep
  end

  @doc """
  The function starts sup's tree itself: the tree is defined at its
  `Supervisor.start_link` call.
  """
  relation starts_tree(start: func_id, supervisor: module_name)

  rule starts_tree(start, sup) do
    supervisor_site(sup, {:at, site})
    call_site(id: site, caller: start, callee_mod: "Supervisor", callee_func: "start_link")
  end

  @doc "The module is in the tree sup starts (boot_subtree)."
  relation in_tree(mod: module_name, supervisor: module_name), inline: true

  rule in_tree(mod, sup), do: boot_subtree(supervisor: sup, mod: mod)

  @doc """
  After Supervisor.start_link returns, the function calls, at `site`,
  the start_link of `dep` (post_start_call).
  """
  relation starts_after_tree(start: func_id, site: instr_id, dependency: module_name)

  rule starts_after_tree(start, site, dep) do
    post_start_call(start, site, callee)
    function_def(func: callee, mod: dep, name: "start_link")
  end

  @doc """
  mod's init/1 holds its start on a synchronous call to `dep`, made in
  `witness` (init_dependency "call"; calls_during_init without the witness).
  """
  relation calls_during_init_by(mod: module_name, dependency: module, witness: func_id),
    inline: true

  rule calls_during_init_by(mod, dep, witness) do
    init_dependency(mod: mod, to_mod: dep, kind: "call", witness: witness)
  end

  rule blocks_on_peer(
         mod: child,
         phase: "init",
         dependency: {:peer, {:mod, dep}},
         kind: "call",
         ordering: "after_tree",
         supervisor: start_text,
         site: {:at, site},
         detail: {:witness, witness}
       ) do
    after_tree_dependency(
      child: child,
      dependency: dep,
      start: start,
      site: site,
      witness: witness
    )

    func_text(start, start_text)
  end

  # ══ Deferred startup: handle_continue ═══════════════════════════════
  #
  # A.handle_continue sync-calls B AND B.handle_continue sync-calls A is
  # a call cycle in the continue phase, reported by blocking's call_cycle.

  # ── handle_continue calls a later-started sibling ────────────────────

  @doc "handle_continue/2 calls a later sibling before the supervisor has started it."
  relation later_sibling_call_during_continue(
             worker: module_name,
             sibling: module_name,
             supervisor: module_name,
             call: where
           )

  rule later_sibling_call_during_continue(
         worker: worker,
         sibling: sibling,
         supervisor: sup,
         call: call
       ) do
    continue_calls(worker, {:mod, sibling}, call)
    starts_after(sibling, worker, sup)
  end

  @doc """
  The worker's handle_continue/2 makes a synchronous call to `target` at
  `call` (continue_wait, `Argus.Rules.Clientlib.Entries`; `call` empty when the
  site is not known).
  """
  relation continue_calls(worker: module_name, target: module, call: where), inline: true

  rule continue_calls(worker, target, call), do: continue_wait(worker, target, call)

  rule blocks_on_peer(
         mod: worker,
         phase: "continue",
         dependency: {:peer, {:mod, sibling}},
         kind: "call",
         ordering: "later",
         supervisor: sup,
         site: call,
         detail: {:sync_call}
       ) do
    later_sibling_call_during_continue(
      worker: worker,
      sibling: sibling,
      supervisor: sup,
      call: call
    )
  end

  # Continuations calling their parent
  #
  # The parent may still be starting later children and cannot answer. A later child
  # waiting on this worker can then deadlock startup. A known last child is exempt.

  @doc """
  A handle_continue/2 calls its own supervisor while the supervisor is
  still starting the children after it.
  """
  relation parent_call_during_continue(worker: module_name, supervisor: module_name, call: where)

  rule parent_call_during_continue(worker, sup, call) do
    calls_supervisor_during_continue(worker, {:mod, sup}, call)
    supervises(sup, worker)
    has_later_sibling(sup, worker)
  end

  @doc """
  handle_continue/2 calls its supervisor through a management API or a plain
  synchronous call to the same supervisor mailbox.
  """
  relation calls_supervisor_during_continue(worker: module_name, supervisor: module, call: where)

  rule calls_supervisor_during_continue(worker, sup, {:at, call}) do
    manages_supervisor_during_continue(worker: worker, supervisor: sup, call: call)
  end

  rule calls_supervisor_during_continue(worker, {:mod, sup}, call) do
    continue_calls(worker, {:mod, sup}, call)
    supervisor(mod: sup)
  end

  @doc """
  A startup continuation makes a supervisor management call on its own stack: the
  call of `api`'s `operation`, whose site anchors it.
  """
  relation manages_supervisor_during_continue(
             worker: module_name,
             supervisor: module,
             call: instr_id,
             api: module_name,
             operation: symbol
           )

  rule manages_supervisor_during_continue(
         worker: worker,
         supervisor: sup,
         call: call,
         api: api,
         operation: op
       ) do
    init_continues_to(mod: worker)
    handle_continue_clause(mod: worker, func_id: f)
    supervisor_management_call(id: call, func: f, api: api, operation: op, target: sup)
  end

  rule manages_supervisor_during_continue(
         worker: worker,
         supervisor: sup,
         call: call,
         api: api,
         operation: op
       ) do
    init_continues_to(mod: worker)
    handle_continue_clause(mod: worker, func_id: f)
    own_stack.reaches(f, call)
    supervisor_management_call(id: call, api: api, operation: op, target: sup)
  end

  @doc "The worker is one of sup's own children."
  relation supervises(supervisor: module_name, worker: module_name)

  rule supervises(sup, worker) do
    supervisor(mod: sup)
    supervisor_child(supervisor: sup, child_mod: worker)
  end

  @doc """
  A later child exists explicitly or may occur in an unresolved child-list
  tail/element. Only the last child of a fully known list is provably last.
  """
  relation has_later_sibling(supervisor: module_name, worker: module_name)

  rule has_later_sibling(sup, worker), do: boots_before(supervisor: sup, earlier: worker)

  rule has_later_sibling(sup, worker) do
    supervisor_children_open(sup)
    supervisor_child(supervisor: sup, child_mod: worker)
  end

  # A management call carries its api.op; a plain call, none.
  rule blocks_on_peer(
         mod: worker,
         phase: "continue",
         dependency: {:peer, {:mod, sup}},
         kind: "parent",
         ordering: "parent",
         supervisor: sup,
         site: site,
         detail: {:management, api, op}
       ) do
    parent_call_during_continue(worker, sup, site)
    site = {:at, call}

    manages_supervisor_during_continue(
      worker: worker,
      supervisor: {:mod, sup},
      call: call,
      api: api,
      operation: op
    )
  end

  rule blocks_on_peer(
         mod: worker,
         phase: "continue",
         dependency: {:peer, {:mod, sup}},
         kind: "parent",
         ordering: "parent",
         supervisor: sup,
         site: call,
         detail: {:sync_call}
       ) do
    parent_call_during_continue(worker, sup, call)
    continue_calls(worker, {:mod, sup}, call)
  end

  # ── init/1 calls its parent supervisor after its ack ─────────────────

  @doc """
  A post-ack init call to its parent can wait while later siblings start, like
  handle_continue. It no longer holds its own start directly.
  """
  relation parent_call_after_ack(worker: module_name, supervisor: module_name, call: instr_id)

  rule parent_call_after_ack(worker, sup, call) do
    manages_supervisor_after_ack(worker: worker, supervisor: {:mod, sup}, call: call)
    supervises(sup, worker)
    has_later_sibling(sup, worker)
  end

  @doc """
  A supervisor operation after acknowledgement, either locally after a function's ack
  or downstream of a post-ack edge: the call of `api`'s `operation`.
  """
  relation manages_supervisor_after_ack(
             worker: module_name,
             supervisor: module,
             call: instr_id,
             api: module_name,
             operation: symbol
           )

  rule manages_supervisor_after_ack(
         worker: worker,
         supervisor: sup,
         call: call,
         api: api,
         operation: op
       ) do
    init_function(worker, i)
    before_ack.reaches(i, f)
    supervisor_management_call(id: call, func: f, api: api, operation: op, target: sup)
    start_acked(call, f)
  end

  rule manages_supervisor_after_ack(
         worker: worker,
         supervisor: sup,
         call: call,
         api: api,
         operation: op
       ) do
    init_function(worker, i)
    after_ack.reaches(i, g)
    supervisor_management_call(id: call, func: g, api: api, operation: op, target: sup)
  end

  instance after_ack = Forward[root: func_id]

  rule after_ack.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule after_ack.root(i, g) do
    before_ack.reaches(i, f)
    acked_edge(f, g)
  end

  rule blocks_on_peer(
         mod: worker,
         phase: "acked",
         dependency: {:peer, {:mod, sup}},
         kind: "parent",
         ordering: "parent",
         supervisor: sup,
         site: {:at, call},
         detail: {:management, api, op}
       ) do
    parent_call_after_ack(worker, sup, call)

    manages_supervisor_after_ack(
      worker: worker,
      supervisor: {:mod, sup},
      call: call,
      api: api,
      operation: op
    )
  end

  # ── Defensive variant: try/catch wraps the call ──────────────────────

  @doc """
  A caught failure in handle_continue/2 can restart the worker into the same
  unavailable-sibling call, exhausting restart intensity.
  """
  relation caught_later_sibling_call(worker: module_name, supervisor: module_name)

  rule caught_later_sibling_call(worker, sup) do
    later_sibling_call_during_continue(worker: worker, supervisor: sup)
    catches_in_continue(worker)
  end

  @doc """
  A try or catch in handle_continue. try_start already records the containing function
  and syntax kind, avoiding a positional instruction join.
  """
  relation catches_in_continue(mod: module_name)

  rule catches_in_continue(mod) do
    handle_continue_clause(mod: mod, func_id: func)
    try_start(caller: func)
  end

  rule deferral_defect(mod: worker, kind: "continue_catch", site: {:nowhere}, detail: sup) do
    caught_later_sibling_call(worker, sup)
  end

  # Init timeouts used for deferred work
  #
  # An integer timeout in init's return fires only if no message arrives first. Socket,
  # subscription, or startup messages can cancel it and lose the deferred work, even with
  # timeout 0.

  @doc """
  init/1 defers work using an idle timeout. Any earlier message cancels that timeout
  and the deferred work.
  """
  relation init_timeout_deferral(mod: module_name, site: instr_id)

  rule init_timeout_deferral(mod, site) do
    init_function(mod, init)
    returns_timeout(init, site)
  end

  @doc "The callback returns a timeout at `site` (callback_timeout \"init\")."
  relation returns_timeout(init: func_id, site: instr_id), inline: true

  rule returns_timeout(init, site), do: callback_timeout(id: site, func: init, callback: "init")

  rule deferral_defect(mod: mod, kind: "init_timeout", site: {:at, site}, detail: to_string(ms)) do
    init_timeout_deferral(mod, site)
    callback_timeout(id: site, callback: "init", timeout_ms: ms)
  end

  # ══ Distributed operations in init/1 ════════════════════════════════

  # ── A :global lock in init/1 ─────────────────────────────────────

  # A global lock retried until granted, reached by init on its own stack or in awaited
  # work. Node scope is cluster, local, or unknown. Even a local lock can wait
  # indefinitely on its holder. `lock` identifies the actual operation.

  @doc """
  init/1 waits for a :global lock with unlimited retries, holding up its supervisor
  while the lock remains taken.
  """
  relation lock_during_init(init: func_id, lock: instr_id)

  rule lock_during_init(init, lock) do
    global_call_during_init(init, lock)
    retries_until_locked(lock)
  end

  # Retain node scope in dep. Unknown retry counts are assumed infinity and marked
  # global_assumed. Builders deduplicate by function, nodes, and operation.
  rule blocks_on_peer(
         mod: init_text,
         phase: "init",
         dependency: {:nodes, nodes},
         kind: "global",
         ordering: "",
         supervisor: "",
         site: {:at, lock},
         detail: {:op, op}
       ) do
    func_text(init, init_text)
    lock_during_init(init, lock)
    global_operation(id: lock, operation: op, retries: {:until_granted}, nodes: scope)
    nodes_text(scope, nodes)
  end

  rule blocks_on_peer(
         mod: init_text,
         phase: "init",
         dependency: {:nodes, nodes},
         kind: "global_assumed",
         ordering: "",
         supervisor: "",
         site: {:at, lock},
         detail: {:op, op}
       ) do
    func_text(init, init_text)
    lock_during_init(init, lock)
    global_operation(id: lock, operation: op, retries: {:unread}, nodes: scope)
    nodes_text(scope, nodes)
  end

  # A finite positive retry count bounds attempts. Local-only retries are exempt;
  # cross-node attempts can still wait for node failure detection, so report
  # `global_bounded` at lower severity.

  @doc """
  An init/1 waits for a :global lock that gives up only after its
  retries, and each retry waits on other nodes.
  """
  relation bounded_lock_during_init(init: func_id, lock: instr_id)

  rule bounded_lock_during_init(init, lock) do
    global_call_during_init(init, lock)
    gives_up_after_retries(lock)
    waits_on_other_nodes(lock)
  end

  rule blocks_on_peer(
         mod: init_text,
         phase: "init",
         dependency: {:nodes, nodes},
         kind: "global_bounded",
         ordering: "",
         supervisor: "",
         site: {:at, lock},
         detail: {:op, op}
       ) do
    func_text(init, init_text)
    bounded_lock_during_init(init, lock)
    bounded_lock(site: lock, operation: op, nodes: scope)
    nodes_text(scope, nodes)
  end

  @doc "A lock during init, of any kind reported above."
  relation init_lock(init: func_id, lock: instr_id)

  rule init_lock(init, lock), do: lock_during_init(init, lock)
  rule init_lock(init, lock), do: bounded_lock_during_init(init, lock)

  @doc """
  The earliest call in init leading to the lock, including an awaited Task.async. If
  the path has no call instruction, use an empty call and anchor at init, unless the
  lock's anonymous-function location already identifies it.
  """
  relation init_lock_path(init: func_id, lock: instr_id, call: where),
    prefer: [by: [:init, :lock]]

  output init_lock_path

  relation init_lock_step(init: func_id, lock: instr_id, call: instr_id)

  rule init_lock_step(init, lock, call) do
    init_lock(init, lock)
    global_path(init, {:at, call}, lock)
    call != lock
  end

  rule init_lock_path(init, lock, {:at, call}), do: init_lock_step(init, lock, call)

  rule init_lock_path(init, lock, {:nowhere}), tier: 1 do
    init_lock(init, lock)
    global_operation(id: lock, func: holder)
    holder != init
    not lock_in_init_closure(init, lock)
  end

  @doc """
  The lock is in an anonymous function written inside init/1
  (`M:-init/1-fun-0-/1`): its line is inside init/1's own source.
  """
  relation lock_in_init_closure(init: func_id, lock: instr_id)

  rule lock_in_init_closure(init, lock) do
    init_lock(init, lock)
    global_operation(id: lock, func: holder)
    closure_of(closure: holder, parent: init)
  end

  # ── Distributed operations in init ───────────────────────────────

  @doc """
  A distributed operation before startup acknowledgement makes the supervisor wait for
  the remote node or store.
  """
  relation distributed_operation_during_init(init: func_id, operation: instr_id)

  rule distributed_operation_during_init(init, op) do
    is_init(init)
    holds_start(init, op)
    distributed_operation(operation: op)
  end

  @doc """
  Operations waiting on another node or distributed store: RPC, global registration,
  node operations and Mnesia (not DETS, a file on this node). Exclude immediate node-list and monitoring
  subscriptions.
  """
  relation distributed_operation(operation: instr_id, func: func_id, name: symbol)

  rule distributed_operation(id, f, name), do: rpc_call(id: id, func: f, variant: name)
  rule distributed_operation(id, f, "global_register"), do: global_register(id: id, func: f)

  rule distributed_operation(id, f, name) do
    node_operation(id, f, name)
    name != "list"
    name != "monitor"
    name != "monitor_nodes"
  end

  rule distributed_operation(id, f, name) do
    distributed_store_operation(id: id, func: f, operation: name)
  end

  # One row per site: finding builders dedupe on (func, op).
  rule blocks_on_peer(
         mod: init_text,
         phase: "init",
         dependency: {:unnamed},
         kind: "remote",
         ordering: "",
         supervisor: "",
         site: {:at, op},
         detail: {:op, name}
       ) do
    func_text(init, init_text)
    distributed_operation_during_init(init, op)
    distributed_operation(operation: op, name: name)
  end

  # ══ After the tree is up ════════════════════════════════════════════

  # State initialized after tree startup
  #
  # Children can serve as soon as Supervisor.start_link returns. Later writes to state
  # they need create an initialization window with missing data.

  @doc """
  A function starts a supervision tree and only afterwards writes state
  other processes read, so the children are already serving when the
  write lands.
  """
  relation write_after_tree_starts(func: func_id, call: instr_id, callee: func_id)

  rule write_after_tree_starts(func, call, callee) do
    calls_after_tree_starts(func, call, callee)
    writes_shared_state(callee)
  end

  @doc """
  After Supervisor.start_link returns, `func` calls `callee` at `call`
  (post_start_call).
  """
  relation calls_after_tree_starts(func: func_id, call: instr_id, callee: func_id), inline: true

  rule calls_after_tree_starts(func, call, callee), do: post_start_call(func, call, callee)

  @doc """
  The callee writes shared configuration through persistent_term, ETS or application
  environment, directly or through config_writer helpers.
  """
  relation writes_shared_state(callee: func_id), inline: true

  rule writes_shared_state(callee), do: config_write_api(callee)
  rule writes_shared_state(callee), do: config_reach.reaches(callee)

  instance config_reach = BackwardSet, edge: call_edge, seed: config_writer

  relation post_start_initialization(
             func: func_id,
             site: instr_id,
             callee: func_id,
             start: where
           )

  output post_start_initialization

  rule post_start_initialization(func: func, site: call, callee: callee, start: start) do
    write_after_tree_starts(func, call, callee)
    start_link_site_or_empty(func, start)
  end

  @doc """
  The Supervisor.start_link the write comes after; a start spelled
  another way leaves the frame out (its site empty).
  """
  relation start_link_site_or_empty(func: func_id, site: where), prefer: [by: [:func]]

  rule start_link_site_or_empty(f, {:at, id}) do
    call_site(id: id, caller: f, callee_mod: "Supervisor", callee_func: "start_link")
  end

  rule start_link_site_or_empty(f, {:nowhere}), tier: 1, do: post_start_call(func: f)

  # ── Ignored start results ────────────────────────────────────────

  @doc """
  A function starts a process and never looks at whether the start
  succeeded.
  """
  relation ignored_start(func: func_id, callee: func_id)

  rule ignored_start(func, {:mfa, m, name, a}) do
    ignores_result(func, {:mfa, m, name, a})
    (name = "start_link") or (name = "start")
  end

  @doc """
  The function calls `callee`, which returns a tagged tuple, and does not
  match the result (ignored_error_result).
  """
  relation ignores_result(func: func_id, callee: func_id), inline: true

  rule ignores_result(func, callee), do: ignored_error_result(func: func, callee: callee)

  # Lost every way it goes on, here or handed back (result_lost): a closure Enum.each
  # runs (`Enum.each(names, fn n -> Agent.start_link(...) end)`), a comprehension whose
  # list is dropped.
  rule ignores_result(func, callee), do: result_lost(func: func, callee: callee)

  relation ignored_start_result(func: func_id, callee: func_id)
  output ignored_start_result

  rule ignored_start_result(func, callee), do: ignored_start(func, callee)

  # The least confidence, in thousandths, that a peer answers from inside
  # the node at which the prior lowers a wait on it. The question's
  # calibration (`Argus.Priors.Questions.PeerAnswers`) found no peer that
  # may not answer to score near it. `Argus.Rules.Analyses.Blocking` holds
  # its peers to the same confidence, and states it too: a module reads
  # its own attributes alone.
  @local_answer_permille 800

  @doc """
  Optional local-answer prior

  Lower severity when confidence is at least 0.8 that an init receive waits on a peer
  guaranteed to answer within the node. External or uncertain waits retain their
  severity. The startup wait is still reported.
  """
  relation answering_wait(func: symbol, permille: number)

  rule answering_wait(r, p) do
    prior_answers(kind: "wait", subject: r, permille: p)
    p >= @local_answer_permille
  end

  relation answered_effect(kind: init_effect_kind, api: func_id)

  rule answered_effect(k, r) do
    init_effect(kind: k, api: r)
    (k = "receive") or (k = "down")
    answering_wait(func: text)
    func_text(r, text)
  end

  rule unbounded_effect_in_init(mod: m, kind: k, api: r, site: s, peer: "local", permille: p) do
    init_effect(mod: m, kind: k, api: r, site: s)
    (k = "receive") or (k = "down")
    answering_wait(text, p)
    func_text(r, text)
  end

  rule unbounded_effect_in_init(mod: m, kind: k, api: r, site: s, peer: "", permille: 0) do
    init_effect(mod: m, kind: k, api: r, site: s)
    not answered_effect(k, r)
  end
end
