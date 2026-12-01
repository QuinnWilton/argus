defmodule Argus.Rules.Clientlib.RemotePids do
  @moduledoc """
  Potentially remote pids used by local-only BIFs. `process_remote_var` identifies distributed
  lookups, groups, and conflict resolvers; `process_probe_var` identifies local-only operations
  without a node guard.
  Follow local values, returned results, and parameter/field summaries resolved at each
  caller. Anchor helper uses at the supplying call. Unbuilt terms such as server state,
  and pid lists passed to traversal helpers, are not followed. Requires
  `Argus.Rules.Clientlib.Imports` and `Argus.Rules.Clientlib.Behaviours`.
  """

  use Herbrand.Rules

  # The registrations that hand a conflict resolver the name's holders.
  include Argus.Rules.Clientlib.ProcessTables

  # Where a pid that may be another node's enters the program: the call that
  # may answer one or hand one to a function of the program, by its
  # instruction; or the syn resolver the runtime hands the two holders of a
  # name, the callback itself.
  type pid_origin :: answered_at(site: instr_id) | handed_to(func: func_id)

  @doc """
  The call at `origin` may return a remote PID or pass one to a program function, or
  the resolver `origin` is handed one. `giver` is the function called, or syn for its
  resolver; `kind` is lookup for registry/group results, or resolver for a
  name-conflict callback with holders on two nodes.
  """
  relation remote_origin(origin: pid_origin, giver: pid_giver, kind: symbol)

  rule remote_origin({:answered_at, s}, {:function, {:mfa, m, n, a}}, "resolver") do
    process_remote_var(id: s, api: {:mfa, m, n, a})
    resolver_registration_api(m, n, a)
  end

  rule remote_origin({:answered_at, s}, {:function, {:mfa, m, n, a}}, "lookup") do
    process_remote_var(id: s, api: {:mfa, m, n, a})
    not resolver_registration_api(m, n, a)
  end

  @doc """
  syn's resolve_registry_conflict/4 receives {pid, meta, time} for holders of one name
  on two nodes. The callback itself is the origin.
  """
  relation syn_resolver(func: func_id), private: true

  rule syn_resolver(f) do
    behaves_as(m, ":syn_event_handler")
    function_def(func: f, mod: m, name: "resolve_registry_conflict", arity: 4)
  end

  rule remote_origin({:handed_to, f}, {:syn_resolver}, "resolver"), do: syn_resolver(f)

  @doc "`func`'s variable `source` may be another node's pid, from `origin`."
  relation remote_value(func: func_id, source: source, origin: pid_origin), private: true

  rule remote_value(func: f, source: {:remote, s}, origin: {:answered_at, s}) do
    process_remote_var(id: s, func: f)
  end

  # A parameter the runtime fills with one: a resolver's pids, the
  # element a fun is run on (call_arg_var's `resolver` and `element` rows).
  rule remote_value(func: g, source: {:param, k}, origin: {:answered_at, o}) do
    call_arg_var(callee: g, arg_pos: k, via: via, source: {:remote, o})
    via != "call"
  end

  rule remote_value(func: f, source: {:load, l}, origin: {:handed_to, f}) do
    syn_resolver(f)
    field_load(func: f, load: l, field: "{0}", source: {:param, 2})
  end

  rule remote_value(func: f, source: {:load, l}, origin: {:handed_to, f}) do
    syn_resolver(f)
    field_load(func: f, load: l, field: "{0}", source: {:param, 3})
  end

  # A callee's result: what the callee returns.
  rule remote_value(func: f, source: {:result, c}, origin: o) do
    call_result_var(c, f, g)
    returns_remote(g, o)
  end

  relation returns_remote(func: func_id, origin: pid_origin), private: true

  rule returns_remote(g, o) do
    return_var(g, s)
    remote_value(func: g, source: s, origin: o)
  end

  @doc """
  A probe of a function's parameter, or of a field of it, lifted to
  every caller that forwards its own parameter there.
  """
  relation probes_param(func: func_id, pos: number, site: instr_id), private: true

  rule probes_param(g, k, id), do: process_probe_var(id: id, func: g, source: {:param, k})

  rule probes_param(f, j, id) do
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", source: {:param, j})
    probes_param(g, k, id)
  end

  relation probes_field(func: func_id, pos: number, field: symbol, site: instr_id), private: true

  rule probes_field(func: g, pos: k, field: sel, site: id) do
    process_probe_var(id: id, func: g, source: {:load, l})
    field_load(func: g, load: l, field: sel, source: {:param, k})
  end

  rule probes_field(func: f, pos: j, field: sel, site: id) do
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", source: {:param, j})
    probes_field(func: g, pos: k, field: sel, site: id)
  end

  @doc """
  A possibly remote PID from origin reaches the probe at site, directly or through a
  helper. `anchor` identifies the direct probe or helper call.
  """
  relation remote_probe(func: func_id, anchor: instr_id, site: instr_id, origin: pid_origin)

  rule remote_probe(func: f, anchor: id, site: id, origin: o) do
    process_probe_var(id: id, func: f, source: s)
    remote_value(func: f, source: s, origin: o)
  end

  rule remote_probe(func: f, anchor: a, site: id, origin: o) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", source: s)
    probes_param(g, k, id)
    remote_value(func: f, source: s, origin: o)
  end

  rule remote_probe(func: f, anchor: a, site: id, origin: o) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", source: {:term, t})
    probes_field(func: g, pos: k, field: sel, site: id)
    field_store(func: f, term: t, field: sel, source: s)
    remote_value(func: f, source: s, origin: o)
  end
end
