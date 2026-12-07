defmodule Argus.Rules.Analyses.Mailbox.Replies do
  @moduledoc """
  Requests and replies that cannot complete

  `reply_defect`: an unhandled self-directed call/cast tag, a deferred reply losing
  `from`, or an unreplied statem call. Self-directed here means the module's server,
  not necessarily the calling process.
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Mailbox.Shared

  relation reply_defect(mod: module_name, func: func_id, site: where, kind: symbol, tag: symbol)
  output reply_defect

  # ══ A message the module sends itself and cannot handle ═════════════
  #
  # The tag a call or cast sends is staged by stage 0 (`call_tag`).

  @doc """
  The module calls or casts its own server with a tag no handler clause accepts, and no
  catch-all exists. The request crashes the server.
  """
  relation unhandled_own_request(request: instr_id, kind: symbol, tag: symbol), private: true

  rule unhandled_own_request(request, kind, tag) do
    sends_own_server(request, kind, tag)
    request_enters(request, kind, handler)
    not has_clause_for(handler, kind, tag)
    not takes_any(handler, kind)
    not open_to_request(handler, kind, request)
  end

  rule reply_defect(
         mod: mod,
         func: sender,
         site: {:nowhere},
         kind: "unhandled_" <> kind,
         tag: tag
       ) do
    unhandled_own_request(request, kind, tag)
    call_tag(id: request, caller: sender, kind: kind, tag: tag)
    function_def(func: sender, mod: mod)
  end

  @doc """
  The call or cast at `request` sends `tag` to its module's own server
  (to_own_server, below).
  """
  relation sends_own_server(request: instr_id, kind: symbol, tag: symbol), private: true

  rule sends_own_server(request, kind, tag) do
    call_tag(id: request, kind: kind, tag: tag)
    to_own_server(id: request)
  end

  @doc """
  A request of `kind` from `request` enters `handler`: the sender's
  module's handle_call/3 for a call, its handle_cast/2 for a cast.
  """
  relation request_enters(request: instr_id, kind: symbol, handler: func_id), private: true

  rule request_enters(request, kind, h) do
    call_tag(id: request, caller: sender, kind: kind)
    function_def(func: sender, mod: mod)
    kind_callback(kind, callback)
    handler(mod, callback, h)
  end

  @doc "Some clause of the handler compares the tag (callback_tag)."
  relation has_clause_for(handler: func_id, kind: symbol, tag: symbol), private: true

  rule has_clause_for(h, kind, tag) do
    kind_callback(kind, callback)
    callback_tag(h, callback, tag)
  end

  @doc "The handler has a catch-all (callback_total)."
  relation takes_any(handler: func_id, kind: symbol), private: true

  rule takes_any(h, kind) do
    kind_callback(kind, callback)
    callback_total(h, callback)
  end

  @doc """
  A clause of the handler takes the request by its shape alone
  (callback_open): tm_mercury's `handle_call(cmd, _, s) when
  is_atom(cmd)` runs every atom the API sends as a command. An open
  `any` clause takes a bare atom and no tuple: its type test may be
  is_atom, and a tuple open clause says so (`tuple`). That `any` is
  also a clause testing is_binary, which takes no atom, errs quiet. A
  tuple open clause takes a tuple of the arity it tests, or of any.
  """
  relation open_to_request(handler: func_id, kind: symbol, request: instr_id), private: true

  rule open_to_request(h, kind, request) do
    call_tag(id: request, kind: kind)
    call_tag_arity(request, 0)
    kind_callback(kind, callback)
    callback_open(func: h, callback: callback, shape: "any")
  end

  rule open_to_request(h, kind, request) do
    call_tag(id: request, kind: kind)
    call_tag_arity(request, n)
    n > 0
    kind_callback(kind, callback)
    callback_open(func: h, callback: callback, shape: "tuple", arity: {:arity, n})
  end

  rule open_to_request(h, kind, request) do
    call_tag(id: request, kind: kind)
    call_tag_arity(request, n)
    n > 0
    kind_callback(kind, callback)
    callback_open(func: h, callback: callback, shape: "tuple", arity: {:any_arity})
  end

  relation handler(mod: module_name, callback: server_handler, func: func_id), private: true

  rule handler(mod, "handle_call", func), do: handle_call_function(mod, func)
  rule handler(mod, "handle_cast", func), do: handle_cast_function(mod, func)

  @doc """
  A site targets its module's own server when points-to resolves it there (a target
  only the selective stage's field-insensitive pass resolves, when the site reaches no other
  process), or when the target is unresolved and neither a literal name nor message
  tag identifies another server. Classify each site independently; unrelated calls in the same function do not
  change its target.
  """
  relation to_own_server(mod: module_name, id: instr_id), private: true

  rule to_own_server(mod, id) do
    call_tag(id: id, caller: f, kind: kind)
    function_def(func: f, mod: mod)
    call_site_target(id: id, func: f, api_kind: kind, process: p)
    not approximated_process(p)
    server_process(p, {:mod, mod})
  end

  rule to_own_server(mod, id) do
    call_tag(id: id, caller: f, kind: kind)
    function_def(func: f, mod: mod)
    call_site_target(id: id, func: f, api_kind: kind, process: p)
    approximated_process(p)
    server_process(p, {:mod, mod})
    not targets_elsewhere(id, mod)
  end

  @doc """
  The call or cast at `id` may reach a process that is not one of `mod`'s
  servers.
  """
  relation targets_elsewhere(id: instr_id, mod: module_name), private: true

  rule targets_elsewhere(id, mod) do
    call_tag(id: id, caller: f, kind: kind)
    function_def(func: f, mod: mod)
    call_site_target(id: id, func: f, api_kind: kind, process: q)
    not server_process(q, {:mod, mod})
  end

  rule to_own_server(mod, id) do
    call_tag(id: id, caller: f, kind: kind)
    function_def(func: f, mod: mod)
    not call_site_target(id: id, func: f, api_kind: kind)
    not names_other_server(id)
    not tag_elsewhere(id)
  end

  @doc "A name `mod` registers a process under, as a call's target spells it."
  relation registered_as(mod: module_name, name: module), private: true

  rule registered_as(mod, {:mod, name}) do
    named_process(mod, spelled)
    module_named(spelled, name)
  end

  @doc """
  The literal target names another server, rather than a name registered by the
  caller's own module.
  """
  relation names_other_server(id: instr_id), private: true

  rule names_other_server(id) do
    call_tag(id: id, caller: f, kind: "call")
    sync_call_site(id: id, caller_func: f, callee_mod: callee)
    function_def(func: f, mod: mod)
    callee != {:mod, mod}
    callee != {:dynamic}
    not registered_as(mod, callee)
  end

  # A cast spells its target as a call does: another module's name, or
  # a registry's key, which no module's own name is.
  rule names_other_server(id) do
    call_tag(id: id, caller: f, kind: "cast")
    async_cast_site(id: id, caller_func: f, callee_mod: callee)
    function_def(func: f, mod: mod)
    callee != {:mod, mod}
    callee != {:dynamic}
    not registered_as(mod, callee)
  end

  rule names_other_server(id) do
    call_tag(id: id, caller: f, kind: kind)
    process_call_var(id: id, func: f, api_kind: kind, source: s)
    (s = {:name, n}) or (s = {:literal, n})
    function_def(func: f, mod: mod)
    n != mod
    not named_process(mod, n)
  end

  relation tag_elsewhere(id: instr_id), private: true

  rule tag_elsewhere(id) do
    call_tag(id: id, caller: f, kind: kind, tag: tag)
    tag_handler(other, kind, tag)
    function_def(func: f, mod: mod)
    other != mod
  end

  # ══ A reply that can never be sent ══════════════════════════════════
  #
  # A handle_call/3 that defers its reply (`defers_reply`,
  # Argus.Rules.Clientlib.Replies) has promised the caller one.

  # callback_drops_from identifies a {:noreply, _} return reachable without reading from.
  # That execution has discarded the reply address and cannot reply later.

  @doc """
  A handle_call/3 defers its reply at a return some execution reaches
  without ever reading `from`: nothing can send that reply, and the
  caller waits.
  """
  relation unsendable_reply(func: func_id, return: instr_id), private: true

  rule unsendable_reply(func, return) do
    defers_reply(func: func, id: return)
    callback_drops_from(return, func)
  end

  rule reply_defect(mod: mod, func: func, site: {:at, return}, kind: "dropped_from", tag: "") do
    unsendable_reply(func, return)
    defers_reply(mod, func, return)
  end

  # Not modeled: a stored reply address that is never used. `from` may escape through
  # calls, sends, closures, or ETS to code that replies later. Reporting its absence
  # would require escape analysis beyond `defers_reply`.

  # Missing statem replies
  #
  # Find call clauses whose returns neither reply, postpone, nor retain from. The default
  # infinity call timeout can leave callers waiting indefinitely. A state whose every
  # enter call stops the machine handles no call.
  rule reply_defect(mod: mod, func: func, site: {:at, site}, kind: "statem_unreplied", tag: tag) do
    statem_call_unreplied(mod: mod, func: func, site: site, tag: tag)
    not statem_enter_stops(mod, func)
    not headed_untested(func, tag)
  end

  # A clause that tests nothing of the call (the tag `_`) has no instruction of its own,
  # and its function's line is another clause's. Where the debug information spells its
  # head, the tag carries it after the `_`, for the finding to name the clause and the
  # source to be searched for it.
  rule reply_defect(
         mod: mod,
         func: func,
         site: {:at, site},
         kind: "statem_unreplied",
         tag: "_ " <> head
       ) do
    statem_call_unreplied(mod: mod, func: func, site: site, tag: "_")
    not statem_enter_stops(mod, func)
    untested_clause(func, head)
  end

  relation headed_untested(func: func_id, tag: symbol), private: true

  rule headed_untested(func, "_"), do: untested_clause(func: func)
end
