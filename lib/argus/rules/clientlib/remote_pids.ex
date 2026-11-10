defmodule Argus.Rules.Clientlib.RemotePids do
  @moduledoc """
  Potentially remote pids used by local-only BIFs. `process_remote_var` identifies distributed
  lookups, groups, and conflict resolvers; `process_probe_var` identifies local-only operations
  without a node guard.
  Follow local values, returned results, and parameter/field summaries resolved at each
  caller. Anchor helper uses at the supplying call. Unbuilt terms such as server state,
  and pid lists passed to traversal helpers, are not followed. Requires imports.dl and
  behaviours.dl.
  """

  use Herbrand.Rules

  @doc """
  The call at `origin` may return a remote PID or pass one to a program function. `api`
  identifies the call; `kind` is lookup for registry/group results, or resolver for a
  name-conflict callback with holders on two nodes.
  """
  relation remote_origin(origin: symbol, api: symbol, kind: symbol)

  rule remote_origin(s, api, "resolver") do
    process_remote_var(id: s, api: api)
    (api = ":global.register_name/3") or (api = ":global.re_register_name/3")
  end

  rule remote_origin(s, api, "lookup") do
    process_remote_var(id: s, api: api)
    api != ":global.register_name/3"
    api != ":global.re_register_name/3"
  end

  @doc """
  syn's resolve_registry_conflict/4 receives {pid, meta, time} for holders of one name
  on two nodes. The callback itself is the origin.
  """
  relation syn_resolver(func: func_id)

  rule syn_resolver(f) do
    behaves_as(m, ":syn_event_handler")
    function_def(func: f, mod: m, name: "resolve_registry_conflict", arity: 4)
  end

  rule remote_origin(f, "syn resolve_registry_conflict/4", "resolver"), do: syn_resolver(f)

  @doc "`func`'s variable (var_kind, var) may be another node's pid, from `origin`."
  relation remote_value(func: func_id, var_kind: symbol, var: symbol, origin: symbol)

  rule remote_value(func: f, var_kind: "remote", var: s, origin: s) do
    process_remote_var(id: s, func: f)
  end

  # A parameter the runtime fills with one: a resolver's pids, the
  # element a fun is run on (call_arg_var's `resolver` and `element` rows).
  rule remote_value(func: g, var_kind: "param", var: k, origin: o) do
    call_arg_var(callee: g, arg_pos: k, via: via, var_kind: "remote", var: o)
    via != "call"
  end

  rule remote_value(func: f, var_kind: "load", var: l, origin: f) do
    syn_resolver(f)
    field_load(func: f, load: l, field: "{0}", var_kind: "param", var: "2")
  end

  rule remote_value(func: f, var_kind: "load", var: l, origin: f) do
    syn_resolver(f)
    field_load(func: f, load: l, field: "{0}", var_kind: "param", var: "3")
  end

  # A callee's result: what the callee returns.
  rule remote_value(func: f, var_kind: "result", var: c, origin: o) do
    call_result_var(c, f, g)
    returns_remote(g, o)
  end

  relation returns_remote(func: func_id, origin: symbol)

  rule returns_remote(g, o) do
    return_var(g, sk, s)
    remote_value(func: g, var_kind: sk, var: s, origin: o)
  end

  @doc """
  A probe of a function's parameter, or of a field of it, lifted to
  every caller that forwards its own parameter there.
  """
  relation probes_param(func: func_id, pos: symbol, site: instr_id)

  rule probes_param(g, k, id), do: process_probe_var(id: id, func: g, var_kind: "param", var: k)

  rule probes_param(f, j, id) do
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", var_kind: "param", var: j)
    probes_param(g, k, id)
  end

  relation probes_field(func: func_id, pos: symbol, field: symbol, site: instr_id)

  rule probes_field(func: g, pos: k, field: sel, site: id) do
    process_probe_var(id: id, func: g, var_kind: "load", var: l)
    field_load(func: g, load: l, field: sel, var_kind: "param", var: k)
  end

  rule probes_field(func: f, pos: j, field: sel, site: id) do
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", var_kind: "param", var: j)
    probes_field(func: g, pos: k, field: sel, site: id)
  end

  @doc """
  A possibly remote PID from origin reaches the probe at site, directly or through a
  helper. `anchor` identifies the direct probe or helper call.
  """
  relation remote_probe(func: func_id, anchor: instr_id, site: instr_id, origin: symbol)

  rule remote_probe(func: f, anchor: id, site: id, origin: o) do
    process_probe_var(id: id, func: f, var_kind: sk, var: s)
    remote_value(func: f, var_kind: sk, var: s, origin: o)
  end

  rule remote_probe(func: f, anchor: a, site: id, origin: o) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", var_kind: sk, var: s)
    probes_param(g, k, id)
    remote_value(func: f, var_kind: sk, var: s, origin: o)
  end

  rule remote_probe(func: f, anchor: a, site: id, origin: o) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", var_kind: "term", var: t)
    probes_field(func: g, pos: k, field: sel, site: id)
    field_store(func: f, term: t, field: sel, var_kind: sk, var: s)
    remote_value(func: f, var_kind: sk, var: s, origin: o)
  end
end
