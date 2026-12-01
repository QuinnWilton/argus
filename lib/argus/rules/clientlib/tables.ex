defmodule Argus.Rules.Clientlib.Tables do
  @moduledoc """
  Shared ETS table identities, as values of the type `table_ident`.
  `named(name)`: registered atom name.
  `new(site)`: unnamed allocation site, followed by points-to.
  `read_from(mod, path)`: unresolved parameter-map path within one module.
  `handed_in(pos, way_in)`: an external entry's forwarded table parameter.
  `slice(site, field)` is the races' own: one of the tables a site makes per element.
  Two operations are on one table when their identities are equal. Different
  constructors may alias at runtime but are not unified without evidence.
  An operation may touch several tables, including fallback-expression arms. Literal
  names propagate through arguments (the values stage); stored atom names resolve only when tied to a
  known allocation. Points-to follows references through terms, state, closures, and
  spawned arguments. Field and external-parameter identities provide fallbacks;
  unresolved operations use may_touch_any_table.
  Requires `Argus.Rules.Clientlib.Imports`, `Argus.Rules.Clientlib.Otp`, and
  `Argus.Rules.Clientlib.Vocabulary`.
  """

  use Herbrand.Rules

  # ── Tables as objects ───────────────────────────────────────────────

  # ETS allocations are points-to objects seeded by Argus.Rules.Clientlib.Processes. var_table
  # exposes their destinations after staging.

  # ── Creation sites ──────────────────────────────────────────────────

  @doc """
  The names a site gives its table: spelled there, or arriving in the
  parameter the name operand is read from.
  """
  relation site_name(site: instr_id, name: symbol), private: true

  rule site_name(n, name) do
    ets_new(id: n, name: name)
    name != "dynamic"
  end

  rule site_name(n, name) do
    ets_new(id: n, name: "dynamic")
    ets_table_path(id: n, root: {:literal, name}, path: "")
  end

  rule site_name(n, name) do
    ets_new(n, f, "dynamic")
    ets_table_path(id: n, root: {:param, p}, path: "")
    name_at_param(f, p, name)
  end

  @doc """
  An allocation may create a named table or a site-specific unnamed table. Unknown
  runtime options permit both possibilities.
  """
  relation site_table(site: instr_id, table: table_ident)

  rule site_table(n, {:named, name}) do
    named_site(n)
    site_name(n, name)
  end

  rule site_table(n, {:new, n}) do
    ets_new(id: n)
    not named_site(n)
  end

  rule site_table(n, {:named, name}) do
    site_name(n, name)
    not named_site(n)
    not ets_options_known(n)
  end

  # ── Tables through parameters ───────────────────────────────────────

  # Track table parameters used by operations or creation sites and parameters forwarding
  # into them. Analyses can add further seeds.
  #

  rule tid_at_param_asked(f, p) do
    ets_table_path(id: id, root: {:param, p}, path: "")
    ets_operation(id: id, func: f)
  end

  rule tid_at_param_asked(f, p) do
    ets_table_path(id: id, root: {:param, p}, path: "")
    ets_new(id: id, func: f)
  end

  rule tid_at_param_asked(f, p) do
    ets_operation_param(id, p)
    ets_operation(id: id, func: f)
  end

  rule tid_at_param_asked(c, m) do
    tid_at_param_asked(f, n)
    call_arg_forward(caller: c, callee: f, arg_pos: n, forward_pos: m)
  end

  @doc """
  A literal a caller passes the parameter, directly or through a chain of
  callers forwarding their own (the values stage's param_value).
  """
  relation name_at_param(func: func_id, pos: number, name: symbol), private: true

  # The values stage spells a position in digits.
  rule name_at_param(f, p, name) do
    tid_at_param_asked(f, p)
    param_value(f, p_text, name)
    p_text = to_string(p)
  end

  @doc """
  Resolve the allocation whose reference reaches a parameter, directly from a caller's
  matching ets_tid_arg or through forwarding.
  """
  relation tid_at_param(func: func_id, pos: number, site: instr_id),
    private: true,
    demand: [:func, :pos]

  rule tid_at_param(f, p, n) do
    ets_tid_arg(caller: c, callee: f, arg_pos: p, name: name)
    ets_new(n, c, name)
  end

  rule tid_at_param(f, p, n) do
    call_arg_forward(caller: c, callee: f, arg_pos: p, forward_pos: m)
    tid_at_param(c, m, n)
  end

  @doc """
  A visible caller supplies its own value to this parameter, directly or through a
  forwarding chain.
  """
  relation table_filled_in_view(func: func_id, pos: number), private: true, demand: [:func, :pos]

  # `table_filled_in_view` is asked for wherever `tid_at_param` is.
  rule table_filled_in_view_asked(func, pos), do: tid_at_param_asked(func, pos)

  rule table_filled_in_view(f, p) do
    call_arg(callee: f, arg_pos: p)
  end

  rule table_filled_in_view(f, p) do
    ets_tid_arg(callee: f, arg_pos: p)
  end

  rule table_filled_in_view(f, p) do
    call_arg_forward(caller: c, callee: f, arg_pos: p, forward_pos: m)
    table_filled_in_view(c, m)
  end

  @doc """
  An external caller supplies this parameter through library_face entry `way_in`, at
  `way_in_pos`, then wrappers forward it to `func`. Runtime callback state is excluded;
  see `Argus.Rules.Clientlib.WaysIn`.
  """
  relation param_from_outside(func: func_id, pos: number, way_in: func_id, way_in_pos: number),
    private: true,
    demand: [:func, :pos]

  # `param_from_outside` is asked for wherever `tid_at_param` is.
  rule param_from_outside_asked(func, pos), do: tid_at_param_asked(func, pos)

  rule param_from_outside(func: f, pos: p, way_in: f, way_in_pos: p) do
    library_face(f)
    not process_entry(func: f)
  end

  rule param_from_outside(func: f, pos: p, way_in: w, way_in_pos: q) do
    call_arg_forward(caller: c, callee: f, arg_pos: p, forward_pos: m)
    param_from_outside(func: c, pos: m, way_in: w, way_in_pos: q)
  end

  @doc """
  Tables supplied through a parameter: propagated literal names, known allocation
  references, or an external handed-in table with no visible caller supplying it.
  Handed-in allocation options are unknown.
  """
  relation param_table(func: func_id, pos: number, table: table_ident)

  rule param_table(f, p, {:named, name}), do: name_at_param(f, p, name)

  rule param_table(f, p, t) do
    tid_at_param(f, p, n)
    site_table(n, t)
  end

  rule param_table(f, p, {:handed_in, q, w}) do
    param_from_outside(func: f, pos: p, way_in: w, way_in_pos: q)
    not table_filled_in_view(f, p)
  end

  # ── Operations ──────────────────────────────────────────────────────

  relation known_table(id: instr_id, table: table_ident), private: true

  # A name spelled at the operation, alone or as one arm.
  rule known_table(id, {:named, name}) do
    ets_operation(id: id)
    ets_table_path(id: id, root: {:literal, name}, path: "")
  end

  # What the parameter holds.
  rule known_table(id, t) do
    ets_operation(id: id, func: f)
    ets_table_path(id: id, root: {:param, p}, path: "")
    param_table(f, p, t)
  end

  rule known_table(id, t) do
    ets_operation(id: id, func: f)
    ets_operation_param(id, p)
    param_table(f, p, t)
  end

  # Points-to table identities for an operand. Field-insensitive results of a selective stage are
  # supersets, so they cannot establish a specific table identity.
  rule known_table(id, t) do
    table_use(id: id, func: f, source: s)
    var_table(func: f, source: s, table: x)
    not approximated_table(x)
    table_allocation(id: n, table: x)
    site_table(n, t)
  end

  # A creation site is the table it makes.
  rule known_table(n, t), do: site_table(n, t)

  @doc "The tables operation (or creation site) `id` may touch."
  relation ets_table(id: instr_id, table: table_ident), prefer: [by: [:id]]

  rule ets_table(id, t), do: known_table(id, t)

  # Nothing better: the map field of a parameter it was read under.
  rule ets_table(id, {:read_from, mod, path}), tier: 1 do
    ets_table_path(id: id, root: {:param, _}, path: path)
    path != ""
    ets_operation(id: id, func: f)
    function_def(func: f, mod: mod)
  end

  # ── Where a table is made ───────────────────────────────────────────

  @doc """
  Possible :ets.new/2 allocation sites. Named and allocation-site tables use their own
  sites. Field tables use ets_operation's extracted table name as a fallback. Handed-in tables
  have no visible allocation.
  """
  relation table_made_at(table: table_ident, site: instr_id)

  rule table_made_at(t, n), do: site_table(n, t)

  rule table_made_at(t, n) do
    ets_table(id, t)
    t = {:read_from, _, _}
    ets_operation(id: id, table_ref: name)
    name != "dynamic"
    ets_new(id: n, name: name)
  end

  @doc """
  Tables without a visible allocation, including externally created named tables and
  handed-in references. Their privacy is unknown.
  """
  relation table_made_out_of_view(table: table_ident)

  rule table_made_out_of_view(t) do
    ets_table(table: t)
    t = {:named, _}
    not table_made_at(table: t)
  end

  rule table_made_out_of_view(t) do
    ets_table(table: t)
    t = {:handed_in, _, _}
  end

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
  relation names_a_table(id: instr_id), private: true

  rule names_a_table(id), do: ets_table(id, {:named, _})

  rule names_a_table(id) do
    ets_table(id, t)
    table_made_at(table: t)
  end

  # ── Access ──────────────────────────────────────────────────────────

  @doc """
  A table some site makes :private, readable by its owner alone, or one
  only the process that made it can reach (kept_by_its_process).
  """
  relation table_private(table: table_ident), private: true

  rule table_private(t) do
    table_made_at(t, n)
    ets_option(n, "access", "private")
  end

  rule table_private(t), do: kept_by_its_process(t)

  @doc """
  A table another process can read: made somewhere the program shows,
  and not private.
  """
  relation table_readable_elsewhere(table: table_ident)

  rule table_readable_elsewhere(t) do
    table_made_at(table: t)
    not table_private(t)
  end

  @doc """
  A table some site makes :public, which any process that reaches it can
  write: every process, unless only its maker reaches it.
  """
  relation table_public(table: table_ident)

  rule table_public(t) do
    table_made_at(t, n)
    ets_option(n, "access", "public")
    not kept_by_its_process(t)
  end

  @doc """
  An unnamed table kept only in its creator's process dictionary, never passed or given
  away, has a separate instance per process. No other process holds its reference,
  regardless of table access options.
  """
  relation kept_by_its_process(table: table_ident)

  rule kept_by_its_process({:new, n}) do
    site_table(n, {:new, n})
    table_allocation(id: n, table: x)
    kept_in_dictionary(x)
    not handed_to_another({:new, n})
  end

  @doc "A table some :ets.give_away/3 hands to another process."
  relation handed_to_another(table: table_ident), private: true

  rule handed_to_another(t) do
    ets_operation(id: id, operation: "give_away")
    ets_table(id, t)
  end

  # ── Tables across calls ─────────────────────────────────────────────

  @doc """
  A table as a check-then-act's resource (`CheckThenAct`), which carries an `ident`: a
  named table is its name, a literal, so that a parameter a caller fills with the name
  meets it; any other is the `ets_table` it is. Names, allocation sites and handed-in
  tables survive all calls and module fields survive calls within that module (the
  component's `crosses_calls` and `crosses_module_calls`).
  """
  relation table_resource(table: table_ident, resource: ident), inline: true

  rule table_resource(t, {:literal, name}), do: t = {:named, name}

  rule table_resource(t, {:ets_table, t}) do
    (t = {:new, _}) or (t = {:slice, _, _}) or (t = {:read_from, _, _}) or
      (t = {:handed_in, _, _})
  end
end
