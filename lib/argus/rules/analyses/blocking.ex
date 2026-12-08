defmodule Argus.Rules.Analyses.Blocking do
  @moduledoc """
  Synchronous waits: nested call chains, cycles, callback receives, unbounded RPC and
  socket calls, global locks, and incomplete handling of peer shutdown.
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
  include Argus.Rules.Clientlib.Replies
  include Argus.Rules.Clientlib.Tooling

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # The part of a process's life its code runs in.
  type phase :: one_of("run", "start")

  # How a cycle of waits closes: through calls from callbacks, through
  # two startup continuations, or a process calling itself.
  type cycle_phase :: one_of("call", "continue", "self")

  # Whether a receive in a callback can wait for ever: `false` when it has no
  # timeout, `true` with one, and `down` when a monitor's :DOWN ends the wait.
  type receive_bound :: one_of("down", "false", "true")

  # How the callers of a server wait on it: every one with `:infinity`, or some
  # with a timeout that can give up.
  type fan_in_wait :: one_of("bounded", "infinity")

  @doc """
  Outputs:
  `call_chain`: request chains (`chain`), synchronous waits from casts (`cast`), or
  caller timeouts shorter than downstream timeouts (`budget`). Includes depth, timeout
  values, call site, and `tag` for inferred targets.
  `unbounded_wait`: an infinity call hop, RPC, RPC in a callback, global lock, or
  socket wait. Global rows include retries and node scope; socket rows identify the API
  and server.
  `receive_in_callback`: a receive on an OTP callback's stack. `bounded` is `false`
  when it can wait with no timeout, `true` with one, or `down` when a monitor's :DOWN
  bounds the wait; `timeout` is `none` without an after clause, `caller` when the after
  takes a parameter the callback passes as :infinity, `after` otherwise.
  With priors enabled, cast and infinity findings may include `peer = local` and
  confidence in `permille` when the target is classified as answering locally.
  """
  relation call_chain(
             from: module_name,
             to: symbol,
             kind: chain_kind,
             depth: number,
             inferred: symbol,
             caller_ms: int64,
             downstream_ms: int64,
             peer: symbol,
             permille: number,
             site: where
           )

  output call_chain

  relation unbounded_wait(
             func: func_id,
             site: where,
             kind: symbol,
             subject: symbol,
             detail: symbol,
             nodes: symbol,
             peer: symbol,
             permille: number
           )

  output unbounded_wait

  # What a reported chain of waits is: a chain of calls, one a cast feeds, or one past its budget.
  type chain_kind :: one_of("budget", "cast", "chain")

  @doc "What the rules below find, before a prior says whether the peer answers."
  relation chain_found(
             from: module_name,
             to: module,
             kind: chain_kind,
             depth: number,
             inferred: symbol,
             caller_ms: int64,
             downstream_ms: int64,
             site: where
           ),
           prefer: [by: [:from, :to, :kind]]

  @doc """
  A wait before a prior says whether its peer answers. `subject` is what `kind` waits
  on: the server's module (`infinity`), the socket function called, as its ID
  (`socket`), the rpc's variant (`rpc`, `rpc_in_callback`) or the :global operation
  (`global`).
  """
  relation wait_found(
             func: func_id,
             site: where,
             kind: symbol,
             subject: symbol,
             detail: symbol,
             nodes: symbol
           )

  relation receive_in_callback(
             id: instr_id,
             func: func_id,
             callback: func_id,
             behaviour: symbol,
             proximity: symbol,
             bounded: receive_bound,
             timeout: symbol
           )

  output receive_in_callback

  # Call chains through handle_call
  #
  # Track (module, request clause) so a cycle in one clause does not hide a chain through
  # another. `clause_call` identifies the next synchronous hops. Unknown clauses accept
  # every request; unknown request tags enter every clause. `site_request` also filters
  # guarded dispatchers by their literal arguments.

  # The requests a handle_call/3's calls make, per call site and clause
  # (Argus.Rules.Clientlib.Calls's site_request, site_clause).
  rule site_request_asked(h), do: handle_call_function(func: h)

  @doc """
  A request tagged `clause` to `mod` makes a request tagged `request` of
  `to`'s server.
  """
  relation clause_dependency(
             mod: module_name,
             clause: clause_tag,
             to: module,
             request: clause_tag
           )

  rule clause_dependency(mod: mod, clause: clause, to: to, request: request) do
    handle_call_function(mod, h)
    site_request(func: h, site: id, mod: to, tag: request)
    site_clause(h, id, clause)
    {:mod, mod} != to
  end

  # Do not derive chains from `stateful_module_dependency`: it can describe init or cast work,
  # include asynchronous edges, and infer server dependencies from unrelated functions in
  # a module. Chains require synchronous calls reached by handle_call.

  relation requested(mod: module, request: clause_tag)

  rule requested(to, request), do: clause_dependency(to: to, request: request)

  @doc """
  Map request tags to matching handler clauses, including catch-alls. An unknown
  request tag may enter every clause.
  """
  relation enters_clause(mod: module_name, request: clause_tag, clause: clause_tag)

  rule enters_clause(m, request, clause) do
    requested({:mod, m}, request)
    clause_dependency(mod: m, clause: clause)
    (request = clause) or (clause = {:any}) or (request = {:any})
  end

  # ── Timeout chain computation ────────────────────────────────────────

  # The longest chain of requests followed, in hops: a wait further down
  # than this is not held against the first caller's timeout.
  @max_chain_hops 10

  @doc """
  A request into clause `clause` of `from` reaches `to`'s server within ten
  handle_call hops, the shortest such chain `depth` hops long.
  """
  relation request_chain(
             from: module_name,
             clause: clause_tag,
             to: module_name,
             depth: min(number)
           )

  # Base case: the clause itself calls `to` (depth 1).
  rule request_chain(from: from, clause: clause, to: to, depth: 1) do
    clause_dependency(mod: from, clause: clause, to: {:mod, to})
    gen_server_like(to)
  end

  # Extend through the clause entered in the next server. Stop at request cycles, which
  # `call_cycle` reports separately.
  rule request_chain(from: from, clause: clause, to: to, depth: d + 1) do
    clause_dependency(mod: from, clause: clause, to: {:mod, mid}, request: request)
    enters_clause(mid, request, mid_clause)
    not chain_cycle_clause(mid, mid_clause)
    request_chain(from: mid, clause: mid_clause, to: to, depth: d)
    from != to
    d < @max_chain_hops
  end

  @doc "One request following another, and the clauses on a cycle of them."
  relation clause_step(
             mod: module_name,
             clause: clause_tag,
             to: module_name,
             to_clause: clause_tag
           )

  rule clause_step(mod: m, clause: c, to: to, to_clause: tc) do
    clause_dependency(mod: m, clause: c, to: {:mod, to}, request: request)
    enters_clause(to, request, tc)
  end

  relation clause_reach(
             mod: module_name,
             clause: clause_tag,
             to: module_name,
             to_clause: clause_tag
           )

  rule clause_reach(mod: m, clause: c, to: to, to_clause: tc) do
    clause_step(mod: m, clause: c, to: to, to_clause: tc)
  end

  rule clause_reach(mod: m, clause: c, to: to, to_clause: tc) do
    clause_step(mod: m, clause: c, to: mid, to_clause: mc)
    clause_reach(mod: mid, clause: mc, to: to, to_clause: tc)
  end

  relation chain_cycle_clause(mod: module_name, clause: clause_tag)

  rule chain_cycle_clause(m, c), do: clause_reach(mod: m, clause: c, to: m, to_clause: c)

  @doc """
  A request into `from`'s handle_call/3 waits on `to`'s server through
  `depth` handle_call hops: the shortest chain, from any clause of from.
  """
  relation waits_through_chain(from: module_name, to: module_name, depth: min(number))

  rule waits_through_chain(from, to, d), do: request_chain(from: from, to: to, depth: d)

  # ── Output: timeout chain risk ───────────────────────────────────────

  @doc """
  A chain of synchronous calls from `from` to `to`. The first caller's timeout must
  cover all subsequent waits.
  """
  relation nested_call_chain(from: module_name, to: module_name, depth: number)

  rule nested_call_chain(from, to, depth) do
    waits_through_chain(from, to, depth)
    # A server between the chain's two ends: two hops or more.
    depth >= 2
  end

  @doc """
  Call chains containing a hop inferred from tag attribution. These inferred hops are
  weaker evidence than directly resolved calls.
  """
  relation handler_inferred(h: func_id, site: where, to: module_name)

  rule handler_inferred(h, {:at, id}, to) do
    handle_call_function(func: h)
    tag_attributed_call(id: id, func: h, mod: to)
  end

  # Direct call instructions run on h's stack. Site-less closure/fun edges do too unless
  # `runs_elsewhere` identifies detached or deferred execution.
  rule handler_inferred(h, {:at, id}, to) do
    handle_call_function(func: h)
    call_instr(h, g, id)
    reaches_tag_dependency(g, to)
  end

  rule handler_inferred(h, {:nowhere}, to) do
    handle_call_function(func: h)
    call_edge(h, g)
    not call_instr(func: h, callee: g)
    not runs_elsewhere(h, g)
    reaches_tag_dependency(g, to)
  end

  relation clause_tag_dependency(mod: module_name, clause: clause_tag, to: module_name)

  rule clause_tag_dependency(mod, clause, to) do
    handle_call_function(mod, h)
    handler_inferred(h, id, to)
    site_request(func: h, site: id, mod: {:mod, to})
    site_clause(h, id, clause)
    mod != to
  end

  relation request_chain_inferred(from: module_name, clause: clause_tag, to: module_name)

  rule request_chain_inferred(from, clause, to) do
    request_chain(from: from, clause: clause, to: to)
    clause_tag_dependency(from, clause, to)
  end

  rule request_chain_inferred(from, clause, to) do
    clause_dependency(mod: from, clause: clause, to: {:mod, mid}, request: request)
    enters_clause(mid, request, mid_clause)
    not chain_cycle_clause(mid, mid_clause)
    request_chain(from: mid, clause: mid_clause, to: to)
    from != to
    clause_tag_dependency(from, clause, mid) or request_chain_inferred(mid, mid_clause, to)
  end

  relation timeout_chain_inferred(from: module_name, to: module_name), inline: true

  rule timeout_chain_inferred(from, to), do: request_chain_inferred(from: from, to: to)

  @doc """
  The call in handle_call that starts a shortest chain to `to`: one site for each
  pair, the earliest in the function of the calls that start one. Anchor at the call
  site rather than the shared function head.

  A site's place in its function is `instr_at`'s `index`: an instruction's ID says
  nothing of it. `index` and `site` are the witnesses in that order, so of the sites
  of one function the earliest is kept.
  """
  relation chain_site(
             from: module_name,
             to: module_name,
             depth: min(number),
             index: witness(number),
             site: witness(instr_id)
           )

  rule chain_site(from: from, to: to, depth: d, index: i, site: id) do
    nested_call_chain(from, to, d)
    handle_call_function(from, h)
    site_request(func: h, site: {:at, id}, mod: {:mod, mid}, tag: request)
    instr_at(id: id, index: i)
    site_clause(h, {:at, id}, clause)
    request_chain(from: from, clause: clause, to: to, depth: d)
    enters_clause(mid, request, mid_clause)
    not chain_cycle_clause(mid, mid_clause)
    request_chain(from: mid, clause: mid_clause, to: to, depth: dm)
    d = dm + 1
  end

  @doc """
  Anchor a chain at the call instruction that starts it. If the first edge has no
  instruction, such as a passed closure, anchor at the function.
  """
  relation chain_at(from: module_name, to: module_name, site: where), prefer: [by: [:from, :to]]

  rule chain_at(from, to, {:at, id}), do: chain_site(from: from, to: to, site: id)
  rule chain_at(from, to, {:nowhere}), tier: 1, do: nested_call_chain(from: from, to: to)

  # Each chain at its first call, "tag" when a hop on it exists only by
  # tag attribution, "static" otherwise: the second tier of the chain's
  # rows. The casts and budgets below are rows of other kinds.
  rule chain_found(
         from: from,
         to: {:mod, to},
         kind: "chain",
         depth: depth,
         inferred: "tag",
         caller_ms: 0,
         downstream_ms: 0,
         site: site
       ) do
    nested_call_chain(from, to, depth)
    timeout_chain_inferred(from, to)
    chain_at(from, to, site)
  end

  rule chain_found(
         from: from,
         to: {:mod, to},
         kind: "chain",
         depth: depth,
         inferred: "static",
         caller_ms: 0,
         downstream_ms: 0,
         site: site
       ),
       tier: 1 do
    nested_call_chain(from, to, depth)
    chain_at(from, to, site)
  end

  # ── Output: blocking cast handler ────────────────────────────────────

  @doc """
  handle_cast/2 makes a synchronous call. Although the sender does not wait, the
  receiving server cannot process its mailbox until the call returns.
  """
  relation blocking_cast_handler(mod: module_name, handler: func_id, to: module)

  rule blocking_cast_handler(mod, handler, to) do
    handles_casts(mod, handler)
    waits_on_server(handler, to)
    requests_through_a_clause_it_enters(handler, to)
  end

  @doc "`handler` is `mod`'s handle_cast/2."
  relation handles_casts(mod: module_name, handler: func_id), inline: true

  rule handles_casts(mod, h), do: handle_cast_function(mod, h)

  @doc """
  The handler waits on another module's server, on its own stack or in
  a task it awaits (handler_dependency's "call" kind, `Argus.Rules.Clientlib.Entries`).
  """
  relation waits_on_server(handler: func_id, to: module), inline: true

  rule waits_on_server(h, to) do
    handler_dependency(callback: "handle_cast", to_mod: to, kind: "call", witness: h)
  end

  @doc """
  The handler can reach this wait through clauses selected by its literal arguments.
  Uses `site_request`; `reaches_sync_dependency` does not distinguish dispatcher clauses.
  """
  relation requests_through_a_clause_it_enters(handler: func_id, to: module), inline: true

  rule requests_through_a_clause_it_enters(h, to), do: site_request(func: h, mod: to)

  rule site_request_asked(h), do: handle_cast_function(func: h)

  @doc """
  The call in handle_cast that waits or enters a waiting helper. Report once per target
  at the earliest such site, rather than at the shared function head.
  """
  relation cast_call_site(mod: module_name, to: module, site: instr_id)

  rule cast_call_site(mod, to, id) do
    blocking_cast_handler(mod, h, to)
    site_request(func: h, site: {:at, id}, mod: to)
  end

  @doc """
  Anchor a blocking cast handler at each such call. A wait only a closure or a fun
  handed on makes has no site of its own, and is anchored at the handler, the site
  empty.
  """
  relation cast_at(mod: module_name, to: module, site: where), prefer: [by: [:mod, :to]]

  rule cast_at(mod, to, {:at, id}), do: cast_call_site(mod, to, id)
  rule cast_at(mod, to, {:nowhere}), tier: 1, do: blocking_cast_handler(mod: mod, to: to)

  rule chain_found(
         from: mod,
         to: to,
         kind: "cast",
         depth: 1,
         inferred: "",
         caller_ms: 0,
         downstream_ms: 0,
         site: site
       ) do
    cast_at(mod, to, site)
  end

  # ── Timeout-aware sync dependency ──────────────────────────────────

  @doc """
  `mod`'s handle_call/3 waits on another module's server, with the
  timeout of its call.
  """
  relation handle_call_waits_on(mod: module_name, to: module, timeout: timeout)

  rule handle_call_waits_on(mod, to, ms) do
    handle_call_function(mod, h)
    reaches_sync_dependency_timeout(h, to, ms)
    {:mod, mod} != to
  end

  # ── Output: timeout insufficient ───────────────────────────────────

  @doc """
  The caller's timeout is shorter than its callee's outgoing call timeout. The callee
  may still be waiting legitimately when the caller times out.
  """
  relation insufficient_timeout(
             caller: module_name,
             callee: module_name,
             caller_ms: int64,
             callee_ms: int64
           )

  rule insufficient_timeout(
         caller: caller,
         callee: callee,
         caller_ms: caller_ms,
         callee_ms: callee_ms
       ) do
    handle_call_waits_on(caller, {:mod, callee}, {:ms, caller_ms})
    handle_call_waits_on(mod: callee, timeout: {:ms, callee_ms})
    # The caller's known finite timeout is strictly shorter than the callee's.
    # Equality commonly represents two default 5-second budgets, so it is not
    # reported.
    caller_ms < callee_ms
  end

  rule chain_found(
         from: caller,
         to: {:mod, callee},
         kind: "budget",
         depth: 1,
         inferred: "",
         caller_ms: caller_ms,
         downstream_ms: callee_ms,
         site: site
       ) do
    insufficient_timeout(
      caller: caller,
      callee: callee,
      caller_ms: caller_ms,
      callee_ms: callee_ms
    )

    timed_wait(mod: caller, target: {:mod, callee}, timeout: {:ms, caller_ms}, site: site)
  end

  # ── Output: infinity timeout in chain ──────────────────────────────

  @doc """
  A handle_call/3 waits with no deadline on a server that may itself
  wait, so a caller waiting on the first waits forever with it.
  """
  relation infinite_wait_in_chain(caller: module_name, server: module_name)

  rule infinite_wait_in_chain(caller, server) do
    handle_call_waits_forever_on(caller, {:mod, server})
    gen_server_like(server)
    not answers_straight_away(server)
  end

  @doc "The handle_call/3's wait on the server has an :infinity timeout."
  relation handle_call_waits_forever_on(mod: module_name, to: module), inline: true

  rule handle_call_waits_forever_on(mod, to), do: handle_call_waits_on(mod, to, {:forever})

  rule wait_found(
         func: {:mfa, caller, "handle_call", 3},
         site: site,
         kind: "infinity",
         subject: server,
         detail: "",
         nodes: ""
       ) do
    infinite_wait_in_chain(caller, server)
    timed_wait(mod: caller, target: {:mod, server}, timeout: {:forever}, site: site)
  end

  @doc """
  The handler call site for a timed wait, including helper/API calls and targets
  resolved by tags or points-to. An empty site means the wait
  occurs in a closure without a handler call anchor; findings fall back to the
  function.
  """
  relation timed_wait_site(mod: module_name, target: module, timeout: timeout, site: instr_id)

  rule timed_wait_site(mod: mod, target: t, timeout: ms, site: id) do
    handle_call_waits_on(mod, t, ms)
    handle_call_function(mod, h)
    sync_call_site(id: id, caller_func: h, callee_mod: t, timeout: ms)
  end

  rule timed_wait_site(mod: mod, target: {:mod, t}, timeout: ms, site: id) do
    handle_call_waits_on(mod, {:mod, t}, ms)
    handle_call_function(mod, h)
    tag_attributed_call(id: id, func: h, mod: t, timeout: ms)
  end

  rule timed_wait_site(mod: mod, target: t, timeout: ms, site: anchor) do
    handle_call_waits_on(mod, t, ms)
    handle_call_function(mod, h)
    process_call(func: h, anchor: anchor, site: site, api_kind: "call", process: p)
    server_process(p, t)
    sync_call_site(id: site, timeout: ms)
  end

  rule timed_wait_site(mod: mod, target: t, timeout: ms, site: id) do
    handle_call_waits_on(mod, t, ms)
    handle_call_function(mod, h)
    call_instr(h, g, id)
    not side_call(h, g)
    reaches_sync_dependency_timeout(g, t, ms)
  end

  @doc "A handler's timed wait at each of its sites, or once with an empty site when it has none."
  relation timed_wait(mod: module_name, target: module, timeout: timeout, site: where),
    prefer: [by: [:mod, :target, :timeout]]

  rule timed_wait(mod: mod, target: t, timeout: ms, site: {:at, id}) do
    timed_wait_site(mod: mod, target: t, timeout: ms, site: id)
  end

  rule timed_wait(mod: mod, target: t, timeout: ms, site: {:nowhere}), tier: 1 do
    handle_call_waits_on(mod, t, ms)
  end

  @doc """
  Servers that answer without adding a wait

  For infinity targets, prove that handle_call replies immediately, does not defer, and
  reaches no unbounded receive, opaque call, or unvetted external call. Same-module
  helpers are checked too. This suppresses the extra-wait finding; the server may still
  be busy or blocked in another callback. Unlike startup's `handler_blocks`,
  suppression requires proof that no unbounded wait is added.
  """
  relation infinity_target(mod: module), inline: true

  rule infinity_target(m), do: handle_call_waits_forever_on(to: m)

  # Work that blocks the handler: its same-module stack and tasks it awaits. Exclude
  # detached closures.
  instance answer_reach = Forward[root: func_id], edge: same_module_holding_edge

  rule answer_reach.root(h, h) do
    infinity_target({:mod, m})
    handle_call_function(m, h)
  end

  @doc """
  The handler may delay its reply through an untimed receive, deferred reply,
  unresolved call, or external call that cannot answer promptly.
  """
  relation may_wait_to_answer(handler: func_id)

  rule may_wait_to_answer(h) do
    answer_reach.reaches(h, f)
    receive_start(caller: f, blocking: 1)
  end

  # Returning {:noreply, …} defers the reply to a later callback. The caller waits for
  # that reply, which may never arrive.
  rule may_wait_to_answer(h) do
    infinity_target({:mod, m})
    defers_reply(mod: m, func: h)
  end

  rule may_wait_to_answer(h) do
    answer_reach.reaches(h, f)
    dynamic_call(caller: f, kind: kind)
    unseen_call(kind)
  end

  rule may_wait_to_answer(h) do
    answer_reach.reaches(h, f)
    fun_ref(f, g)
    function_def(func: f, mod: own)
    not function_def(func: g, mod: own)
  end

  rule may_wait_to_answer(h) do
    answer_reach.reaches(h, f)
    out_call(func: f, id: id)
    not answers_in_time(id)
  end

  @doc "The server's handle_call/3 answers at once: it cannot wait."
  relation answers_straight_away(mod: module_name)

  rule answers_straight_away(m) do
    infinity_target({:mod, m})
    handle_call_function(m, h)
    not may_wait_to_answer(h)
  end

  @doc """
  Synchronous wait cycles

  `phase` is `call`, `continue` for mutual startup continuations, or `self`. Report
  each cycle from its least module `mod_a` and the next module `mod_b`. `witness_a`
  starts the cycle; `witness_b` closes it, possibly from a later module in a longer
  cycle. `call_cycle_path` supplies the edges.
  """
  relation call_cycle(
             mod_a: module_name,
             mod_b: module_name,
             witness_a: func_id,
             witness_b: func_id,
             phase: cycle_phase,
             site_a: where,
             site_b: where
           )

  output call_cycle

  @doc """
  A cycle of waits made by the servers' own processes. `a` is the least module and `z`
  closes the cycle; for two servers, `z` is `b`.
  """
  relation wait_cycle(a: module_name, b: module_name, first_wait: func_id, closing_wait: func_id)

  rule wait_cycle(a: a, b: b, first_wait: first_wait, closing_wait: closing_wait) do
    process_waits_on(a, b, first_wait)
    ring_closes_at(a, b, z)
    process_waits_on(z, a, closing_wait)
  end

  rule call_cycle(
         mod_a: a,
         mod_b: b,
         witness_a: first_wait,
         witness_b: closing_wait,
         phase: "call",
         site_a: site_a,
         site_b: site_z
       ) do
    wait_cycle(a: a, b: b, first_wait: first_wait, closing_wait: closing_wait)
    sync_site_or_empty(first_wait, {:mod, b}, site_a)
    sync_site_or_empty(closing_wait, {:mod, a}, site_z)
  end

  @doc """
  A cycle starting at least module `a`: its peer `b` reaches `z` through later modules,
  and `z` waits on `a`. Restricting traversal to later modules avoids duplicate cycle
  starts and path enumeration.
  """
  relation ring_closes_at(a: module_name, b: module_name, z: module_name)

  rule ring_closes_at(a, b, z) do
    waits_through_later(a, b, z)
    process_waits_on(a: z, b: a)
  end

  @doc """
  b is a module after a that a's process waits on, and z one b's
  reaches through waits among modules after a.
  """
  relation waits_through_later(a: module_name, b: module_name, z: module_name)

  rule waits_through_later(a, b, b) do
    process_waits_on(a: a, b: b)
    a < b
  end

  rule waits_through_later(a, b, z) do
    waits_through_later(a, b, y)
    process_waits_on(a: y, b: z)
    a < z
  end

  @doc """
  Identify the waiting process

  A module dependency alone does not prove that module's process waits: exported client
  functions run in their callers. For cycle candidates, trace each witness back to a
  callback on the module's own stack, including tasks it awaits.
  """
  relation cycle_candidate(a: module_name, b: module_name)

  rule cycle_candidate(a, b) do
    module_sync_dependency(from_mod: a, to_mod: {:mod, b})
    sync_reach(b, a)
  end

  @doc """
  Transitive module-level wait dependencies, limited to modules that both wait and are
  waited on, since only those can participate in cycles.
  """
  relation sync_link(a: module_name, b: module_name)

  rule sync_link(a, b) do
    module_sync_dependency(from_mod: a, to_mod: {:mod, b})
    module_sync_dependency(from_mod: b)
    module_sync_dependency(to_mod: {:mod, a})
  end

  relation sync_reach(a: module_name, b: module_name)

  rule sync_reach(a, b), do: sync_link(a, b)

  rule sync_reach(a, c) do
    sync_reach(a, b)
    sync_link(b, c)
  end

  # `holds.reaches(f, w)`: f runs the witness w while it runs, on its own
  # stack or in a task it waits for.
  instance holds = Backward[target: func_id], edge: holding_edge

  rule holds.seed(w, w) do
    cycle_candidate(a, b)
    module_sync_dependency(a, {:mod, b}, w)
  end

  @doc """
  Classify process entries as startup ("start": init/1 or a channel's join/3) or normal
  operation ("run": other callbacks).
  """
  relation process_code(mod: module_name, func: func_id, phase: phase),
    prefer: [by: [:mod, :func]]

  relation start_code(mod: module_name, func: func_id)

  rule start_code(m, f), do: init_function(m, f)

  rule start_code(m, f) do
    otp_callback(func: f, mod: m, callback: "join", behaviour: "Phoenix.Channel")
  end

  rule process_code(m, f, "start"), do: start_code(m, f)
  rule process_code(m, f, "run"), tier: 1, do: process_entry(m, f)

  @doc "a's process waits on b's at `w`, a function of a's it runs."
  relation process_dependency(a: module_name, b: module_name, w: func_id, phase: phase)

  rule process_dependency(a: a, b: b, w: w, phase: phase) do
    cycle_candidate(a, b)
    module_sync_dependency(a, {:mod, b}, w)
    process_code(a, e, phase)
    holds.reaches(e, w)
  end

  @doc """
  Waits during startup

  An unnamed starting process has not yet returned its pid to its starter. Count its
  wait only if it can already be addressed by name or the peer's entered request clause
  calls it back. Unseen peer handlers are assumed able to call back.
  Known limit: a peer may defer the reply and call back from another callback; reply
  flow is not tracked, so that deadlock can be missed.
  """
  relation nameable(mod: module)

  rule nameable({:mod, m}), do: named_process(mod: m)

  rule nameable(m) do
    named_pid(process: p)
    server_process(p, m)
  end

  rule nameable(m), do: sync_call(callee_mod: m)
  rule nameable(m), do: async_cast(callee_mod: m)

  @doc "b's handler of the request a's start makes at `w` calls a back."
  relation calls_back(b: module_name, a: module_name, w: func_id)

  rule calls_back(b, a, w) do
    process_dependency(a: a, b: b, w: w, phase: "start")
    not handle_call_function(mod: b)
  end

  rule calls_back(b, a, w) do
    process_dependency(a: a, b: b, w: w, phase: "start")
    reaches_sync_request(w, {:mod, b}, request)
    clause_dependency(mod: b, clause: clause, to: {:mod, a})
    (request = clause) or (clause = {:any}) or (request = {:any})
  end

  @doc """
  Process a waits on process b at w, either during normal operation or during startup
  when the start can participate in a cycle.
  """
  relation process_waits_on(a: module_name, b: module_name, w: func_id)

  rule process_waits_on(a, b, w), do: process_dependency(a: a, b: b, w: w, phase: "run")

  rule process_waits_on(a, b, w) do
    process_dependency(a: a, b: b, w: w, phase: "start")
    nameable({:mod, a})
  end

  rule process_waits_on(a, b, w), do: calls_back(b, a, w)

  @doc """
  Two servers wait on each other from handle_continue/2 after both have initialized.
  Neither processes its mailbox. Report once, ordered by module.
  """
  relation continue_cycle(a: module_name, b: module_name, a_wait: func_id, b_wait: func_id)

  rule continue_cycle(a: a, b: b, a_wait: a_wait, b_wait: b_wait) do
    continues_into_wait_on(a, {:mod, b}, a_wait)
    continues_into_wait_on(b, {:mod, a}, b_wait)
    # The pair is taken in one order, so it is reported once.
    a < b
  end

  @doc """
  A handle_continue/2 that init/1 continues to waits on another module's
  server at `w` (continue_dependency, `Argus.Rules.Clientlib.Entries`).
  """
  relation continues_into_wait_on(mod: module_name, to: module, w: func_id), inline: true

  rule continues_into_wait_on(mod, to, w), do: continue_dependency(mod, to, w)

  rule call_cycle(
         mod_a: a,
         mod_b: b,
         witness_a: a_wait,
         witness_b: b_wait,
         phase: "continue",
         site_a: site_a,
         site_b: site_b
       ) do
    continue_cycle(a: a, b: b, a_wait: a_wait, b_wait: b_wait)
    continue_wait(a, {:mod, b}, site_a)
    continue_wait(b, {:mod, a}, site_b)
  end

  @doc """
  A synchronous self-call through self(), a helper parameter, or a name held only by
  this module's processes. The gen API exits with `:calling_self`. These one-process
  cycles are separate from multi-module rings.
  """
  relation call_to_self(func: func_id, call: instr_id), inline: true

  rule call_to_self(func, call), do: self_call(func, call)

  rule call_cycle(
         mod_a: m,
         mod_b: m,
         witness_a: func,
         witness_b: func,
         phase: "self",
         site_a: {:at, call},
         site_b: {:at, call}
       ) do
    call_to_self(func, call)
    function_def(func: func, mod: m)
  end

  @doc """
  The witness's own call or call into the target's client API. Empty when another
  callee makes the dependency and no site in the witness identifies it.
  """
  relation sync_site_or_empty(func: func_id, mod: module, site: where),
    prefer: [by: [:func, :mod]]

  rule sync_site_or_empty(f, m, {:at, id}), do: sync_site(f, m, id)

  # With no such site, each call of the witness into the other module.
  rule sync_site_or_empty(f, {:mod, m}, {:at, id}), tier: 1 do
    module_sync_dependency(to_mod: {:mod, m}, witness: f)
    call_instr(f, g, id)
    function_def(func: g, mod: m)
  end

  rule sync_site_or_empty(f, m, {:nowhere}), tier: 2 do
    module_sync_dependency(to_mod: m, witness: f)
  end

  @doc """
  Evidence edges for a `call_cycle` finding. Frames are deduplicated by cycle and
  module pair. `how = tag` marks a target inferred from the message tag; `static` marks
  a named callee.
  """
  relation call_cycle_path(
             mod_a: module_name,
             mod_b: module_name,
             from_mod: module_name,
             to_mod: module_name,
             witness: func_id,
             how: symbol,
             site: where
           ),
           prefer: [by: [:witness, :to_mod]]

  output call_cycle_path

  rule call_cycle_path(
         mod_a: a,
         mod_b: b,
         from_mod: from_mod,
         to_mod: to_mod,
         witness: witness,
         how: "tag",
         site: site
       ) do
    ring_edge(a: a, b: b, from_mod: from_mod, to_mod: to_mod, witness: witness)
    reaches_tag_dependency(witness, to_mod)
    sync_site_or_empty(witness, {:mod, to_mod}, site)
  end

  rule call_cycle_path(
         mod_a: a,
         mod_b: b,
         from_mod: from_mod,
         to_mod: to_mod,
         witness: witness,
         how: "static",
         site: site
       ),
       tier: 1 do
    ring_edge(a: a, b: b, from_mod: from_mod, to_mod: to_mod, witness: witness)
    sync_site_or_empty(witness, {:mod, to_mod}, site)
  end

  @doc """
  Edges in a call_cycle: a → b, then the path back to a through modules ordered after
  a.
  """
  relation ring_edge(
             a: module_name,
             b: module_name,
             from_mod: module_name,
             to_mod: module_name,
             witness: func_id
           )

  rule ring_edge(a: a, b: b, from_mod: a, to_mod: b, witness: w) do
    wait_cycle(a: a, b: b)
    process_waits_on(a, b, w)
  end

  rule ring_edge(a: a, b: b, from_mod: x, to_mod: y, witness: w) do
    wait_cycle(a: a, b: b)
    waits_through_later(a, b, x)
    process_waits_on(x, y, w)
    back_to(a, y)
  end

  @doc "y is a, or a module after a that reaches a through modules after a."
  relation back_to(a: module_name, y: module_name)

  rule back_to(a, a), do: ring_closes_at(a: a)
  rule back_to(a, z), do: ring_closes_at(a: a, z: z)

  rule back_to(a, y) do
    back_to(a, z)
    z != a
    process_waits_on(a: y, b: z)
    a < y
  end

  # ══ Synchronous fan-in ══════════════════════════════════════════════

  # The fewest calling modules that make a server a bottleneck: fewer is
  # an ordinary centralized service. The handlers that hand their
  # requests off are looked for in the servers with as many.
  @bottleneck_callers 5

  @doc """
  Many modules wait on one shared server process: it answers them one at a
  time, and every call queues behind the others.
  """
  relation serialization_bottleneck(server: module_name, callers: number)

  rule serialization_bottleneck(server, callers) do
    direct_callers(server, callers)
    callers >= @bottleneck_callers
    not runs_per_instance({:mod, server})
    not hands_requests_off(server)
  end

  @doc """
  A function of `caller_mod` that waits on `server` itself: it makes the
  call, or calls the server's client API (sync_dependency, `Argus.Rules.Clientlib.Calls`).
  Its own callers wait through it and are not counted again: callers that
  all go through one facade count once, as the facade's module.
  """
  relation direct_caller(caller_mod: module_name, server: module_name, witness: func_id)

  rule direct_caller(caller_mod, server, f) do
    sync_dependency(f, {:mod, server})
    function_def(func: f, mod: caller_mod)
    caller_mod != server
    gen_server_like(server)
  end

  relation direct_callers(server: module_name, callers: number)

  rule direct_callers(server, n) do
    direct_caller(server: server)
    n = count(direct_caller(caller_mod: c, server: server))
  end

  @doc """
  Whether the callers share one process

  A module whose every start the program makes is unnamed (start_link/2
  and its kin) or named per key (a via name with a computed key) runs a
  process per start, and its callers each wait on their own (roux's
  TableOwner, one per database). Any sign the process is shared keeps the
  count: a start with a name, literal or not; a registration; a call or
  cast by a literal name. A module with no start in sight counts as shared.
  """
  relation runs_per_instance(server: module)

  rule runs_per_instance(m) do
    starts_an_instance(server: m)
    not may_run_shared(m)
  end

  @doc """
  The start at `site` makes a process of `server` under no name its
  callers share.
  """
  relation starts_an_instance(server: module, site: instr_id)

  rule starts_an_instance(m, id) do
    process_start(id: id, func: f, kind: "server", runs: runs)
    runs_server(runs, m)
    remote_call(id: id, caller: f, mod: api_mod, func: api_fun, arity: arity)
    unnamed_start(api_mod, api_fun, arity)
  end

  rule starts_an_instance(m, id) do
    process_start(id: id, func: f, process: p, kind: "server", runs: runs)
    runs_server(runs, m)
    creating_operation(id: id, func: f, api: "start_via")
    not process_register_var(id: id, func: f, source: {:process, p})
  end

  @doc "The server starts that take no name."
  relation unnamed_start(mod: module_name, fun: symbol, arity: number)

  facts unnamed_start: [
          {"GenServer", "start", 2},
          {"GenServer", "start_link", 2},
          {"GenStateMachine", "start", 2},
          {"GenStateMachine", "start_link", 2},
          {"GenStage", "start", 2},
          {"GenStage", "start_link", 2},
          {":gen_server", "start", 3},
          {":gen_server", "start_link", 3},
          {":gen_server", "start_monitor", 3},
          {":gen_statem", "start", 3},
          {":gen_statem", "start_link", 3},
          {":gen_statem", "start_monitor", 3}
        ]

  @doc """
  A start through a supervisor runs the module's own start function,
  whose start decides the name.
  """
  relation supervisor_start_call(site: instr_id)

  rule supervisor_start_call(id), do: child_start_call(id)

  relation may_run_shared(server: module)

  rule may_run_shared(m) do
    process_start(id: id, kind: "server", runs: runs)
    runs_server(runs, m)
    not starts_an_instance(m, id)
    not supervisor_start_call(id)
  end

  rule may_run_shared({:mod, m}), do: named_process(mod: m)

  rule may_run_shared(m) do
    named_pid(process: p)
    server_process(p, m)
  end

  rule may_run_shared(m), do: sync_call(callee_mod: m)
  rule may_run_shared(m), do: async_cast(callee_mod: m)

  @doc """
  Requests handed off

  A server whose handle_call/3 only queues its caller and starts the work
  in another process, answering with GenServer.reply/2 later (argus's
  Builder), keeps its mailbox moving while the work runs. Every return of
  the handler must defer: a reply built in the handler, or a return left
  to a tail call (whose shape is unknown), or a value the handler did not
  build (a fun's answer, a term read from the state:
  callback_return_opaque), may be the slow path. Deferring
  to a continuation or a message of its own does the work on the server's
  own stack, and still counts.
  """
  relation hands_requests_off(server: module_name)

  rule hands_requests_off(m) do
    handle_call_function(m, h)
    defers_reply(mod: m, func: h)
    not may_answer_in_handler(h)
    handoff.reaches(h, f)
    process_start(func: f)
  end

  relation may_answer_in_handler(handler: func_id)

  rule may_answer_in_handler(h) do
    handle_call_function(func: h)
    callback_return(func: h, callback: "handle_call", tag: tag)
    tag != ":noreply"
  end

  rule may_answer_in_handler(h) do
    handle_call_function(func: h)
    callback_return_opaque(func: h, callback: "handle_call")
  end

  rule may_answer_in_handler(h) do
    handle_call_function(func: h)
    local_call(id: id, caller: h)
    tail_call(id)
  end

  rule may_answer_in_handler(h) do
    handle_call_function(func: h)
    remote_call(id: id, caller: h, mod: m, func: f, arity: a)
    tail_call(id)
    not never_returns(m, f, a)
  end

  # A call that runs what it is handed (`dispatch_call`) is a remote call or
  # an apply: in tail position it is the rule above's or this one's.
  rule may_answer_in_handler(h) do
    handle_call_function(func: h)
    dynamic_call(id: id, caller: h)
    tail_call(id)
  end

  @doc """
  A call that raises, throws or exits its caller, and so answers nothing:
  a handler's tail call to one is its error path (Elixir 1.19 compiles
  Map.put/3's :badmap error as a tail call to :erlang.error/1). exit/2
  signals another process and returns.
  """
  relation never_returns(mod: module_name, fun: symbol, arity: number)

  facts never_returns: [
          {":erlang", "error", 1},
          {":erlang", "error", 2},
          {":erlang", "error", 3},
          {":erlang", "exit", 1},
          {":erlang", "throw", 1},
          {":erlang", "raise", 3}
        ]

  # The handler's own stack, in its module: where it starts the process it
  # hands the request to.
  instance handoff = Forward[root: func_id], edge: same_module_own_stack_edge

  rule handoff.root(h, h) do
    handle_call_function(m, h)
    defers_reply(mod: m, func: h)
    direct_callers(m, n)
    n >= @bottleneck_callers
  end

  @doc """
  Every call into the server waits with :infinity ("infinity"), or some
  can give up ("bounded"): a finite or default timeout, or one the bytecode
  does not show.
  """
  relation fan_in_waits(server: module_name, waits: fan_in_wait), prefer: [by: [:server]]

  rule fan_in_waits(m, "bounded") do
    serialization_bottleneck(server: m)
    may_give_up(m)
  end

  rule fan_in_waits(m, "infinity"), tier: 1, do: serialization_bottleneck(server: m)

  relation may_give_up(server: module_name)

  rule may_give_up(m) do
    direct_caller(server: m, witness: f)
    sync_dependency_timeout(f, {:mod, m}, timeout)
    timeout != {:forever}
  end

  rule may_give_up(m) do
    direct_caller(server: m, witness: f)
    not sync_dependency_timeout(func: f, mod: {:mod, m})
  end

  @doc "The number of modules calling each such server directly."
  relation sync_call_fan_in(target_mod: module_name, callers: number, waits: fan_in_wait)
  output sync_call_fan_in

  rule sync_call_fan_in(target_mod, cnt, waits) do
    serialization_bottleneck(target_mod, cnt)
    fan_in_waits(target_mod, waits)
  end

  # ── Bottleneck callers ──────────────────────────────────────────────────

  @doc """
  Caller evidence for a fan-in finding: the functions calling the server.
  Keep one row per witness; deduplicate displayed frames by (caller_mod,
  target_mod).
  """
  relation bottleneck_caller(caller_mod: module_name, target_mod: module_name, witness: func_id)
  output bottleneck_caller

  rule bottleneck_caller(caller_mod, target_mod, witness) do
    direct_caller(caller_mod, target_mod, witness)
    serialization_bottleneck(server: target_mod)
  end

  @doc """
  Receives on an OTP callback's own stack. Exclude edges into detached or deferred
  functions (runs_elsewhere).
  """
  relation same_process_edge(caller: func_id, callee: func_id)

  rule same_process_edge(caller, callee) do
    call_edge(caller, callee)
    not runs_elsewhere(caller, callee)
    not side_call(caller, callee)
  end

  @doc """
  A process entry and its loop behaviour, including callbacks, init, terminate, statem
  states, and inferred unlisted servers.
  """
  relation loop_entry(entry: func_id, mod: module_name, behaviour: symbol)

  rule loop_entry(e, m, b) do
    process_entry(m, e)
    behaves_as(m, b)
    process_behaviour(b, "loop")
  end

  rule loop_entry(e, m, b) do
    process_entry(m, e)
    unlisted_server(m)
    behaves_as(m, b)
  end

  @doc """
  Same-process reach from a callback: the callback itself (`direct`) or one helper call
  (`helper`). The one-hop limit avoids reporting OTP's internal receives behind peer
  calls, which synchronous-call rules already cover.
  """
  relation callback_reaches(entry: func_id, func: func_id, proximity: symbol)

  rule callback_reaches(entry, entry, "direct"), do: loop_entry(entry: entry)

  rule callback_reaches(entry, callee, "helper") do
    loop_entry(entry: entry)
    same_process_edge(entry, callee)
  end

  # ── Findings ─────────────────────────────────────────────────────

  @doc """
  An unbounded receive on an OTP callback's stack with no guaranteed completion
  message. Init receives are reported by startup's `unbounded_effect_in_init` instead.
  """
  relation hanging_receive(
             receive: instr_id,
             func: func_id,
             callback: func_id,
             proximity: symbol,
             how: symbol
           )

  rule hanging_receive(
         receive: receive,
         func: func,
         callback: callback,
         proximity: proximity,
         how: how
       ) do
    waits_without_timeout(
      receive: receive,
      func: func,
      callback: callback,
      proximity: proximity,
      how: how
    )

    not is_init(callback)
    not ends_when_peer_exits(receive, callback)
    not takes_fired_timer_message(receive)
  end

  rule receive_in_callback(
         id: receive,
         func: func,
         callback: callback,
         behaviour: behaviour,
         proximity: proximity,
         bounded: "false",
         timeout: how
       ) do
    hanging_receive(
      receive: receive,
      func: func,
      callback: callback,
      proximity: proximity,
      how: how
    )

    loop_entry(entry: callback, behaviour: behaviour)
  end

  @doc """
  A callback receive without a timeout that ends when its peer exits. Reported with
  bound `down`; it can hold the callback for the peer's lifetime. Init receives are
  reported by startup.
  """
  relation receive_until_peer_exits(
             receive: instr_id,
             func: func_id,
             callback: func_id,
             proximity: symbol,
             how: symbol
           )

  rule receive_until_peer_exits(
         receive: receive,
         func: func,
         callback: callback,
         proximity: proximity,
         how: how
       ) do
    waits_without_timeout(
      receive: receive,
      func: func,
      callback: callback,
      proximity: proximity,
      how: how
    )

    not is_init(callback)
    ends_when_peer_exits(receive, callback)
    not takes_fired_timer_message(receive)
  end

  rule receive_in_callback(
         id: receive,
         func: func,
         callback: callback,
         behaviour: behaviour,
         proximity: proximity,
         bounded: "down",
         timeout: how
       ) do
    receive_until_peer_exits(
      receive: receive,
      func: func,
      callback: callback,
      proximity: proximity,
      how: how
    )

    loop_entry(entry: callback, behaviour: behaviour)
  end

  @doc """
  A timed receive on an OTP callback's stack has a bounded wait but still consumes and
  re-scans the behaviour's mailbox. A receive another callback runs with no timeout is
  reported as that one, once.
  """
  relation timed_receive_in_callback(
             receive: instr_id,
             func: func_id,
             callback: func_id,
             proximity: symbol
           )

  rule timed_receive_in_callback(
         receive: receive,
         func: func,
         callback: callback,
         proximity: proximity
       ) do
    waits_with_timeout(receive, func)
    callback_reaches(callback, func, proximity)
    not waits_without_timeout(receive: receive, func: func, callback: callback)
    not untimed_in_a_callback(receive)
    not polls_cancelled_timer(receive)
  end

  rule receive_in_callback(
         id: receive,
         func: func,
         callback: callback,
         behaviour: behaviour,
         proximity: proximity,
         bounded: "true",
         timeout: "after"
       ) do
    timed_receive_in_callback(
      receive: receive,
      func: func,
      callback: callback,
      proximity: proximity
    )

    loop_entry(entry: callback, behaviour: behaviour)
  end

  @doc """
  The receive in `func` waits with no timeout when `callback` runs it: it has no
  `after` ("none"), or its `after` takes the timeout from a parameter the callback
  passes as `:infinity` ("caller"). A literal :infinity compiles to no `after` at all.
  A timeout read from state or computed is not followed: such a receive counts as
  timed.
  """
  relation waits_without_timeout(
             receive: instr_id,
             func: func_id,
             callback: func_id,
             proximity: symbol,
             how: symbol
           )

  rule waits_without_timeout(
         receive: receive,
         func: func,
         callback: callback,
         proximity: proximity,
         how: "none"
       ) do
    receive_start(id: receive, caller: func, blocking: 1)
    callback_reaches(callback, func, proximity)
  end

  rule waits_without_timeout(
         receive: receive,
         func: func,
         callback: callback,
         proximity: "helper",
         how: "caller"
       ) do
    receive_timeout_param(receive, func, pos)
    callback_reaches(callback, func, "helper")
    infinity_arg(callback, func, pos)
  end

  @doc "Some callback other than init/1 runs the receive with no timeout."
  relation untimed_in_a_callback(receive: instr_id)

  rule untimed_in_a_callback(receive) do
    waits_without_timeout(receive: receive, callback: callback)
    not is_init(callback)
  end

  @doc "The receive in `func` has an `after`: it can end without its message."
  relation waits_with_timeout(receive: instr_id, func: func_id), inline: true

  rule waits_with_timeout(receive, func) do
    receive_start(id: receive, caller: func, blocking: 0)
  end

  @doc """
  The receive accepts a monitor's :DOWN, or a linked peer's :EXIT while the callback
  traps exits. Its wait ends no later than that peer's lifetime; other clauses may end
  it sooner.
  """
  relation ends_when_peer_exits(receive: instr_id, callback: func_id)

  rule ends_when_peer_exits(receive, callback) do
    down_bounded(receive)
    waits_without_timeout(receive: receive, callback: callback)
  end

  rule ends_when_peer_exits(receive, callback) do
    trapped_exit_ends(receive, func)
    callback_reaches(entry: callback, func: func)
  end

  @doc """
  A receive pinned to a linked process or port's EXIT while trapping exits. The linked
  peer's exit ends the wait; see exit_pinned and `Argus.Rules.Clientlib.Trapping`.
  """
  relation trapped_exit_ends(id: instr_id, func: func_id)

  rule trapped_exit_ends(id, f) do
    exit_pinned(id, f)
    flag_set_before(f, id) or (entered_trapping(f) and not cleared_before(id))
  end

  # ── The cancel_timer flush idiom ─────────────────────────────────

  @doc """
  A blocking receive that runs only where cancel_timer/1 said the timer
  had already fired, and takes its message, is no hang (flush_receive,
  `Argus.Rules.Clientlib.TimerFlush`).
  """
  relation takes_fired_timer_message(receive: instr_id)

  rule takes_fired_timer_message(receive), do: flush_receive(receive)

  @doc """
  A bounded receive flushing a cancelled timer's message (`flush_poll`). Exempt at any
  timeout because facts distinguish bounded from unbounded receives but do not retain
  the timeout value.
  """
  relation polls_cancelled_timer(receive: instr_id)

  rule polls_cancelled_timer(receive), do: flush_poll(receive)

  # Socket waits on an OTP callback's stack
  #
  # Detect socket calls with infinity timeouts, including forwarded literals, and
  # connects bounded only by the operating system. Same-process traversal excludes
  # detached work. Init receives belong to startup; connects are checked here even during
  # init. Non-OTP reader processes are excluded.

  @doc """
  An unbounded socket call on a server callback's stack, excluding init/1. An
  unresponsive peer can block the server indefinitely.
  """
  relation socket_wait_in_callback(
             site: instr_id,
             func: func_id,
             api: func_id,
             server: module_name
           )

  rule socket_wait_in_callback(site: site, func: func, api: api, server: server) do
    waits_on_socket_forever(site: site, func: func, api: api, holder: holder)
    runs_in_callback_of(holder, server)
    not receive_during_init(site)
  end

  rule wait_found(
         func: func,
         site: {:at, site},
         kind: "socket",
         subject: text,
         detail: server,
         nodes: ""
       ) do
    socket_wait_in_callback(site: site, func: func, api: api, server: server)
    func_text(api, text)
  end

  @doc """
  An infinite socket timeout: omitted, explicitly :infinity, or supplied as :infinity
  by a forwarding caller (`holder`).
  """
  relation waits_on_socket_forever(site: instr_id, func: func_id, api: func_id, holder: func_id)

  rule waits_on_socket_forever(site: id, func: f, api: api, holder: f) do
    socket_wait(id: id, func: f, api: api, timeout: {:forever})
  end

  # The caller spelling :infinity into the timeout parameter, through any chain of
  # callers handing it on (the values stage's param_origin), holds the wait.
  rule waits_on_socket_forever(site: id, func: f, api: api, holder: c) do
    socket_wait(id: id, func: f, api: api, timeout: {:param, n})
    param_origin(func: f, pos: n, caller: c, value: ":infinity")
  end

  instance socket_reach = Backward[target: func_id]

  rule socket_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule socket_reach.seed(h, h), do: waits_on_socket_forever(holder: h)

  @doc """
  `holder` runs on `server`'s callback stack outside init/1. socket_reach excludes
  detached functions.
  """
  relation runs_in_callback_of(holder: func_id, server: module_name)

  rule runs_in_callback_of(h, m) do
    otp_callback(func: c, mod: m, callback: name)
    name != "init"
    socket_reach.reaches(c, h)
  end

  relation socket_receive_api(api: func_id)

  facts socket_receive_api: [
          {{:mfa, ":gen_tcp", "recv", 2}},
          {{:mfa, ":gen_tcp", "recv", 3}},
          {{:mfa, ":ssl", "recv", 2}},
          {{:mfa, ":ssl", "recv", 3}}
        ]

  @doc """
  A recv init/1 runs: startup's finding (unbounded_effect_in_init,
  "recv"), reported there once.
  """
  relation receive_during_init(site: instr_id)

  rule receive_during_init(id) do
    waits_on_socket_forever(site: id, api: api, holder: h)
    socket_receive_api(api)
    init_function(func: c)
    socket_reach.reaches(c, h)
  end

  # ══ Remote calls and cluster-wide locks ═════════════════════════════

  # ── RPC without timeout ──────────────────────────────────────────

  @doc """
  An RPC without a deadline whose target may wait. A connected, unresponsive peer can
  block it indefinitely; disconnection is detected through node monitoring. Init RPCs
  are reported by startup's `blocks_on_peer` instead.
  """
  relation rpc_without_timeout(func: func_id, call: instr_id, variant: symbol)

  rule rpc_without_timeout(func, call, variant) do
    makes_rpc(func, call, variant)
    no_timeout(call)
    not answers_at_once(call)
    not bounds_its_wait(call)
    not during_init(call)
  end

  # One row per RPC instruction `call`; findings deduplicate by (func, variant). `detail`
  # is "caller" for a forwarded :infinity timeout, otherwise empty.
  rule wait_found(
         func: func,
         site: {:at, call},
         kind: "rpc",
         subject: variant,
         detail: "",
         nodes: ""
       ) do
    rpc_without_timeout(func, call, variant)
    rpc_call(id: call, timeout: {:forever})
  end

  rule wait_found(
         func: func,
         site: {:at, call},
         kind: "rpc",
         subject: variant,
         detail: "caller",
         nodes: ""
       ) do
    rpc_without_timeout(func, call, variant)
    rpc_infinity_caller(func: func, call: call)
  end

  @doc "An :rpc call a function makes, and which of the rpc functions it is."
  relation makes_rpc(func: func_id, call: instr_id, variant: symbol), inline: true

  rule makes_rpc(f, call, variant), do: rpc_call(id: call, func: f, variant: variant)

  @doc """
  An RPC waits indefinitely when its timeout is omitted, explicitly :infinity, or
  passed as :infinity through a parameter.
  """
  relation no_timeout(call: instr_id), inline: true

  rule no_timeout(call), do: rpc_call(id: call, timeout: {:forever})
  rule no_timeout(call), do: rpc_infinity_caller(call: call)

  @doc """
  A wrapper call passing literal :infinity into the RPC timeout parameter. `caller`
  names the supplying function. Further parameter forwarding is not followed because
  `call_arg_forward` stops at the fourth argument, often before the timeout.
  """
  relation rpc_infinity_caller(func: func_id, call: instr_id, caller: func_id)
  output rpc_infinity_caller

  rule rpc_infinity_caller(func, call, caller) do
    rpc_call(id: call, func: func, timeout: {:param, p})
    infinity_arg(caller, func, p)
  end

  @doc """
  An RPC target vetted to return without waiting on another process, such as selected
  BIFs, ETS operations, persistent_term operations, clocks, and signals. Whole-table
  work can still take time. Select, match, and folds are excluded; unlisted targets
  remain reportable. Node monitoring bounds waits caused by disconnection.
  """
  relation answers_at_once(call: instr_id)

  rule answers_at_once(call) do
    rpc_target(call, {:named, mod, fun})
    quick_api(mod, fun)
  end

  rule answers_at_once(call) do
    rpc_target(call, {:named, mod, fun})
    answers_from_os(mod, fun)
  end

  # A closure the rpc runs, when nothing it runs can wait (fun_waits).
  rule answers_at_once(call) do
    rpc_closure(call: call)
    not fun_waits(call)
  end

  relation quick_api(mod: module_name, fun: symbol)

  facts quick_api: [
          {"Process", "alive?"},
          {"Process", "whereis"},
          {"Process", "info"},
          {"Process", "list"},
          {"Process", "registered"},
          {":erlang", "is_process_alive"},
          {":erlang", "whereis"},
          {":erlang", "process_info"},
          {":erlang", "processes"},
          {":erlang", "registered"},
          {":erlang", "system_info"},
          {":erlang", "memory"},
          {":erlang", "statistics"},
          {":erlang", "node"},
          {":erlang", "nodes"},
          {":erlang", "system_time"},
          {":erlang", "monotonic_time"},
          {":erlang", "exit"},
          {"Process", "exit"},
          {":erlang", "send"},
          {"Process", "send"},
          {":erlang", "function_exported"},
          {":erlang", "module_loaded"},
          {"Node", "self"},
          {"Node", "list"},
          {"Node", "alive?"},
          {"System", "system_time"},
          {"System", "monotonic_time"},
          {"System", "os_time"},
          {"System", "version"},
          {"System", "otp_release"},
          {":os", "timestamp"},
          {":os", "system_time"},
          {":os", "getpid"},
          {":ets", "lookup"},
          {":ets", "lookup_element"},
          {":ets", "member"},
          {":ets", "info"},
          {":ets", "tab2list"},
          {":ets", "whereis"},
          {":ets", "insert"},
          {":ets", "insert_new"},
          {":ets", "delete"},
          {":ets", "delete_object"},
          {":ets", "update_counter"},
          {":ets", "update_element"},
          {":ets", "take"},
          {":ets", "first"},
          {":ets", "last"},
          {":ets", "next"},
          {":ets", "prev"},
          {":ets", "first_lookup"},
          {":ets", "last_lookup"},
          {":ets", "next_lookup"},
          {":ets", "prev_lookup"},
          {":persistent_term", "get"},
          {":code", "is_loaded"},
          {"Application", "get_env"},
          {"Application", "fetch_env"},
          {"Application", "fetch_env!"},
          {":application", "get_env"}
        ]

  @doc """
  An RPC target with its own finite deadline. For example,
  `:application.which_applications/0` uses the default GenServer timeout; `/1` uses its
  argument. `rpc_arity` distinguishes them.
  """
  relation bounds_its_wait(call: instr_id)

  rule bounds_its_wait(call) do
    rpc_target(call, {:named, mod, fun})
    rpc_arity(call, n)
    self_bounded_api(mod, fun, n)
  end

  relation self_bounded_api(mod: module_name, fun: symbol, arity: number)

  facts self_bounded_api: [
          {":application", "which_applications", 0},
          {"Application", "started_applications", 0}
        ]

  @doc """
  File metadata requests wait on the kernel file server and disk, without depending on
  a program-owned process.
  """
  relation answers_from_os(mod: module_name, fun: symbol)

  facts answers_from_os: [
          {"File", "stat"},
          {"File", "stat!"},
          {"File", "lstat"},
          {"File", "lstat!"},
          {"File", "exists?"},
          {"File", "regular?"},
          {"File", "dir?"},
          {":file", "read_file_info"},
          {":file", "read_link_info"},
          {":filelib", "is_file"},
          {":filelib", "is_dir"},
          {":filelib", "is_regular"},
          {":filelib", "file_size"}
        ]

  @doc """
  Closures run by RPC

  A closure requires the same module version on the peer, so its local body and
  same-module callees can be checked here. Named targets and external funs run the
  peer's installed code; only the vetted runtime APIs above establish their wait
  behavior.
  """
  relation rpc_closure(call: instr_id, closure: func_id)

  rule rpc_closure(call, g) do
    rpc_target(call, {:fun})
    fun_handed(id: call, caller: f, callee: g)
    closure_def(f, g)
  end

  # What the closure runs: its module's functions it reaches, a process
  # it spawns included (louder, never quieter).
  instance rpc_fun = Forward[root: symbol], edge: same_module_edge, root: rpc_closure

  @doc """
  The RPC closure may wait if it reaches an unbounded receive, opaque call, or unvetted
  call outside its module. Calls with finite deadlines are bounded. Known limit:
  captured funs passed to Enum may appear only as Enum calls.
  """
  relation fun_waits(call: symbol)

  rule fun_waits(call) do
    rpc_fun.reaches(call, f)
    receive_start(caller: f, blocking: 1)
  end

  rule fun_waits(call) do
    rpc_fun.reaches(call, f)
    dynamic_call(caller: f, kind: kind)
    unseen_call(kind)
  end

  rule fun_waits(call) do
    rpc_fun.reaches(call, f)
    fun_ref(f, g)
    function_def(func: f, mod: own)
    not function_def(func: g, mod: own)
  end

  rule fun_waits(call) do
    rpc_fun.reaches(call, f)
    out_call(func: f, id: id)
    not answers_in_time(id)
  end

  @doc """
  Opaque dynamic-call kinds emitted for fun calls and apply. A call that runs what
  it is handed (`dispatch_call`) is not one: it is its classified call.
  """
  relation unseen_call(kind: dynamic_call_kind)

  facts unseen_call: [{"call_fun"}, {"apply"}]

  @doc """
  Outgoing calls to other modules, restricted to functions reached by an RPC closure or
  a server's handle_call/3.
  """
  relation asked_about(func: func_id), inline: true

  rule asked_about(f), do: rpc_fun.reaches(func: f)
  rule asked_about(f), do: answer_reach.reaches(func: f)

  relation out_call(func: func_id, id: instr_id, mod: module_name, fun: symbol, arity: number)

  rule out_call(func: f, id: id, mod: mod, fun: fun, arity: arity) do
    asked_about(f)
    remote_call(id: id, caller: f, mod: mod, func: fun, arity: arity)
    function_def(func: f, mod: own)
    mod != own
  end

  relation answers_in_time(id: instr_id)

  rule answers_in_time(id) do
    out_call(id: id, mod: mod, fun: fun)
    quick_api(mod, fun)
  end

  rule answers_in_time(id) do
    out_call(id: id, mod: mod, fun: fun)
    answers_from_os(mod, fun)
  end

  rule answers_in_time(id) do
    out_call(id: id, mod: mod, fun: fun, arity: n)
    self_bounded_api(mod, fun, n)
  end

  rule answers_in_time(id) do
    out_call(id: id, mod: mod)
    computes_only(mod)
  end

  # Treat logging and telemetry calls as side paths: their servers answer from their own
  # state without calling program-owned processes.
  rule answers_in_time(id) do
    out_call(id: id, mod: mod)
    side_api(mod)
  end

  rule answers_in_time(id) do
    out_call(id: id, mod: ":erlang", fun: fun)
    not erlang_waits(fun)
  end

  # The compiler uses this helper for x.field when x is not known to be a map. It reads
  # map fields; atom-based zero-arity calls are deprecated.
  rule answers_in_time(id) do
    out_call(id: id, mod: ":elixir_erl_pass", fun: "no_parens_remote", arity: 2)
  end

  rule answers_in_time(id) do
    out_call(func: f, id: id)
    sync_call_site(id: id, caller_func: f, timeout: {:ms, _})
  end

  rule answers_in_time(id) do
    out_call(func: f, id: id)
    rpc_call(id: id, func: f, timeout: {:ms, _})
  end

  @doc """
  Modules whose functions compute a value from their arguments, and the
  exceptions a `raise` builds.
  """
  relation computes_only(mod: module_name)

  facts computes_only: [
          {"Enum"},
          {"Map"},
          {"MapSet"},
          {"List"},
          {"Keyword"},
          {"Tuple"},
          {"String"},
          {"Integer"},
          {"Float"},
          {"Atom"},
          {"Base"},
          {"Bitwise"},
          {"Range"},
          {"Access"},
          {"URI"},
          {":lists"},
          {":maps"},
          {":sets"},
          {":ordsets"},
          {":orddict"},
          {":gb_trees"},
          {":gb_sets"},
          {":string"},
          {":binary"},
          {":unicode"},
          {":proplists"},
          {":math"},
          {":queue"},
          {"Exception"},
          {"ArgumentError"},
          {"RuntimeError"},
          {"KeyError"},
          {"ErlangError"}
        ]

  @doc """
  :erlang operations that may wait: hibernate, port operations, process suspension or
  collection, scheduler coordination, and dynamic apply. Treat other :erlang operations
  as immediate.
  """
  relation erlang_waits(fun: symbol)

  facts erlang_waits: [
          {"apply"},
          {"hibernate"},
          {"port_command"},
          {"port_call"},
          {"port_control"},
          {"suspend_process"},
          {"garbage_collect"},
          {"check_process_code"},
          {"system_flag"}
        ]

  @doc """
  RPC and global operations reached by init, including in awaited tasks, are reported
  by startup. Shared helpers reached by both init and runtime callbacks receive only
  the startup finding.
  """
  relation during_init(site: symbol)

  rule during_init(site), do: rpc_during_init(site: site)
  rule during_init(site), do: global_call_during_init(site: site)

  # ── RPC in GenServer callback ────────────────────────────────────

  @doc """
  A server's message handler makes a remote call itself: its process
  waits on another node, and every caller waits behind it.
  """
  relation rpc_in_callback(func: func_id, call: instr_id, variant: symbol)

  rule rpc_in_callback(func, call, variant) do
    makes_rpc(func, call, variant)
    handles_messages(func)
  end

  @doc """
  A handle_call, handle_cast, handle_info or handle_continue of a
  server (handler_function, `Argus.Rules.Clientlib.Callbacks`).
  """
  relation handles_messages(func: func_id), inline: true

  rule handles_messages(func), do: handler_function(func: func)

  # Report RPC-in-callback only for direct sites. Function-level transitive reach loses
  # dispatcher-clause selection and can attribute remote work to a local branch.
  # `rpc_without_timeout` still reports unbounded RPC sites.
  rule wait_found(
         func: func,
         site: {:at, call},
         kind: "rpc_in_callback",
         subject: variant,
         detail: "",
         nodes: ""
       ) do
    rpc_in_callback(func, call, variant)
  end

  # Global synchronization
  #
  # Use startup's lock criteria: unbounded retries on any node scope, or finite positive
  # retries involving other nodes. Finite local-only retries are exempt, and so is a
  # local-only :global.trans, whatever its retries.

  @doc "A :global lock outside init/1 retries indefinitely while another process holds it."
  relation unbounded_lock_wait(func: func_id, lock: instr_id)

  rule unbounded_lock_wait(func, lock) do
    takes_global_lock(func, lock)
    retries_until_locked(lock)
    not during_init(lock)
    not takes_turns(lock)
  end

  @doc """
  A :global.trans over this node alone: callers take turns at its function. The lock
  is released as the function returns or raises, and when its holder dies, so a waiter
  waits only while a live holder runs the function; no partition can hold it. Bounded
  retries would turn that wait into a spurious `:aborted`. A holder that never returns
  is the defect, reported where it waits (receive_in_callback, unbounded_wait) when
  that is visible. set_lock is not exempt: its lock is held until a del_lock the
  holder may never reach.
  """
  relation takes_turns(lock: instr_id)

  rule takes_turns(lock), do: global_operation(id: lock, operation: "trans", nodes: {:local})

  @doc """
  A :global lock outside init/1 uses finite retries, but each attempt may wait for a
  partitioned node to be declared down.
  """
  relation bounded_lock_wait(func: func_id, lock: instr_id)

  rule bounded_lock_wait(func, lock) do
    takes_global_lock(func, lock)
    gives_up_after_retries(lock)
    waits_on_other_nodes(lock)
    not during_init(lock)
  end

  @doc "A :global.set_lock or :global.trans call `func` makes."
  relation takes_global_lock(func: func_id, lock: instr_id), inline: true

  rule takes_global_lock(func, lock), do: global_operation(id: lock, func: func)

  # A global lock site with retry count and node scope. Cluster scope can stall on
  # partitions; local scope waits only on local holders. Builders deduplicate by
  # function, operation, retries, and nodes.
  rule wait_found(
         func: func,
         site: {:at, lock},
         kind: "global",
         subject: op,
         detail: retries,
         nodes: nodes
       ) do
    unbounded_lock_wait(func, lock)
    global_operation(id: lock, func: func, operation: op, retries: tries, nodes: scope)
    retries_text(tries, retries)
    nodes_text(scope, nodes)
  end

  rule wait_found(
         func: func,
         site: {:at, lock},
         kind: "global",
         subject: op,
         detail: retries,
         nodes: nodes
       ) do
    bounded_lock_wait(func, lock)
    global_operation(id: lock, func: func, operation: op, retries: tries, nodes: scope)
    retries_text(tries, retries)
    nodes_text(scope, nodes)
  end

  @doc """
  Peer calls catching :noproc but not peer shutdown

  A catch for `{:noproc, _}` may miss a peer stopping during the call. A handler that
  takes either stop the peer makes itself, `{:normal, _}` or `{{:shutdown, reason}, _}`,
  has thought of the peer stopping and is left alone (takes_peer_stop): one that names
  `{:normal, _}` alone still dies of a shutdown, and is not asked for the other. The
  shutdown uses `catch_inner_tag`; `catch_tuple_tag` for `{:shutdown, _}` covers only
  the bare shutdown reason, which is no stop of the peer's own. Unrestricted tuple or
  exit catches cover both.
  """
  relation partial_noproc_catch(
             func: func_id,
             site: instr_id,
             callee: func_id,
             call: instr_id,
             guard_end: span_end
           )

  output partial_noproc_catch

  @doc """
  The handler catches :noproc but not a peer stopping during the call. That stop can
  crash the caller.
  """
  relation uncaught_peer_stop(try: instr_id, func: func_id, callee: func_id)

  rule uncaught_peer_stop(try, func, callee) do
    calls_peer_in_try(try, func, callee)
    catches_noproc(try, func)
    not takes_peer_stop(try, func)
  end

  rule partial_noproc_catch(
         func: func,
         site: try,
         callee: callee,
         call: call,
         guard_end: guard_end
       ) do
    uncaught_peer_stop(try, func, callee)
    try_call(id: try, func: func, callee: callee, call: call, guard_end: guard_end)
  end

  @doc """
  The try at `try` in `func` guards a synchronous call to a peer
  (peer_call, `Argus.Rules.Clientlib.Calls`): GenServer.call, :gen_server.call,
  :gen_statem.call.
  """
  relation calls_peer_in_try(try: instr_id, func: func_id, callee: func_id)

  rule calls_peer_in_try(try, func, callee) do
    try_call(id: try, func: func, callee: callee)
    peer_call(callee)
  end

  @doc "A handler of the try takes the exit :noproc: the peer may not exist."
  relation catches_noproc(try: instr_id, func: func_id), inline: true

  rule catches_noproc(try, func) do
    catch_tag(id: try, func: func, class: "exit", tag: ":noproc")
  end

  @doc """
  The handler of the try at `id` takes an exit of a call whose peer
  stopped itself: `{:normal, _}` or `{{:shutdown, _}, _}`.
  """
  relation takes_peer_stop(id: instr_id, func: func_id)

  rule takes_peer_stop(id, f) do
    catch_tuple_tag(id: id, func: f, class: "exit", tag: {:tag, ":normal"})
  end

  rule takes_peer_stop(id, f) do
    catch_inner_tag(id: id, func: f, class: "exit", tag: ":shutdown")
  end

  rule takes_peer_stop(id, f), do: catches_any_tuple_exit(id, f)

  rule takes_peer_stop(id, f) do
    try_call(id: id, func: f)
    site_catches_class(id, f, "exit")
  end

  @doc """
  A catch matching every tuple exit reason also handles a peer stopping mid-call,
  including {:shutdown, {GenServer, :call, _}}.
  """
  relation catches_any_tuple_exit(id: instr_id, func: func_id), inline: true

  rule catches_any_tuple_exit(id, f) do
    catch_tuple_tag(id: id, func: f, class: "exit", tag: {:any})
  end

  # The least confidence, in thousandths, that a peer answers from inside
  # the node at which the prior lowers a wait on it. The question's
  # calibration (`Argus.Priors.Questions.PeerAnswers`) found no peer that
  # may not answer to score near it. `Argus.Rules.Analyses.Startup` holds
  # its waits to the same confidence, and states it too: a module reads
  # its own attributes alone.
  @local_answer_permille 800

  @doc """
  Optional prior for locally answered waits

  At confidence 0.8 or above, a peer classified as answering every call within the node
  lowers the severity of infinity and cast-call findings. Peers depending on external
  activity retain their severity. Targets resolve through module or registered name,
  at the most confident of their priors.
  """
  relation answers_at(target: symbol, permille: max(number))

  rule answers_at(m, p), do: prior_answers(kind: "server", subject: m, permille: p)

  rule answers_at(name, p) do
    named_process(m, name)
    prior_answers(kind: "server", subject: m, permille: p)
  end

  relation answering_peer(target: symbol, permille: number)

  rule answering_peer(t, p) do
    answers_at(t, p)
    p >= @local_answer_permille
  end

  relation answered_chain(from: module_name, to: module, kind: chain_kind)

  rule answered_chain(f, {:mod, t}, "cast") do
    chain_found(from: f, to: {:mod, t}, kind: "cast")
    answering_peer(target: t)
  end

  rule call_chain(
         from: f,
         to: t,
         kind: "cast",
         depth: d,
         inferred: i,
         caller_ms: c,
         downstream_ms: dm,
         peer: "local",
         permille: p,
         site: s
       ) do
    chain_found(
      from: f,
      to: {:mod, t},
      kind: "cast",
      depth: d,
      inferred: i,
      caller_ms: c,
      downstream_ms: dm,
      site: s
    )

    answering_peer(t, p)
  end

  rule call_chain(
         from: f,
         to: t,
         kind: k,
         depth: d,
         inferred: i,
         caller_ms: c,
         downstream_ms: dm,
         peer: "",
         permille: 0,
         site: s
       ) do
    chain_found(
      from: f,
      to: to,
      kind: k,
      depth: d,
      inferred: i,
      caller_ms: c,
      downstream_ms: dm,
      site: s
    )

    not answered_chain(f, to, k)
    module_text(to, t)
  end

  relation answered_wait(kind: symbol, subject: symbol)

  rule answered_wait("infinity", a) do
    wait_found(kind: "infinity", subject: a)
    answering_peer(target: a)
  end

  rule unbounded_wait(
         func: f,
         site: s,
         kind: "infinity",
         subject: a,
         detail: d,
         nodes: n,
         peer: "local",
         permille: p
       ) do
    wait_found(func: f, site: s, kind: "infinity", subject: a, detail: d, nodes: n)
    answering_peer(a, p)
  end

  rule unbounded_wait(
         func: f,
         site: s,
         kind: k,
         subject: a,
         detail: d,
         nodes: n,
         peer: "",
         permille: 0
       ) do
    wait_found(func: f, site: s, kind: k, subject: a, detail: d, nodes: n)
    not answered_wait(k, a)
  end
end
