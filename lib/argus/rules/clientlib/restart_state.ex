defmodule Argus.Rules.Clientlib.RestartState do
  @moduledoc """
  State lost when a peer restarts. A once-phase request may create a relationship the
  caller does not re-establish after the keeper restarts. Per-use calls and repeated
  name resolution do not retain that relationship.
  `holds_in(a, b, site_func, tag, how, store)` links a's startup request to storage in
  b: ETS table, monitor/link, changed callback state, process dictionary, or unknown
  external code (`handed`). `store` identifies the keeping operation.
  Follow the entered call/cast clause and same-module, same-process helpers. Unknown
  tags admit every clause; unknown external code may retain the request.
  Not tracked: info sends, gen_statem requests, detached startup work, direct writes
  into the peer's tables, keeper reconstruction from durable storage, or independent
  re-registration schedules. A re-registration on news of the keeper's restart is
  `Argus.Rules.Analyses.Coupling`'s (recovers_registrations).
  Requires `Argus.Rules.Clientlib.Otp` and `Argus.Rules.Clientlib.EffectModel`; includes
  `Argus.Rules.Clientlib.Runs` for once-phase classification.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Runs

  # The two kinds of request a handler answers.
  type handler_kind :: one_of("call", "cast")

  @doc """
  A call or cast from a's once code to b, with the site's request tag or `any`. Pair
  target and tag through `Argus.Rules.Clientlib.Calls`. Exclude requests to a's own process.
  """
  relation once_request(a: symbol, b: module, kind: handler_kind, tag: symbol, func: func_id)

  rule once_request(a: a, b: b, kind: "call", tag: tag, func: g) do
    once_code(a, g)
    sync_request_at(func: g, mod: b, tag: tag)
    {:mod, a} != b
  end

  rule once_request(a: a, b: b, kind: "cast", tag: tag, func: g) do
    once_code(a, g)
    async_request_at(func: g, mod: b, tag: tag)
    {:mod, a} != b
  end

  # For an unresolved client-wrapper target, attribute the request to b when b's own
  # handler accepts that site's tag. Proxies using only another server's tag remain
  # unresolved. This handles call and cast sites without including
  # Argus.Rules.Clientlib.ResolvedCalls.
  rule once_request(a: a, b: {:mod, b}, kind: "call", tag: tag, func: g) do
    once_code(a, g)
    sync_call_site(id: id, caller_func: g, callee_mod: t)
    unresolved_target(t)
    call_tag(id: id, caller: g, kind: "call", tag: tag)
    function_def(func: g, mod: b)
    handle_call_function(b, h)
    callback_tag(h, "handle_call", tag)
    a != b
  end

  rule once_request(a: a, b: {:mod, b}, kind: "cast", tag: tag, func: g) do
    once_code(a, g)
    async_cast_site(id, g, t)
    unresolved_target(t)
    call_tag(id: id, caller: g, kind: "cast", tag: tag)
    function_def(func: g, mod: b)
    handle_cast_function(b, h)
    callback_tag(h, "handle_cast", tag)
    a != b
  end

  # A call or cast made at a once-phase handler site, including startup continuations,
  # startup-message clauses, and closed state gates. The whole handler may repeat, so
  # classify the site rather than the function.
  rule once_request(a: a, b: b, kind: "call", tag: tag, func: h) do
    once_phase_site(a, h, id)
    child_subtree(mod: a)
    sync_request_at(func: h, site: {:at, id}, mod: b, tag: tag)
    {:mod, a} != b
  end

  rule once_request(a: a, b: b, kind: "cast", tag: tag, func: h) do
    once_phase_site(a, h, id)
    child_subtree(mod: a)
    async_request_at(func: h, site: {:at, id}, mod: b, tag: tag)
    {:mod, a} != b
  end

  # ── What b's handler keeps ───────────────────────────────────────────

  @doc "A handler a request of `kind` enters."
  relation request_handler(mod: module_name, kind: handler_kind, handler: func_id), private: true

  rule request_handler(m, "call", h) do
    handle_call_function(m, h)
    once_request(b: {:mod, m}, kind: "call")
  end

  rule request_handler(m, "cast", h) do
    handle_cast_function(m, h)
    once_request(b: {:mod, m}, kind: "cast")
  end

  @doc "An instruction of f that keeps something in f's process."
  relation keeps_site(site: instr_id, func: func_id, how: symbol), private: true

  rule keeps_site(x, f, "table"), do: ets_operation(id: x, func: f, kind: "write")
  rule keeps_site(x, f, "monitor"), do: process_signal_var(id: x, func: f, signal: "monitor")
  rule keeps_site(x, f, "monitor"), do: process_signal_var(id: x, func: f, signal: "link")
  rule keeps_site(x, f, "monitor"), do: monitor_call(id: x, func: f)

  rule keeps_site(x, f, "dictionary") do
    impure_call(id: x, caller: f, category: "process_dict", mode: "write")
  end

  rule keeps_site(x, f, "handed") do
    unknown_call(id: x, caller: f, api: api)
    not function_def(func: api)
    not structural_call(api)
  end

  # What a handler's call enters: the helpers of the handler's module, on
  # its stack.
  instance handler_reach = Forward[root: symbol], edge: same_module_own_stack_edge

  rule handler_reach.root(c, g) do
    request_handler(handler: h)
    call_instr(h, g, c)
  end

  @doc """
  `kept(b, h, tag, how, store)`: the clause of b's handler h for `tag`
  (`any()` for what every clause shares) keeps something.
  """
  relation kept(
             mod: module_name,
             handler: func_id,
             tag: clause_tag,
             how: symbol,
             store: code_place
           )

  rule kept(mod: b, handler: h, tag: {:tag, tag}, how: how, store: {:at, x}) do
    request_handler(mod: b, handler: h)
    keeps_site(x, h, how)
    clause_call(x, h, tag)
  end

  rule kept(mod: b, handler: h, tag: {:any}, how: how, store: {:at, x}) do
    request_handler(mod: b, handler: h)
    keeps_site(x, h, how)
    not clause_call(id: x, func: h)
  end

  rule kept(mod: b, handler: h, tag: {:tag, tag}, how: how, store: {:at, x}) do
    request_handler(mod: b, handler: h)
    call_instr(func: h, id: c)
    clause_call(c, h, tag)
    handler_reach.reaches(c, g)
    keeps_site(x, g, how)
  end

  rule kept(mod: b, handler: h, tag: {:any}, how: how, store: {:at, x}) do
    request_handler(mod: b, handler: h)
    call_instr(func: h, id: c)
    not clause_call(id: c, func: h)
    handler_reach.reaches(c, g)
    keeps_site(x, g, how)
  end

  # Returned handler state by clause, including state returned through helpers. A
  # helper's return facts apply to all its clauses.
  rule kept(mod: b, handler: h, tag: tag, how: "state", store: {:function, h}) do
    request_handler(mod: b, handler: h)
    returned_update(func: h, key: k, value: v, tag: tag)
    not initial_field(b, k, v)
  end

  rule kept(mod: b, handler: h, tag: {:tag, tag}, how: "state", store: {:function, g}) do
    request_handler(mod: b, handler: h)
    call_instr(h, g, c)
    returns_call(h, g)
    clause_call(c, h, tag)
    function_def(func: g, mod: b)
    returned_update(func: g, key: k, value: v)
    not initial_field(b, k, v)
  end

  rule kept(mod: b, handler: h, tag: {:any}, how: "state", store: {:function, g}) do
    request_handler(mod: b, handler: h)
    call_instr(h, g, c)
    returns_call(h, g)
    not clause_call(id: c, func: h)
    function_def(func: g, mod: b)
    returned_update(func: g, key: k, value: v)
    not initial_field(b, k, v)
  end

  @doc """
  Initial values of fields in b's state. Resetting a field to its init/1 value loses no
  additional state on restart. `*` represents a whole state without fields, such as a
  counter initialized to 0.
  """
  relation initial_field(mod: module_name, key: symbol, value: symbol), private: true

  rule initial_field(b, k, v) do
    init_function(b, i)
    returned_update(func: i, key: k, value: v)
    v != "dynamic"
  end

  @doc "── A holds something in b ──────────────────────────────────────────"
  relation holds_in(
             a: symbol,
             b: module_name,
             func: func_id,
             tag: symbol,
             how: symbol,
             store: code_place
           )

  rule holds_in(a: a, b: b, func: g, tag: tag, how: how, store: x) do
    once_request(a: a, b: {:mod, b}, kind: kind, tag: tag, func: g)
    request_handler(b, kind, h)
    kept(mod: b, handler: h, tag: ctag, how: how, store: x)
    (ctag = {:tag, tag}) or (ctag = {:any})
  end

  rule holds_in(a: a, b: b, func: g, tag: "any", how: how, store: x) do
    once_request(a: a, b: {:mod, b}, kind: kind, tag: "any", func: g)
    request_handler(b, kind, h)
    kept(mod: b, handler: h, how: how, store: x)
  end
end
