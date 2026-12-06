defmodule Argus.Rules.Clientlib.Calls do
  @moduledoc """
  Process call and cast dependencies.
  Requires imports, behaviours, callbacks, staged_processes, and runs_elsewhere
  (included by `Argus.Rules.Clientlib.Otp`).
  Provides client API classification; direct and transitive
  sync/async dependencies; request tags and call sites; timeout-qualified dependencies;
  and module-level dependencies with witnesses. Seed `site_request_asked` for clause-sensitive
  `site_request` results.
  `Argus.Rules.Clientlib.ResolvedCalls` adds self-directed dependencies for consumers accepting
  value-flow inputs.
  """

  use Herbrand.Rules

  @doc """
  Wrapper target parameters

  A function handing its parameter to a call or cast as the target is a
  wrapper: the literal each caller spells into that parameter, through any
  chain of wrappers handing it on (the values stage's param_origin), is
  that caller's call or cast, anchored at its call into the chain.
  Resolving every caller's values inside the wrapper would mix their
  targets; the wrapper's own target stays dynamic.
  """
  relation wrapper_target_param(func: func_id, pos: number, kind: call_kind), private: true

  # The kinds of request a server is sent through its behaviour's API.
  type call_kind :: one_of("call", "cast")

  @doc "The kinds of request a server is sent through its behaviour's API."
  relation request_kind(kind: call_kind)

  facts request_kind: [{"call"}, {"cast"}]

  rule wrapper_target_param(w, k, kind) do
    process_call_var(func: w, api_kind: kind, source: {:param, k})
    request_kind(kind)
  end

  @doc """
  `func` spells the literal `target` at the call `site` into a wrapper's
  target parameter: a call ("call") or cast ("cast") of its own.
  """
  relation named_target_site(func: func_id, site: instr_id, kind: call_kind, target: module),
    private: true

  rule named_target_site(func: f, site: id, kind: kind, target: t) do
    wrapper_target_param(w, k, kind)
    param_origin(func: w, pos: k, caller: f, site: id, value: spelled)
    spelled_module(spelled, t)
  end

  relation named_target(func: func_id, kind: call_kind, target: module), private: true

  rule named_target(f, kind, t), do: named_target_site(func: f, kind: kind, target: t)

  # Resolved when stage inputs are computed (Herbrand M5).
  rule sync_call(f, t), derives_input: true, do: named_target(f, "call", t)

  # Resolved when stage inputs are computed (Herbrand M5).
  rule async_cast(f, t), derives_input: true, do: named_target(f, "cast", t)

  @doc """
  Client APIs

  An exported GenServer-module function making a direct or same-module reachable sync
  call may be a client API even with an unresolved target. The following table names
  synchronous peer-call APIs.
  """
  relation peer_call(callee: func_id)

  facts peer_call: [
          {{:mfa, "GenServer", "call", 2}},
          {{:mfa, "GenServer", "call", 3}},
          {{:mfa, ":gen_server", "call", 2}},
          {{:mfa, ":gen_server", "call", 3}},
          {{:mfa, ":gen_statem", "call", 2}},
          {{:mfa, ":gen_statem", "call", 3}},
          {{:mfa, "GenStateMachine", "call", 2}},
          {{:mfa, "GenStateMachine", "call", 3}}
        ]

  @doc "The one-way counterpart."
  relation peer_cast(callee: func_id)

  facts peer_cast: [
          {{:mfa, "GenServer", "cast", 2}},
          {{:mfa, ":gen_server", "cast", 2}},
          {{:mfa, ":gen_statem", "cast", 2}},
          {{:mfa, "GenStateMachine", "cast", 2}}
        ]

  relation genserver_sync_api(func: func_id, mod: module_name)

  rule genserver_sync_api(func, mod) do
    function_def(func: func, mod: mod, exported: 1)
    gen_server_like(mod)
    sync_call(caller_func: func)
    not calls_other_server(func, mod)
  end

  rule genserver_sync_api(func, mod) do
    function_def(func: func, mod: mod, exported: 1)
    gen_server_like(mod)
    reaches_sync_caller_in(func, mod)
  end

  relation genserver_async_api(func: func_id, mod: module_name), private: true

  rule genserver_async_api(func, mod) do
    function_def(func: func, mod: mod, exported: 1)
    gen_server_like(mod)
    async_cast(caller_func: func)
    not casts_other_server(func, mod)
  end

  @doc """
  A function calling another module's server is a proxy. Its callers depend on that
  server, not on the module containing the proxy.
  """
  relation calls_other_server(func: func_id, mod: module_name)

  rule calls_other_server(func, mod) do
    call_target(func, "call", p)
    server_process(p, other)
    function_def(func: func, mod: mod)
    other != {:mod, mod}
  end

  relation casts_other_server(func: func_id, mod: module_name), private: true

  rule casts_other_server(func, mod) do
    call_target(func, "cast", p)
    server_process(p, other)
    function_def(func: func, mod: mod)
    other != {:mod, mod}
  end

  @doc """
  Logging and telemetry boundaries

  Do not propagate application peer waits through logging/telemetry API entries. The
  visible machinery waits on its own servers; configured handlers are dispatched by
  runtime values and absent from this call graph. Propagating those internal waits
  would create spurious application chains and cycles.
  """
  relation side_api(mod: module_name)

  facts side_api: [{":logger"}, {":error_logger"}, {"Logger"}, {":telemetry"}]

  relation side_call(func: func_id, callee: func_id)

  rule side_call(f, g) do
    call_edge(f, g)
    function_def(func: g, mod: gm)
    side_api(gm)
    function_def(func: f, mod: fm)
    not side_api(fm)
  end

  @doc """
  Dependencies

  `sync_dependency(f, m)` is a direct wait on m or its client API; `reaches_sync_dependency` adds
  reachable waits. Dynamic and via-name strings do not identify server modules. Resolve
  them through points-to or message tags instead.
  """
  relation sync_dependency(func: func_id, mod: module)

  rule sync_dependency(f, m) do
    sync_call(f, m)
    resolved_target(m)
  end

  rule sync_dependency(f, {:mod, m}) do
    call_edge(f, g)
    not side_call(f, g)
    genserver_sync_api(g, m)
    function_def(func: f, mod: fm)
    fm != m
  end

  # Points-to resolves a pid-targeted call to m's server. Parameter-based helper calls
  # belong to the caller supplying the pid, not the shared helper.
  rule sync_dependency(f, m) do
    process_call(func: f, api_kind: "call", process: p)
    server_process(p, m)
  end

  @doc """
  The instruction creating a synchronous dependency on mod: GenServer.call or a call to
  mod's client API. Literal-target matching excludes dynamic and via targets.
  """
  relation sync_site(func: func_id, mod: module, id: instr_id)

  rule sync_site(f, m, id) do
    sync_call_site(id: id, caller_func: f, callee_mod: m)
    resolved_target(m)
  end

  rule sync_site(f, {:mod, m}, id) do
    genserver_sync_api(g, m)
    call_instr(f, g, id)
    not side_call(f, g)
    function_def(func: f, mod: fm)
    fm != m
  end

  rule sync_site(f, m, id) do
    process_call(func: f, anchor: id, api_kind: "call", process: p)
    server_process(p, m)
  end

  rule sync_site(f, m, id) do
    named_target_site(func: f, site: id, kind: "call", target: m)
    resolved_target(m)
  end

  @doc """
  f casts to m's process, as sync_dependency calls it (the same spelled
  targets, side paths and client APIs).
  """
  relation async_dependency(func: func_id, mod: module)

  rule async_dependency(f, m) do
    async_cast(f, m)
    resolved_target(m)
  end

  rule async_dependency(f, {:mod, m}) do
    call_edge(f, g)
    not side_call(f, g)
    genserver_async_api(g, m)
    function_def(func: f, mod: fm)
    fm != m
  end

  rule async_dependency(f, m) do
    process_call(func: f, api_kind: "cast", process: p)
    server_process(p, m)
  end

  @doc """
  A target that names no server module: the unknown target, the atom
  `:dynamic` written as one, and a registry a `via` tuple names. Every
  rule that reads a target as a module asks this. It is a test of the
  value alone, so it is inline: a rule that asks it, or its negation,
  reads the comparisons below and no relation.
  """
  relation unresolved_target(target: module), inline: true

  rule unresolved_target(t), do: t = {:dynamic}
  rule unresolved_target(t), do: t = {:via_registry, _}

  # The atom `:dynamic` written as a module, or a registry's name that came
  # as text (`spelled_module`): no module by its spelling. The name is
  # tested by a pattern and not stated, since a rule that wrote the name
  # out in a target would be making a module (`module_name` is sealed).
  rule unresolved_target(t) do
    t = {:mod, m}
    matches?(m, ":dynamic|via:.*")
  end

  @doc """
  A target that names a server module: every target `unresolved_target`
  does not hold. A rule that goes on to read the target as a module asks
  this where it would have asked the other's negation.
  """
  relation resolved_target(target: module), private: true, inline: true

  rule resolved_target(t) do
    t = {:mod, m}
    m != ":dynamic"
    not matches?(m, "via:.*")
  end

  @doc """
  Target inference from message tags

  Attribute an unresolved call when exactly one eligible server handles its tag.
  `callback_tag` over-approximates handlers, so extra matches create ambiguity and
  suppress attribution. Same-module cases are handled by `Argus.Rules.Clientlib.ResolvedCalls`.
  """
  relation tag_handler(mod: module_name, kind: symbol, tag: symbol)

  rule tag_handler(mod, "call", tag) do
    callback_tag(h, "handle_call", tag)
    handle_call_function(mod, h)
  end

  rule tag_handler(mod, "cast", tag) do
    callback_tag(h, "handle_cast", tag)
    handle_cast_function(mod, h)
  end

  @doc """
  Generic tags such as :get and :stop cannot identify a server, even if only one
  matching handler is visible.
  """
  relation generic_tag(tag: symbol), private: true

  facts generic_tag: [
          {":get"},
          {":put"},
          {":set"},
          {":stop"},
          {":start"},
          {":ping"},
          {":state"},
          {":status"},
          {":info"},
          {":sync"},
          {":flush"},
          {":reset"},
          {":refresh"},
          {":reload"},
          {":ok"}
        ]

  @doc """
  A tag some handle_info/2 also matches is a message shape shared by
  more than servers, so a handle_call matching it is weak evidence.
  """
  relation info_tag(tag: symbol), private: true

  rule info_tag(tag), do: callback_tag(callback: "handle_info", tag: tag)

  @doc """
  A static reference from the caller's module helps choose among servers handling the
  same tag. Read the staged call graph; analyses do not depend directly on remote_call.
  """
  relation module_refers(mod: module_name, other: module_name), private: true

  rule module_refers(mod, other) do
    call_edge(f, g)
    function_def(func: f, mod: mod)
    function_def(func: g, mod: other)
    mod != other
  end

  relation referred_handler(from_mod: module_name, kind: symbol, tag: symbol, mod: module_name),
    private: true

  rule referred_handler(from_mod: fm, kind: kind, tag: tag, mod: mod) do
    tag_handler(mod, kind, tag)
    module_refers(fm, mod)
  end

  @doc """
  Use tag inference only if points-to did not resolve this site. A concrete target
  overrides a conflicting tag guess and is not marked inferred.
  """
  relation tag_resolved_site(id: instr_id, func: func_id, kind: symbol, mod: module_name)

  relation pointsto_resolved(id: instr_id, func: func_id, kind: symbol), private: true

  rule pointsto_resolved(id, f, kind), do: call_site_target(id: id, func: f, api_kind: kind)

  relation tag_resolved_call(func: func_id, kind: symbol, mod: module_name)

  rule tag_resolved_call(func, kind, mod), do: tag_resolved_site(func: func, kind: kind, mod: mod)

  # By evidence: the caller's module refers to exactly one handler of the tag.
  rule tag_resolved_site(id: id, func: func, kind: kind, mod: mod) do
    call_tag(id: id, caller: func, kind: kind, tag: tag)
    function_def(func: func, mod: fm)
    referred_handler(from_mod: fm, kind: kind, tag: tag, mod: mod)
    count(referred_handler(from_mod: fm, kind: kind, tag: tag, mod: h)) == 1
    fm != mod
    not pointsto_resolved(id, func, kind)
  end

  # Infer the target from a sufficiently specific tag with exactly one handler in the
  # program.
  rule tag_resolved_site(id: id, func: func, kind: kind, mod: mod) do
    call_tag(id: id, caller: func, kind: kind, tag: tag)
    tag_handler(mod, kind, tag)
    count(tag_handler(h, kind, tag)) == 1
    not generic_tag(tag)
    not info_tag(tag)
    function_def(func: func, mod: fm)
    fm != mod
    not pointsto_resolved(id, func, kind)
  end

  @doc """
  The sync dependencies that exist only by tag attribution, propagated
  backwards like reaches_sync_dependency, so a consumer can mark an inferred
  edge for the reader.
  """
  relation tag_dependency(func: func_id, mod: module_name), private: true, inline: true

  rule tag_dependency(f, m), do: tag_attributed_call(func: f, mod: m)

  @doc """
  The sync call at `id` in `func` spells a target that names no module,
  and its message tag attributes it to `mod`. `timeout` is the call's.
  """
  relation tag_attributed_call(id: instr_id, func: func_id, mod: module_name, timeout: timeout)

  rule tag_attributed_call(id: id, func: f, mod: m, timeout: ms) do
    tag_resolved_site(id: id, func: f, kind: "call", mod: m)
    sync_call_site(id: id, caller_func: f, callee_mod: t, timeout: ms)
    unresolved_target(t)
  end

  relation reaches_tag_dependency(func: func_id, mod: module_name)

  rule reaches_tag_dependency(f, m), do: tag_dependency(f, m)

  rule reaches_tag_dependency(f, m) do
    call_edge(f, g)
    not runs_elsewhere(f, g)
    not side_call(f, g)
    reaches_tag_dependency(g, m)
  end

  rule reaches_tag_dependency(f, m) do
    awaits_task(func: f, runs: runs)
    reaches_tag_dependency(g, m)
    runs = {:function, g}
  end

  rule sync_dependency(f, {:mod, m}), do: tag_dependency(f, m)

  rule async_dependency(f, {:mod, m}) do
    tag_resolved_call(f, "cast", m)
    async_cast(f, t)
    unresolved_target(t)
  end

  relation reaches_sync_dependency(func: func_id, mod: module)

  # Propagate waits only across same-process calls, plus tasks the caller awaits.
  # Detached work retains its own dependency but does not block its starter. Traverse
  # backward from dependency holders, bounding results by functions × target modules
  # rather than full call-graph closure.
  rule reaches_sync_dependency(f, m), do: sync_dependency(f, m)

  rule reaches_sync_dependency(f, m) do
    call_edge(f, g)
    not runs_elsewhere(f, g)
    not side_call(f, g)
    reaches_sync_dependency(g, m)
  end

  rule reaches_sync_dependency(f, m) do
    awaits_task(func: f, runs: runs)
    reaches_sync_dependency(g, m)
    runs = {:function, g}
  end

  # Request tags
  #
  # Attach each wait's atom or tuple-head tag, using `any` when unknown. This supports
  # clause-specific call chains. `reaches_sync_request` covers the same dependencies as
  # `reaches_sync_dependency`.

  @doc "The tag of the sync call at `id`, `any()` when its message has none."
  relation sent_tag(id: instr_id, func: func_id, tag: clause_tag),
    private: true,
    prefer: [by: [:id, :func]]

  rule sent_tag(id, f, {:tag, tag}) do
    sync_call_site(id: id, caller_func: f)
    call_tag(id: id, caller: f, kind: "call", tag: tag)
  end

  rule sent_tag(id, f, {:any}), tier: 1, do: sync_call_site(id: id, caller_func: f)

  @doc """
  A direct wait with its request tag and site. Use an empty site for site-less wrapper
  edges. Dynamic/via targets require resolution; `Argus.Rules.Clientlib.ResolvedCalls` adds
  self-directed cases.
  """
  relation sync_request_at(func: func_id, site: where, mod: module, tag: clause_tag)

  rule sync_request_at(func: f, site: {:at, id}, mod: m, tag: tag) do
    sync_call_site(id: id, caller_func: f, callee_mod: m)
    resolved_target(m)
    sent_tag(id, f, tag)
  end

  # Use an empty site when facts identify the call but no local instruction or
  # literal-target wrapper anchors it.
  rule sync_request_at(func: f, site: {:nowhere}, mod: m, tag: {:any}) do
    sync_call(f, m)
    resolved_target(m)
    not sync_call_site(caller_func: f, callee_mod: m)
    not named_target_site(func: f, kind: "call", target: m)
  end

  # A literal target handed to a wrapper: at the call into it.
  rule sync_request_at(func: f, site: {:at, id}, mod: m, tag: {:any}) do
    named_target_site(func: f, site: id, kind: "call", target: m)
    resolved_target(m)
  end

  # A points-to-resolved call carries its message tag, or `any()` when no sync_call_site
  # tag is available.
  rule sync_request_at(func: f, site: {:at, anchor}, mod: m, tag: tag) do
    process_call(func: f, anchor: anchor, site: site, api_kind: "call", process: p)
    server_process(p, m)
    sent_tag(id: site, tag: tag)
  end

  rule sync_request_at(func: f, site: {:at, anchor}, mod: m, tag: {:any}) do
    process_call(func: f, anchor: anchor, site: site, api_kind: "call", process: p)
    server_process(p, m)
    not sync_call_site(id: site)
  end

  rule sync_request_at(func: f, site: {:at, id}, mod: {:mod, m}, tag: {:tag, tag}) do
    tag_attributed_call(id: id, func: f, mod: m)
    call_tag(id: id, caller: f, kind: "call", tag: tag)
  end

  @doc "The tag of the cast at `id`, `any()` when its message has none."
  relation cast_sent_tag(id: instr_id, func: func_id, tag: clause_tag),
    private: true,
    prefer: [by: [:id, :func]]

  rule cast_sent_tag(id, f, {:tag, tag}) do
    async_cast_site(id: id, caller_func: f)
    call_tag(id: id, caller: f, kind: "cast", tag: tag)
  end

  rule cast_sent_tag(id, f, {:any}), tier: 1, do: async_cast_site(id: id, caller_func: f)

  @doc """
  A cast's target and message tag at its own site. Use an empty site when func has no
  corresponding instruction. Client-API casts belong to the API function; dynamic and
  via-name targets need resolution.
  """
  relation async_request_at(func: func_id, site: where, mod: module, tag: clause_tag)

  rule async_request_at(func: f, site: {:at, id}, mod: m, tag: tag) do
    async_cast_site(id, f, m)
    resolved_target(m)
    cast_sent_tag(id, f, tag)
  end

  # Use an empty site for casts with no local instruction or literal-target wrapper, such
  # as gen_event notifications.
  rule async_request_at(func: f, site: {:nowhere}, mod: m, tag: {:any}) do
    async_cast(f, m)
    resolved_target(m)
    not async_cast_site(caller_func: f, callee_mod: m)
    not named_target_site(func: f, kind: "cast", target: m)
  end

  # A literal target handed to a wrapper: at the call into it.
  rule async_request_at(func: f, site: {:at, id}, mod: m, tag: {:any}) do
    named_target_site(func: f, site: id, kind: "cast", target: m)
    resolved_target(m)
  end

  # A cast points-to resolves: tagged as its site's message is, or `any()`
  # when the site is not one async_cast_site describes.
  rule async_request_at(func: f, site: {:at, anchor}, mod: m, tag: tag) do
    process_call(func: f, anchor: anchor, site: site, api_kind: "cast", process: p)
    server_process(p, m)
    cast_sent_tag(id: site, tag: tag)
  end

  rule async_request_at(func: f, site: {:at, anchor}, mod: m, tag: {:any}) do
    process_call(func: f, anchor: anchor, site: site, api_kind: "cast", process: p)
    server_process(p, m)
    not async_cast_site(id: site)
  end

  rule async_request_at(func: f, site: {:at, id}, mod: {:mod, m}, tag: {:tag, tag}) do
    tag_resolved_site(id: id, func: f, kind: "cast", mod: m)
    async_cast_site(id, f, t)
    unresolved_target(t)
    call_tag(id: id, caller: f, kind: "cast", tag: tag)
  end

  @doc """
  Request tags sent by a server's client API. Use `any()` when a call has no known tag or
  occurs in a callee.
  """
  relation api_request_tag(func: func_id, tag: clause_tag), private: true

  rule api_request_tag(g, {:tag, tag}) do
    genserver_sync_api(func: g)
    call_tag(caller: g, kind: "call", tag: tag)
  end

  rule api_request_tag(g, {:any}) do
    genserver_sync_api(func: g)
    sync_call_site(id: id, caller_func: g)
    not call_tag(id: id, caller: g, kind: "call")
  end

  rule api_request_tag(g, {:any}) do
    genserver_sync_api(func: g)
    not call_tag(caller: g, kind: "call")
  end

  relation sync_request_known(func: func_id, mod: module, tag: clause_tag), private: true

  rule sync_request_known(f, m, tag), do: sync_request_at(func: f, mod: m, tag: tag)

  rule sync_request_known(f, {:mod, m}, tag) do
    call_edge(f, g)
    not side_call(f, g)
    genserver_sync_api(g, m)
    function_def(func: f, mod: fm)
    fm != m
    api_request_tag(g, tag)
  end

  @doc """
  Give every sync_dependency a request classification. Unclassified dependencies default to
  `any()`.
  """
  relation sync_request(func: func_id, mod: module, tag: clause_tag),
    private: true,
    prefer: [by: [:func, :mod]]

  rule sync_request(f, m, tag), do: sync_request_known(f, m, tag)
  rule sync_request(f, m, {:any}), tier: 1, do: sync_dependency(f, m)

  relation reaches_sync_request(func: func_id, mod: module, tag: clause_tag)

  rule reaches_sync_request(f, m, tag), do: sync_request(f, m, tag)

  rule reaches_sync_request(f, m, tag) do
    call_edge(f, g)
    not runs_elsewhere(f, g)
    not side_call(f, g)
    reaches_sync_request(g, m, tag)
  end

  rule reaches_sync_request(f, m, tag) do
    awaits_task(func: f, runs: runs)
    reaches_sync_request(g, m, tag)
    runs = {:function, g}
  end

  # Clause-sensitive request sites
  #
  # Seed `site_request_asked(f)` to obtain calls in f leading to tagged waits. Literal first
  # arguments restrict callees to matching or unrestricted clauses; other entries use
  # full function reach. Empty sites represent edges without a call instruction,
  # including some fun or wrapper-target edges.
  #

  @doc """
  Every call from f to g passes a known literal atom first; emit each possible atom.
  Forwarded, computed, or tuple arguments normally prevent narrowing. Shared by request
  and global-lock walks. Compute independently of demand because those walks negate it.
  """
  relation literal_first(func: func_id, callee: func_id, value: symbol)

  rule literal_first(f, g, a) do
    call_arg(caller: f, callee: g, arg_pos: 0, value: a)
    erlang_atom(a)
    not call_arg(caller: f, callee: g, arg_pos: 0, value: "dynamic")
    not call_arg_forward(caller: f, callee: g, arg_pos: 0)
  end

  # Also narrow when every f-to-g call forwards f's first argument from a clause with a
  # known tag. The tag may identify an atom or tuple head. Any unrestricted clause or
  # different forwarding source prevents narrowing.
  rule literal_first(f, g, a) do
    call_arg_forward(caller: f, callee: g, arg_pos: 0, forward_pos: 0)
    not call_arg_forward_other(f, g)
    not call_arg(caller: f, callee: g, arg_pos: 0, value: "dynamic")
    not forwards_untagged(f, g)
    call_instr(f, g, id)
    clause_call(id, f, a)
    not clause_event(func: f, tag: a)
  end

  # A gen_statem event function's clause is told by its event's type and
  # content (clause_event); its first argument, the one forwarded, is the
  # type.
  rule literal_first(f, g, a) do
    call_arg_forward(caller: f, callee: g, arg_pos: 0, forward_pos: 0)
    not call_arg_forward_other(f, g)
    not call_arg(caller: f, callee: g, arg_pos: 0, value: "dynamic")
    not forwards_untagged(f, g)
    call_instr(f, g, id)
    clause_call(id, f, t)
    clause_event(func: f, tag: t, type: a)
  end

  rule literal_first(f, g, a) do
    call_arg_forward(caller: f, callee: g, arg_pos: 0, forward_pos: 0)
    not call_arg_forward_other(f, g)
    not call_arg(caller: f, callee: g, arg_pos: 0, value: "dynamic")
    not forwards_untagged(f, g)
    call_arg(caller: f, callee: g, arg_pos: 0, value: a)
    erlang_atom(a)
  end

  @doc """
  f's first argument at position 0 of a call to g is not f's first
  parameter.
  """
  relation call_arg_forward_other(func: func_id, callee: func_id), private: true

  rule call_arg_forward_other(f, g) do
    call_arg_forward(caller: f, callee: g, arg_pos: 0, forward_pos: k)
    k != 0
  end

  @doc """
  A call from f to g without a containing clause tagged by a literal atom first
  argument.
  """
  relation forwards_untagged(func: func_id, callee: func_id), private: true

  rule forwards_untagged(f, g) do
    call_arg_forward(caller: f, callee: g, arg_pos: 0, forward_pos: 0)
    call_instr(f, g, id)
    not clause_call(id: id, func: f)
  end

  rule forwards_untagged(f, g) do
    call_arg_forward(caller: f, callee: g, arg_pos: 0, forward_pos: 0)
    call_instr(f, g, id)
    clause_call(id, f, t)
    not erlang_atom(t)
  end

  @doc "literal_first, for the functions site_request is asked of."
  relation literal_entry(func: func_id, callee: func_id, value: symbol),
    private: true,
    demand: [:func]

  # `literal_entry` is asked for wherever `site_request` is.
  rule literal_entry_asked(func), do: site_request_asked(func)

  rule literal_entry(f, g, a) do
    literal_first(f, g, a)
  end

  rule site_request_asked(g) do
    site_request_asked(f)
    call_instr(func: f, callee: g)
    literal_entry(func: f, callee: g)
  end

  relation site_request(func: func_id, site: where, mod: module, tag: clause_tag),
    demand: [:func]

  rule site_request(func: f, site: site, mod: m, tag: tag) do
    sync_request_at(func: f, site: site, mod: m, tag: tag)
  end

  # A call f makes itself is on f's stack (runs_elsewhere holds only for
  # an edge f does not call).
  rule site_request(func: f, site: {:at, id}, mod: m, tag: tag) do
    call_instr(f, g, id)
    not side_call(f, g)
    not literal_entry(func: f, callee: g)
    reaches_sync_request(g, m, tag)
  end

  # A known first argument selects its literal clause, a gen_statem clause with that
  # event type, or a site every clause shares. Event content does not narrow the first
  # argument. Each asks `clause_at` itself, the tag as the text the argument is.
  rule site_request(func: f, site: {:at, id}, mod: m, tag: tag) do
    call_instr(f, g, id)
    not side_call(f, g)
    literal_entry(f, g, a)
    site_request(func: g, site: s, mod: m, tag: tag)
    clause_at(s, g, a)
  end

  rule site_request(func: f, site: {:at, id}, mod: m, tag: tag) do
    call_instr(f, g, id)
    not side_call(f, g)
    literal_entry(f, g, a)
    site_request(func: g, site: s, mod: m, tag: tag)
    clause_at(s, g, c)
    clause_event(func: g, tag: c, type: a)
  end

  rule site_request(func: f, site: {:at, id}, mod: m, tag: tag) do
    call_instr(f, g, id)
    not side_call(f, g)
    literal_entry(func: f, callee: g)
    site_request(func: g, site: s, mod: m, tag: tag)
    not clause_at(site: s, func: g)
  end

  rule site_request(func: f, site: {:at, id}, mod: {:mod, m}, tag: tag) do
    call_instr(f, g, id)
    not side_call(f, g)
    genserver_sync_api(g, m)
    function_def(func: f, mod: fm)
    fm != m
    api_request_tag(g, tag)
  end

  # A passed closure or fun reference uses its receiving call as the site (`fun_handed`).
  # A stored fun with no receiving call has no site. Only same-process execution
  # contributes to f's wait.
  rule site_request(func: f, site: {:at, id}, mod: m, tag: tag) do
    call_edge(f, g)
    not call_instr(func: f, callee: g)
    fun_handed(id: id, caller: f, callee: g)
    not runs_elsewhere(f, g)
    not side_call(f, g)
    reaches_sync_request(g, m, tag)
  end

  rule site_request(func: f, site: {:nowhere}, mod: m, tag: tag) do
    call_edge(f, g)
    not call_instr(func: f, callee: g)
    not fun_handed(caller: f, callee: g)
    not runs_elsewhere(f, g)
    not side_call(f, g)
    reaches_sync_request(g, m, tag)
  end

  # A task f awaits waits for f (awaits_task): its site is the start.
  rule site_request(func: f, site: {:at, id}, mod: m, tag: tag) do
    awaits_task(f, id, runs)
    reaches_sync_request(g, m, tag)
    runs = {:function, g}
  end

  rule site_request(func: f, site: {:nowhere}, mod: {:mod, m}, tag: tag) do
    call_edge(f, g)
    not call_instr(func: f, callee: g)
    not side_call(f, g)
    genserver_sync_api(g, m)
    function_def(func: f, mod: fm)
    fm != m
    api_request_tag(g, tag)
  end

  @doc """
  The first-argument tag the clause holding `site` serves: clause_call's,
  or `any()` for a call every clause shares, or a hop with no site.
  """
  relation site_clause(func: func_id, site: where, tag: clause_tag)

  rule site_clause(f, site, {:tag, tag}) do
    site_request(func: f, site: site)
    clause_at(site, f, tag)
  end

  # `site_clause` is derived inside `site_request`'s recursion, where no negation of
  # itself stratifies: the fallback negates `clause_at`, which lies below it.
  rule site_clause(f, site, {:any}) do
    site_request(func: f, site: site)
    not clause_at(site: site, func: f)
  end

  @doc "`clause_call`, by where its call is."
  relation clause_at(site: where, func: func_id, tag: symbol)

  rule clause_at({:at, id}, f, tag), do: clause_call(id, f, tag)

  @doc """
  Propagate async dependencies over the same process boundaries as sync dependencies,
  excluding detached work and side APIs. A detached task's cast is its own, not init's.
  """
  relation reaches_async_dependency(func: func_id, mod: module)

  rule reaches_async_dependency(f, m), do: async_dependency(f, m)

  rule reaches_async_dependency(f, m) do
    call_edge(f, g)
    not runs_elsewhere(f, g)
    not side_call(f, g)
    reaches_async_dependency(g, m)
  end

  @doc """
  The timeout a function's call waits on a server with. Preserve the waiting wrapper's
  timeout and pair points-to targets with that same call site.
  """
  relation sync_dependency_timeout(func: func_id, mod: module, timeout: timeout)

  # A spelled target, as sync_dependency's (a via or dynamic one names no module).
  rule sync_dependency_timeout(f, m, ms) do
    sync_call_timeout(f, m, ms)
    resolved_target(m)
  end

  # The timeout of the very call the tag attributes, not of any unresolved
  # call in the same function.
  rule sync_dependency_timeout(f, {:mod, m}, ms) do
    tag_attributed_call(func: f, mod: m, timeout: ms)
  end

  # A call points-to resolves, with its own timeout: the helper's
  # call when f hands the pid to one.
  rule sync_dependency_timeout(f, m, ms) do
    process_call(func: f, site: site, api_kind: "call", process: p)
    server_process(p, m)
    sync_call_site(id: site, timeout: ms)
  end

  rule sync_dependency_timeout(f, {:mod, m}, ms) do
    call_edge(f, g)
    not side_call(f, g)
    genserver_sync_api(g, m)
    sync_call_timeout(g, callee, ms)
    (callee = {:mod, m}) or (callee = {:dynamic})
    function_def(func: f, mod: fm)
    fm != m
  end

  relation reaches_sync_dependency_timeout(func: func_id, mod: module, timeout: timeout)

  rule reaches_sync_dependency_timeout(f, m, ms), do: sync_dependency_timeout(f, m, ms)

  # Attribute waits only to the executing process. Timeouts reached solely in detached
  # tasks, spawns or agents do not belong to f.
  rule reaches_sync_dependency_timeout(f, m, ms) do
    call_edge(f, g)
    not runs_elsewhere(f, g)
    not side_call(f, g)
    reaches_sync_dependency_timeout(g, m, ms)
  end

  # A task f awaits is not detached: f waits for what the task waits for, as
  # the three walks above hold. For as long as the task does only where the
  # await itself has no bound; an await with a timeout bounds f by its own,
  # which is no wait on `m` of `ms`, and is left out.
  rule reaches_sync_dependency_timeout(f, m, ms) do
    task_handled(func: f, site: wait, operation: op, process: p)
    task_wait(op)
    arg_term(id: wait, pos: 1, kind: "atom", value: ":infinity")
    process_start(process: p, kind: "spawn", runs: {:function, g})
    reaches_sync_dependency_timeout(g, m, ms)
  end

  @doc """
  Private process dependencies

  Every resolved call/cast to mod uses a private instance, none uses a supervised or
  registered shared instance, and no literal target names mod. Sibling restart rules
  exclude these dependencies because restarting a shared child does not replace the
  caller's private process.
  """
  relation private_dependency(func: func_id, mod: module)

  rule private_dependency(f, m) do
    call_target(f, kind, p)
    request_kind(kind)
    server_process(p, m)
    private_process(process: p)
    not shared_dependency(f, m)
  end

  relation shared_dependency(func: func_id, mod: module), private: true

  rule shared_dependency(f, m) do
    call_target(f, kind, p)
    request_kind(kind)
    server_process(p, m)
    not private_process(process: p)
  end

  rule shared_dependency(f, m), do: sync_call(f, m)
  rule shared_dependency(f, m), do: async_cast(f, m)

  @doc """
  A module that depends on `mod` through private instances alone: some
  function of it does, and none does otherwise.
  """
  relation private_module_dependency(from_mod: module_name, to_mod: module)

  rule private_module_dependency(a, b) do
    private_dependency(f, b)
    function_def(func: f, mod: a)
    not shared_module_dependency(a, b)
  end

  relation shared_module_dependency(from_mod: module_name, to_mod: module), private: true

  rule shared_module_dependency(a, b) do
    shared_dependency(f, b)
    function_def(func: f, mod: a)
  end

  # Module-level dependency

  @doc """
  A function defined in `from_mod` transitively reaches a function
  defined in `to_mod`; `witness` is the reaching function.
  """
  relation module_reaches(from_mod: module_name, to_mod: module_name, witness: func_id),
    private: true

  @doc "`func` reaches (through at least one call) some function of `mod`."
  relation reaches_module(func: func_id, mod: module_name), private: true

  @doc """
  Asked only of a module some supervisor starts (coupling's siblings,
  the one consumer of stateful_module_dependency), so only those are targets.
  """
  relation module_dependency_target(mod: module_name), private: true, inline: true

  rule module_dependency_target(m), do: child_subtree(mod: m)

  rule reaches_module(f, m) do
    call_edge(f, g)
    function_def(func: g, mod: m)
    module_dependency_target(m)
  end

  rule reaches_module(f, m) do
    call_edge(f, g)
    reaches_module(g, m)
  end

  rule module_reaches(from_mod, to_mod, caller) do
    function_def(func: caller, mod: from_mod)
    reaches_module(caller, to_mod)
    from_mod != to_mod
  end

  @doc """
  A transitive call reaches mod's synchronous client API. Exclude proxies whose calls
  resolve to another module's server (calls_other_server).
  """
  relation reaches_sync_caller_in(func: func_id, mod: module_name)

  rule reaches_sync_caller_in(f, m) do
    call_edge(f, g)
    function_def(func: g, mod: m)
    sync_call(caller_func: g)
    not calls_other_server(g, m)
  end

  rule reaches_sync_caller_in(f, m) do
    call_edge(f, g)
    reaches_sync_caller_in(g, m)
  end

  @doc "A function of from_mod waits on to_mod's process, somewhere below it."
  relation module_sync_dependency(from_mod: module_name, to_mod: module, witness: func_id)

  rule module_sync_dependency(from_mod, to_mod, f) do
    function_def(func: f, mod: from_mod)
    reaches_sync_dependency(f, to_mod)
    {:mod, from_mod} != to_mod
  end

  @doc """
  A module's sync or async process dependency, resolved or inferred from the target
  module's unresolved client API. `witness` identifies the caller function. Used for
  restart-policy coupling; stored relationships lost on restart are tracked separately
  in `Argus.Rules.Clientlib.RestartState`.
  """
  relation stateful_module_dependency(from_mod: module_name, to_mod: module, witness: func_id)

  rule stateful_module_dependency(from_mod, to_mod, f) do
    module_sync_dependency(from_mod, to_mod, f)
  end

  rule stateful_module_dependency(from_mod, to_mod, f) do
    function_def(func: f, mod: from_mod)
    reaches_async_dependency(f, to_mod)
    {:mod, from_mod} != to_mod
  end

  rule stateful_module_dependency(from_mod, {:mod, to_mod}, w) do
    module_reaches(from_mod, to_mod, w)
    module_client_call(to_mod)
  end

  @doc "Some function of `mod` makes a call or cast."
  relation module_client_call(mod: module_name), private: true

  rule module_client_call(m) do
    function_def(func: h, mod: m)
    sync_call(caller_func: h)
  end

  rule module_client_call(m) do
    function_def(func: h, mod: m)
    async_cast(caller_func: h)
  end
end
