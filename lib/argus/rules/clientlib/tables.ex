defmodule Argus.Rules.Clientlib.Tables do
  @moduledoc """
  Shared ETS table identities.
  `named`: registered atom name.
  `new`: unnamed allocation site, followed by points-to.
  `field`: unresolved parameter-map path within one module.
  `handed_in`: an external entry's forwarded table parameter.
  Equality requires the same kind and identity. Different kinds may alias at runtime
  but are not unified without evidence. Relations expose kind/ident columns; EtsTable
  packages them as a value.
  An operation may touch several tables, including fallback-expression arms. Literal
  names propagate through arguments (the values stage); stored atom names resolve only when tied to a
  known allocation. Points-to follows references through terms, state, closures, and
  spawned arguments. Field and external-parameter identities provide fallbacks;
  unresolved operations use may_touch_any_table.
  Requires imports.dl, otp.dl, and vocabulary.dl.
  """

  use Herbrand.Rules

  type EtsTable :: record(kind: symbol, ident: symbol)

  # ── Tables as objects ───────────────────────────────────────────────

  # ETS allocations are points-to objects seeded by processes.dl. var_table exposes
  # their destinations after staging.

  # ── Creation sites ──────────────────────────────────────────────────

  @doc """
  The names a site gives its table: spelled there, or arriving in the
  parameter the name operand is read from.
  """
  relation site_name(site: instr_id, name: symbol)

  rule site_name(n, name) do
    ets_new(id: n, name: name)
    name != "dynamic"
  end

  rule site_name(n, name) do
    ets_new(id: n, name: "dynamic")
    ets_table_path(id: n, source: "literal", root: name, path: "")
  end

  rule site_name(n, name) do
    ets_new(n, f, "dynamic")
    ets_table_path(id: n, source: "param", root: p, path: "")
    name_at_param(f, p, name)
  end

  @doc """
  An allocation may create a named table or a site-specific unnamed table. Unknown
  runtime options permit both possibilities.
  """
  relation site_table(site: instr_id, kind: symbol, ident: symbol)

  rule site_table(n, "named", name) do
    named_site(n)
    site_name(n, name)
  end

  rule site_table(n, "new", n) do
    ets_new(id: n)
    not named_site(n)
  end

  rule site_table(n, "named", name) do
    site_name(n, name)
    not named_site(n)
    not ets_options_known(n)
  end

  # ── Tables through parameters ───────────────────────────────────────

  @doc """
  Track table parameters used by operations or creation sites and parameters forwarding
  into them. Analyses can add further seeds.
  """
  relation table_param_needed(func: func_id, pos: symbol)

  rule table_param_needed(f, p) do
    ets_table_path(id: id, source: "param", root: p, path: "")
    ets_operation(id: id, func: f)
  end

  rule table_param_needed(f, p) do
    ets_table_path(id: id, source: "param", root: p, path: "")
    ets_new(id: id, func: f)
  end

  rule table_param_needed(f, to_string(p)) do
    ets_operation_param(id, p)
    ets_operation(id: id, func: f)
  end

  rule table_param_needed(c, to_string(m)) do
    table_param_needed(f, p)
    call_arg_forward(caller: c, callee: f, arg_pos: n, forward_pos: m)
    p = to_string(n)
  end

  @doc """
  A literal a caller passes the parameter, directly or through a chain of
  callers forwarding their own (the values stage's param_value).
  """
  relation name_at_param(func: func_id, pos: symbol, name: symbol)

  rule name_at_param(f, p, name) do
    table_param_needed(f, p)
    param_value(f, p, name)
  end

  @doc """
  Resolve the allocation whose reference reaches a parameter, directly from a caller's
  matching ets_tid_arg or through forwarding.
  """
  relation tid_at_param(func: func_id, pos: symbol, site: instr_id)

  rule tid_at_param(f, p, n) do
    table_param_needed(f, p)
    ets_tid_arg(caller: c, callee: f, arg_pos: k, name: name)
    p = to_string(k)
    ets_new(n, c, name)
  end

  rule tid_at_param(f, p, n) do
    table_param_needed(f, p)
    call_arg_forward(caller: c, callee: f, arg_pos: k, forward_pos: m)
    p = to_string(k)
    tid_at_param(c, m_text, n)
    m_text = to_string(m)
  end

  @doc """
  A visible caller supplies its own value to this parameter, directly or through a
  forwarding chain.
  """
  relation table_filled_in_view(func: func_id, pos: symbol)

  rule table_filled_in_view(f, p) do
    table_param_needed(f, p)
    call_arg(callee: f, arg_pos: n)
    p = to_string(n)
  end

  rule table_filled_in_view(f, p) do
    table_param_needed(f, p)
    ets_tid_arg(callee: f, arg_pos: n)
    p = to_string(n)
  end

  rule table_filled_in_view(f, p) do
    table_param_needed(f, p)
    call_arg_forward(caller: c, callee: f, arg_pos: n, forward_pos: m)
    p = to_string(n)
    table_filled_in_view(c, m_text)
    m_text = to_string(m)
  end

  @doc """
  An external caller supplies this parameter through library_face entry `way_in`, at
  `way_in_pos`, then wrappers forward it to `func`. Runtime callback state is excluded;
  see ways_in.dl.
  """
  relation param_from_outside(func: func_id, pos: symbol, way_in: func_id, way_in_pos: symbol)

  rule param_from_outside(func: f, pos: p, way_in: f, way_in_pos: p) do
    table_param_needed(f, p)
    library_face(f)
    not process_entry(func: f)
  end

  rule param_from_outside(func: f, pos: p, way_in: w, way_in_pos: q) do
    table_param_needed(f, p)
    call_arg_forward(caller: c, callee: f, arg_pos: n, forward_pos: m)
    p = to_string(n)
    param_from_outside(func: c, pos: m_text, way_in: w, way_in_pos: q)
    m_text = to_string(m)
  end

  @doc """
  Tables supplied through a parameter: propagated literal names, known allocation
  references, or an external handed-in table with no visible caller supplying it.
  Handed-in allocation options are unknown.
  """
  relation param_table(func: func_id, pos: symbol, kind: symbol, ident: symbol)

  rule param_table(func: f, pos: p, kind: "named", ident: name), do: name_at_param(f, p, name)

  rule param_table(func: f, pos: p, kind: k, ident: t) do
    tid_at_param(f, p, n)
    site_table(n, k, t)
  end

  rule param_table(func: f, pos: p, kind: "handed_in", ident: "param " <> q <> " of " <> w) do
    param_from_outside(func: f, pos: p, way_in: w, way_in_pos: q)
    not table_filled_in_view(f, p)
  end

  # ── Operations ──────────────────────────────────────────────────────

  relation known_table(id: instr_id, kind: symbol, ident: symbol)

  # A name spelled at the operation, alone or as one arm.
  rule known_table(id, "named", name) do
    ets_operation(id: id)
    ets_table_path(id: id, source: "literal", root: name, path: "")
  end

  # What the parameter holds.
  rule known_table(id, k, t) do
    ets_operation(id: id, func: f)
    ets_table_path(id: id, source: "param", root: p, path: "")
    param_table(func: f, pos: p, kind: k, ident: t)
  end

  rule known_table(id, k, t) do
    ets_operation(id: id, func: f)
    ets_operation_param(id, p)
    param_table(func: f, pos: p_text, kind: k, ident: t)
    p_text = to_string(p)
  end

  # Points-to table identities for an operand. Field-insensitive results of a selective stage are
  # supersets, so they cannot establish a specific table identity.
  rule known_table(id, k, t) do
    table_use(id: id, func: f, var_kind: sk, var: s)
    var_table(func: f, var_kind: sk, var: s, table: x)
    not approximated_table(x)
    table_allocation(id: n, table: x)
    site_table(n, k, t)
  end

  # A creation site is the table it makes.
  rule known_table(n, k, t), do: site_table(n, k, t)

  @doc "The tables operation (or creation site) `id` may touch."
  relation ets_table(id: instr_id, kind: symbol, ident: symbol)

  rule ets_table(id, k, t), do: known_table(id, k, t)

  relation has_known_table(id: instr_id)

  rule has_known_table(id), do: known_table(id: id)

  # Nothing better: the map field of a parameter it was read under.
  rule ets_table(id, "field", mod <> " " <> path) do
    ets_table_path(id: id, source: "param", path: path)
    path != ""
    ets_operation(id: id, func: f)
    not has_known_table(id)
    function_def(func: f, mod: mod)
  end

  # ── Where a table is made ───────────────────────────────────────────

  @doc """
  Possible :ets.new/2 allocation sites. Named and allocation-site tables use their own
  sites. Field tables use ets_operation's extracted table name as a fallback. Handed-in tables
  have no visible allocation.
  """
  relation table_made_at(kind: symbol, ident: symbol, site: instr_id)

  rule table_made_at(k, t, n), do: site_table(n, k, t)

  rule table_made_at("field", t, n) do
    ets_table(id, "field", t)
    ets_operation(id: id, table_ref: name)
    name != "dynamic"
    ets_new(id: n, name: name)
  end

  @doc """
  Tables without a visible allocation, including externally created named tables and
  handed-in references. Their privacy is unknown.
  """
  relation table_made_out_of_view(kind: symbol, ident: symbol)

  rule table_made_out_of_view("named", t) do
    ets_table(kind: "named", ident: t)
    not table_made_at(kind: "named", ident: t)
  end

  rule table_made_out_of_view("handed_in", t), do: ets_table(kind: "handed_in", ident: t)

  @doc """
  An unresolved operation, or one known only through a field/handed-in identity, may
  alias any table. Consumers choose the conservative direction: include all candidates
  when proving absence of interference, or none when requiring a definite shared
  identity.
  """
  relation may_touch_any_table(id: instr_id)

  rule may_touch_any_table(id) do
    ets_operation(id: id)
    not names_a_table(id)
  end

  @doc """
  The operation names a table: a named one, which is its name whoever
  makes it, or one a site in view makes.
  """
  relation names_a_table(id: instr_id)

  rule names_a_table(id), do: ets_table(id: id, kind: "named")

  rule names_a_table(id) do
    ets_table(id, k, t)
    table_made_at(kind: k, ident: t)
  end

  # ── Access ──────────────────────────────────────────────────────────

  @doc """
  A table some site makes :private, readable by its owner alone, or one
  only the process that made it can reach (kept_by_its_process).
  """
  relation table_private(kind: symbol, ident: symbol)

  rule table_private(k, t) do
    table_made_at(k, t, n)
    ets_option(n, "access", "private")
  end

  rule table_private(k, t), do: kept_by_its_process(k, t)

  @doc """
  A table another process can read: made somewhere the program shows,
  and not private.
  """
  relation table_readable_elsewhere(kind: symbol, ident: symbol)

  rule table_readable_elsewhere(k, t) do
    table_made_at(kind: k, ident: t)
    not table_private(k, t)
  end

  @doc """
  A table some site makes :public, which any process that reaches it can
  write: every process, unless only its maker reaches it.
  """
  relation table_public(kind: symbol, ident: symbol)

  rule table_public(k, t) do
    table_made_at(k, t, n)
    ets_option(n, "access", "public")
    not kept_by_its_process(k, t)
  end

  @doc """
  An unnamed table kept only in its creator's process dictionary, never passed or given
  away, has a separate instance per process. No other process holds its reference,
  regardless of table access options.
  """
  relation kept_by_its_process(kind: symbol, ident: instr_id)

  rule kept_by_its_process("new", n) do
    site_table(n, "new", n)
    table_allocation(id: n, table: x)
    kept_in_dictionary(x)
    not handed_to_another("new", n)
  end

  @doc "A table some :ets.give_away/3 hands to another process."
  relation handed_to_another(kind: symbol, ident: symbol)

  rule handed_to_another(k, t) do
    ets_operation(id: id, operation: "give_away")
    ets_table(id, k, t)
  end

  # ── Tables across calls ─────────────────────────────────────────────

  @doc """
  CheckThenAct table identities: names, allocation sites and handed-in tables survive
  all calls (global_identity); module fields survive calls within that module
  (module_identity). Ordinary CheckThenAct "field" keys do not cross calls.
  """
  relation table_source(kind: symbol, source: symbol)

  facts table_source: [
          {"named", "literal"},
          {"new", "new"},
          {"field", "module field"},
          {"handed_in", "handed_in"}
        ]
end
