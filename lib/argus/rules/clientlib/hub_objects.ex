defmodule Argus.Rules.Clientlib.HubObjects do
  @moduledoc """
  The selective points-to fallback. When the full stage exceeds its budget,
  `Argus.Rules.PointsToSelective` enables this field-insensitive pass. Context-insensitive
  parameters can otherwise merge large heaps.
  Only in selective mode, classify an object as a hub when a large share of the
  program's variables, and many of them, hold it (`hub_object`). Resolve hub objects
  field-insensitively and the rest field-sensitively, using field-insensitive targets
  for messages and replies involving hub processes. Field-insensitive rows
  over-approximate the full stage's.
  The full stage's budget, not an object's spread, triggers the fallback. In full mode
  these rules produce no rows; in field-insensitive mode (`Argus.Rules.PointsToFieldInsensitive`),
  which runs when even the selective stage exceeds its budget, every object is a hub.
  Included by `Argus.Rules.Clientlib.PointsToStage`, with `Argus.Rules.Clientlib.Processes`.
  """

  use Herbrand.Rules

  # Which of the stage's programs this is (points_to_mode, a fact each of
  # them states of itself) decides two things here. Each is a condition
  # named for what it decides, so that a rule's guard says why it is
  # guarded, and written into the rules that read it.

  @doc """
  The stage runs the field-insensitive pass: it is the selective program
  or the field-insensitive one. The full program derives no row of the
  pass.
  """
  relation runs_field_insensitive_pass(), inline: true

  rule runs_field_insensitive_pass() do
    points_to_mode(mode)
    mode != "full"
  end

  @doc """
  The stage resolves every object with the field-insensitive pass, hub or
  not: it is the field-insensitive program.
  """
  relation every_object_a_hub(), inline: true

  rule every_object_a_hub(), do: points_to_mode("field_insensitive")

  # Where an object sits in a variable's value: Top is the value itself, Under is one
  # field, Below is deeper under that field, and Deep has an unknown path. Fields retain
  # term shape, but individual terms are merged per variable. Stores move objects down;
  # loads move them up or retain Deep. Uses accept Top or Deep.
  type ShapedField :: record(field: symbol, kind: symbol, tag: symbol, arity: number)
  type reach_tag :: one_of("top", "deep", "under", "below")
  type Reach :: record(tag: reach_tag, at: ShapedField)

  relation object(object: object)

  rule object(p) do
    runs_field_insensitive_pass()
    process(p)
  end

  rule object(t) do
    runs_field_insensitive_pass()
    table_allocation(table: t)
  end

  relation field_insensitive_points_to(
             func: func_id,
             source: source,
             reach: Reach,
             object: object
           )

  relation field_insensitive_entry(func: func_id, pos: number, reach: Reach, object: object),
    private: true

  relation field_insensitive_return(func: func_id, reach: Reach, object: object), private: true
  relation field_insensitive_return_all(func: func_id, reach: Reach, object: object)
  relation field_insensitive_named_pid(name: symbol, process: object), private: true

  relation field_insensitive_call_site_target(
             id: instr_id,
             func: func_id,
             api_kind: symbol,
             process: object
           )

  relation field_insensitive_term_shape(
             term: object,
             kind: allocation_shape,
             tag: symbol,
             arity: number
           ),
           private: true

  rule field_insensitive_term_shape(term: o, kind: kind, tag: tag, arity: ar) do
    runs_field_insensitive_pass()
    term_allocation(term: o, shape: kind, tag: tag, arity: ar)
  end

  relation reach_top(reach: Reach)
  relation reach_top_tag(tag: reach_tag), private: true

  facts reach_top_tag: [{"top"}, {"deep"}]

  rule reach_top({t, {"", "", "", 0}}) do
    reach_top_tag(t)
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:process, p},
         reach: {"top", {"", "", "", 0}},
         object: p
       ) do
    runs_field_insensitive_pass()
    process_start(func: f, process: p)
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:self},
         reach: {"top", {"", "", "", 0}},
         object: p
       ) do
    runs_field_insensitive_pass()
    self_pid(f, p)
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:table, t},
         reach: {"top", {"", "", "", 0}},
         object: t
       ) do
    runs_field_insensitive_pass()
    table_allocation(func: f, table: t)
  end

  rule field_insensitive_points_to(
         func: f,
         source: s,
         reach: {"top", {"", "", "", 0}},
         object: p
       ) do
    reads_name(f, s, n)
    field_insensitive_named_pid(n, p)
  end

  rule field_insensitive_points_to(func: f, source: {:dictionary, k}, reach: r, object: x) do
    dictionary_read(func: f, key: k, putter: g, source: s)
    field_insensitive_points_to(func: g, source: s, reach: r, object: x)
  end

  # A store: one field further down.
  rule field_insensitive_points_to(
         func: f,
         source: {:term, o},
         reach: {"under", {sel, kind, tag, ar}},
         object: x
       ) do
    field_store(func: f, term: o, field: sel, source: s)

    field_insensitive_points_to(
      func: f,
      source: s,
      reach: {"top", {"", "", "", 0}},
      object: x
    )

    field_insensitive_term_shape(term: o, kind: kind, tag: tag, arity: ar)
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:term, o},
         reach: {"below", {sel, kind, tag, ar}},
         object: x
       ) do
    field_store(func: f, term: o, field: sel, source: s)
    field_insensitive_points_to(func: f, source: s, reach: r, object: x)
    r != {"top", {"", "", "", 0}}
    field_insensitive_term_shape(term: o, kind: kind, tag: tag, arity: ar)
  end

  @doc """
  The field an object sits under or below, with the tag and field as columns of their
  own: a negation reads columns, not a value taken apart from a tuple. Only for the
  variables an update copies (field_insensitive_update_base): over every variable it
  would copy all of field_insensitive_points_to, of which the updates read a
  fraction.
  """
  relation field_insensitive_field(
             func: func_id,
             source: source,
             tag: reach_tag,
             field: symbol,
             object: object
           ),
           private: true

  rule field_insensitive_field(func: f, source: s, tag: t, field: sel, object: x) do
    field_insensitive_update_base(f, s)

    field_insensitive_points_to(
      func: f,
      source: s,
      reach: {t, {sel, _, _, _}},
      object: x
    )
  end

  relation field_insensitive_update_base(func: func_id, source: source), private: true

  rule field_insensitive_update_base(f, s) do
    runs_field_insensitive_pass()
    term_update_base(func: f, source: s)
  end

  # An update keeps the fields it does not set, as fields of its own shape.
  rule field_insensitive_points_to(
         func: f,
         source: {:term, o},
         reach: {"under", {sel, kind, tag, ar}},
         object: x
       ) do
    term_update_base(func: f, term: o, source: bs)
    field_insensitive_field(func: f, source: bs, tag: "under", field: sel, object: x)
    not term_update_overwrites(o, sel)
    field_insensitive_term_shape(term: o, kind: kind, tag: tag, arity: ar)
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:term, o},
         reach: {"below", {sel, kind, tag, ar}},
         object: x
       ) do
    term_update_base(func: f, term: o, source: bs)
    field_insensitive_field(func: f, source: bs, tag: "below", field: sel, object: x)
    not term_update_overwrites(o, sel)
    field_insensitive_term_shape(term: o, kind: kind, tag: tag, arity: ar)
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:term, o},
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    term_update_base(func: f, term: o, source: bs)

    field_insensitive_points_to(
      func: f,
      source: bs,
      reach: {"deep", {"", "", "", 0}},
      object: x
    )
  end

  # A load: the field, or a map's field under a key not known.
  rule field_insensitive_points_to(
         func: f,
         source: {:load, l},
         reach: {"top", {"", "", "", 0}},
         object: x
       ) do
    field_load(func: f, load: l, field: sel, source: bs)

    field_insensitive_points_to(
      func: f,
      source: bs,
      reach: {"under", {sel, _, _, _}},
      object: x
    )
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:load, l},
         reach: {"top", {"", "", "", 0}},
         object: x
       ) do
    field_load(func: f, load: l, source: bs)

    field_insensitive_points_to(
      func: f,
      source: bs,
      reach: {"under", {"*", "map", _, _}},
      object: x
    )
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:load, l},
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_load(func: f, load: l, field: sel, source: bs)

    field_insensitive_points_to(
      func: f,
      source: bs,
      reach: {"below", {sel, _, _, _}},
      object: x
    )
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:load, l},
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_load(func: f, load: l, source: bs)

    field_insensitive_points_to(
      func: f,
      source: bs,
      reach: {"below", {"*", "map", _, _}},
      object: x
    )
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:load, l},
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_load(func: f, load: l, source: bs)

    field_insensitive_points_to(
      func: f,
      source: bs,
      reach: {"deep", {"", "", "", 0}},
      object: x
    )
  end

  # An element read of a map is a pair of it (`{:pair, map}`, Argus.Rules.Clientlib.Processes): an
  # object under or below one of the map's fields is under or below the pair's
  # value, one under a key not a literal (`@key`) under its key.
  rule field_insensitive_points_to(
         func: f,
         source: {:load, l},
         reach: {reach_1_tag, {"{1}", "tuple", "@pair", 2}},
         object: x
       ) do
    field_load(func: f, load: l, field: "[]", source: bs)

    field_insensitive_points_to(
      func: f,
      source: bs,
      reach: {reach_1_tag, {reach_1_at_sel, "map", _, _}},
      object: x
    )

    (reach_1_tag = "under") or (reach_1_tag = "below")
    reach_1_at_sel != "@key"
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:load, l},
         reach: {reach_1_tag, {"{0}", "tuple", "@pair", 2}},
         object: x
       ) do
    field_load(func: f, load: l, field: "[]", source: bs)

    field_insensitive_points_to(
      func: f,
      source: bs,
      reach: {reach_1_tag, {"@key", "map", _, _}},
      object: x
    )

    (reach_1_tag = "under") or (reach_1_tag = "below")
  end

  # Separate call parameters from entry arguments and fresh returns. Forwarded parameters
  # retain each call's argument. Factory values are renamed through direct or forwarded
  # factory returns, conservatively covering the full stage's results.
  rule field_insensitive_points_to(func: g, source: {:param, k}, reach: r, object: x) do
    field_insensitive_entry(func: g, pos: k, reach: r, object: x)
  end

  rule field_insensitive_points_to(func: g, source: {:param, k}, reach: r, object: x) do
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", source: s)
    field_insensitive_points_to(func: f, source: s, reach: r, object: x)
  end

  rule field_insensitive_entry(func: g, pos: k, reach: r, object: x) do
    call_arg_var(caller: f, callee: g, arg_pos: k, via: via, source: s)
    via != "call"
    field_insensitive_points_to(func: f, source: s, reach: r, object: x)
  end

  relation field_insensitive_fresh(func: func_id, reach: Reach, object: object), private: true
  relation fresh_route(func: func_id, source: source), private: true

  rule fresh_route(g, {:term, t}) do
    runs_field_insensitive_pass()
    return_var(g, {:term, t})
    start_term(term: t)
  end

  rule fresh_route(g, {:process, b}) do
    runs_field_insensitive_pass()
    return_var(g, {:process, b})
    process_start(func: g, process: b)
  end

  rule field_insensitive_fresh(g, r, x) do
    fresh_route(g, s)
    field_insensitive_points_to(func: g, source: s, reach: r, object: x)
  end

  rule field_insensitive_fresh(g, r, x) do
    return_var(g, {:result, c})
    call_result_var(c, g, h)
    field_insensitive_fresh(h, r, x)
  end

  rule field_insensitive_return(g, r, x) do
    return_var(g, s)
    s != {:param, _}
    s != {:result, _}
    s != {:dictionary, _}
    not fresh_route(g, s)
    field_insensitive_points_to(func: g, source: s, reach: r, object: x)
  end

  rule field_insensitive_return(g, r, x) do
    return_var(g, {:result, c})
    call_result_var(c, g, h)
    field_insensitive_return(h, r, x)
  end

  rule field_insensitive_return(g, r, x) do
    return_var(g, {:result, c})
    call_result_var(c, g, h)
    passes(h, i)
    call_arg_var(id: c, caller: g, callee: h, arg_pos: i, via: "call", source: s)
    s != {:param, _}
    field_insensitive_points_to(func: g, source: s, reach: r, object: x)
  end

  rule field_insensitive_points_to(func: f, source: {:result, c}, reach: r, object: x) do
    call_result_var(c, f, g)
    field_insensitive_return(g, r, x)
  end

  rule field_insensitive_points_to(func: f, source: {:result, c}, reach: r, object: x) do
    call_result_var(c, f, g)
    returns_key(g, k)
    field_insensitive_points_to(func: f, source: {:dictionary, k}, reach: r, object: x)
  end

  rule field_insensitive_points_to(func: f, source: {:result, c}, reach: r, object: x) do
    call_result_var(c, f, g)
    return_var(f, {:result, c})
    field_insensitive_fresh(g, r, x)
  end

  rule field_insensitive_points_to(func: f, source: {:result, c}, reach: r, object: x) do
    call_result_var(c, f, g)
    passes(g, j)
    call_arg_var(id: c, caller: f, callee: g, arg_pos: j, via: "call", source: s)
    field_insensitive_points_to(func: f, source: s, reach: r, object: x)
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:result, c},
         reach: {"top", {"", "", "", 0}},
         object: i
       ) do
    runs_field_insensitive_pass()
    kept_fresh(c, f, x)
    kept_instance(c, i)
    process_start(process: x)
  end

  # A kept start's `{:ok, pid}` holds the instance under its second element, and has
  # the shape the full stage gives it (term_shape of a kept_result): a reader that asks
  # the shape, a state slot or a reply, finds it as it finds a tuple the code builds.
  rule field_insensitive_points_to(
         func: f,
         source: {:result, c},
         reach: {"under", {"{1}", "tuple", ":ok", 2}},
         object: i
       ) do
    runs_field_insensitive_pass()
    kept_fresh(c, f, x)
    kept_instance(c, i)
    start_term(term: x)
  end

  rule field_insensitive_return_all(g, r, x) do
    field_insensitive_returns_read(g)
    field_insensitive_return(g, r, x)
  end

  rule field_insensitive_return_all(g, r, x) do
    field_insensitive_returns_read(g)
    field_insensitive_fresh(g, r, x)
  end

  rule field_insensitive_return_all(g, r, x) do
    field_insensitive_returns_read(g)
    passes(g, j)
    field_insensitive_points_to(func: g, source: {:param, j}, reach: r, object: x)
  end

  rule field_insensitive_return_all(g, r, x) do
    field_insensitive_returns_read(g)
    returns_key(g, k)
    field_insensitive_points_to(func: g, source: {:dictionary, k}, reach: r, object: x)
  end

  @doc """
  The functions whose every return a rule reads: a server's state (field_insensitive_state_slot) and a
  call's reply. The rest of the program's returns are most of them, and nothing
  reads one.
  """
  relation field_insensitive_returns_read(func: func_id), private: true

  rule field_insensitive_returns_read(g) do
    runs_field_insensitive_pass()
    state_out(func: g)
  end

  rule field_insensitive_returns_read(g) do
    runs_field_insensitive_pass()
    statem_data_out(func: g)
  end

  rule field_insensitive_returns_read(h) do
    runs_field_insensitive_pass()
    callback_function(callback: "handle_call", func: h)
  end

  @doc """
  Resolve a state slot to its returned tuple field: Top for an object directly in the
  field, Deep for deeper or unknown contents.
  """
  relation field_insensitive_state_slot(
             func: func_id,
             tag: symbol,
             arity: number,
             field: symbol,
             reach: Reach,
             object: object
           ),
           private: true

  relation field_insensitive_state_slot_wanted(tag: symbol, arity: number, field: symbol),
    private: true

  rule field_insensitive_state_slot_wanted(tag, n, sel) do
    runs_field_insensitive_pass()
    state_slot(tag, n, sel)
  end

  rule field_insensitive_state_slot_wanted(tag, n, sel) do
    runs_field_insensitive_pass()
    statem_data_slot(tag, n, sel)
  end

  rule field_insensitive_state_slot(
         func: g,
         tag: tag,
         arity: n,
         field: sel,
         reach: {"top", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_return_all(g, {"under", {sel, "tuple", tag, n}}, x)
  end

  rule field_insensitive_state_slot(
         func: g,
         tag: tag,
         arity: n,
         field: sel,
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_return_all(g, {"below", {sel, "tuple", tag, n}}, x)
  end

  rule field_insensitive_state_slot(
         func: g,
         tag: tag,
         arity: n,
         field: sel,
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_state_slot_wanted(tag, n, sel)
    field_insensitive_return_all(g, {"deep", {"", "", "", 0}}, x)
  end

  rule field_insensitive_entry(func: f, pos: k, reach: r, object: x) do
    state_in(m, f, k)
    state_out(m, g)
    state_slot(tag, n, sel)
    field_insensitive_state_slot(func: g, tag: tag, arity: n, field: sel, reach: r, object: x)
  end

  rule field_insensitive_entry(func: f, pos: k, reach: r, object: x) do
    statem_data_in(m, f, k)
    statem_data_out(m, g)
    statem_data_slot(tag, n, sel)
    field_insensitive_state_slot(func: g, tag: tag, arity: n, field: sel, reach: r, object: x)
  end

  rule field_insensitive_entry(func: h, pos: 0, reach: r, object: x) do
    process_message_var(id: id, func: f, api_kind: kind, source: s)
    field_insensitive_points_to(func: f, source: s, reach: r, object: x)
    field_insensitive_call_site_target(id: id, func: f, api_kind: kind, process: p)
    server_process(p, {:mod, m})
    message_handler(kind, name, arity)
    function_def(func: h, mod: m, name: name, arity: arity)
  end

  rule field_insensitive_entry(func: h, pos: 1, reach: r, object: x) do
    process_message_var(id: id, func: f, api_kind: kind, source: s)
    field_insensitive_points_to(func: f, source: s, reach: r, object: x)
    field_insensitive_call_site_target(id: id, func: f, api_kind: kind, process: p)
    server_process(p, {:mod, m})
    statem_event_clause(mod: m, func: h)
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:reply, id},
         reach: {"top", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_call_site_target(id: id, func: f, api_kind: "call", process: p)
    server_process(p, {:mod, m})
    callback_function(m, "handle_call", h)
    field_insensitive_return_all(h, {"under", {"{1}", "tuple", ":reply", _}}, x)
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:reply, id},
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_call_site_target(id: id, func: f, api_kind: "call", process: p)
    server_process(p, {:mod, m})
    callback_function(m, "handle_call", h)
    field_insensitive_return_all(h, {"below", {"{1}", "tuple", ":reply", _}}, x)
  end

  rule field_insensitive_points_to(
         func: f,
         source: {:reply, id},
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_call_site_target(id: id, func: f, api_kind: "call", process: p)
    server_process(p, {:mod, m})
    callback_function(m, "handle_call", h)
    field_insensitive_return_all(h, {"deep", {"", "", "", 0}}, x)
  end

  # Names, as the field-insensitive pass resolves them.
  rule field_insensitive_named_pid(n, p) do
    process_register_var(func: f, name: n, source: s)
    field_insensitive_points_to(func: f, source: s, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_named_pid(n, i) do
    field_insensitive_named_pid(n, b)
    instance(i, b)
    i != b
  end

  rule field_insensitive_named_pid(n, p) do
    runs_field_insensitive_pass()
    supervisor_child_name(s, pos, n)
    supervisor_child(supervisor: s, position: pos, child_mod: m)
    supervised_process(p, s, pos)
    behaves_as(m, "GenServer")
  end

  # The module-level guess only for a name no registration or child spec
  # resolves, as Argus.Rules.Clientlib.Processes's named_pid.
  rule field_insensitive_named_pid(n, p) do
    runs_field_insensitive_pass()
    named_process(mod, n)
    not resolved_name(n)
    server_process(p, {:mod, mod})
  end

  # What field `sel` of a variable holds: the object itself when it is that
  # field, one at a path not known otherwise.
  #

  rule field_insensitive_field_reads_asked(func: f, source: s, field: sel) do
    runs_field_insensitive_pass()
    pid_use(func: f, source: {:load, l})
    field_load(func: f, load: l, field: sel, source: s)
    s != {:param, _}
  end

  rule field_insensitive_field_reads_asked(func: f, source: s, field: sel) do
    runs_field_insensitive_pass()
    targets_field(func: g, pos: k, field: sel)
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", source: s)
    s != {:param, _}
  end

  relation field_insensitive_field_reads(
             func: func_id,
             source: source,
             field: symbol,
             reach: Reach,
             object: object
           ),
           private: true,
           demand: [:func, :source, :field]

  rule field_insensitive_field_reads(
         func: f,
         source: s,
         field: sel,
         reach: {"top", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_points_to(
      func: f,
      source: s,
      reach: {"under", {sel, _, _, _}},
      object: x
    )
  end

  rule field_insensitive_field_reads(
         func: f,
         source: s,
         field: sel,
         reach: {"top", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_points_to(
      func: f,
      source: s,
      reach: {"under", {"*", "map", _, _}},
      object: x
    )
  end

  rule field_insensitive_field_reads(
         func: f,
         source: s,
         field: sel,
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_points_to(
      func: f,
      source: s,
      reach: {"below", {sel, _, _, _}},
      object: x
    )
  end

  rule field_insensitive_field_reads(
         func: f,
         source: s,
         field: sel,
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_points_to(
      func: f,
      source: s,
      reach: {"below", {"*", "map", _, _}},
      object: x
    )
  end

  rule field_insensitive_field_reads(
         func: f,
         source: s,
         field: sel,
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_points_to(
      func: f,
      source: s,
      reach: {"deep", {"", "", "", 0}},
      object: x
    )
  end

  rule field_insensitive_entry_field_reads_asked(f, k, sel) do
    runs_field_insensitive_pass()
    pid_use(func: f, source: {:load, l})
    field_load(func: f, load: l, field: sel, source: {:param, k})
  end

  rule field_insensitive_entry_field_reads_asked(f, j, sel) do
    runs_field_insensitive_pass()
    targets_field(func: g, pos: k, field: sel)
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", source: {:param, j})
  end

  relation field_insensitive_entry_field_reads(
             func: func_id,
             pos: number,
             field: symbol,
             reach: Reach,
             object: object
           ),
           private: true,
           demand: [:func, :pos, :field]

  rule field_insensitive_entry_field_reads(
         func: f,
         pos: k,
         field: sel,
         reach: {"top", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_entry(func: f, pos: k, reach: {"under", {sel, _, _, _}}, object: x)
  end

  rule field_insensitive_entry_field_reads(
         func: f,
         pos: k,
         field: sel,
         reach: {"top", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_entry(func: f, pos: k, reach: {"under", {"*", "map", _, _}}, object: x)
  end

  rule field_insensitive_entry_field_reads(
         func: f,
         pos: k,
         field: sel,
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_entry(func: f, pos: k, reach: {"below", {sel, _, _, _}}, object: x)
  end

  rule field_insensitive_entry_field_reads(
         func: f,
         pos: k,
         field: sel,
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_entry(func: f, pos: k, reach: {"below", {"*", "map", _, _}}, object: x)
  end

  rule field_insensitive_entry_field_reads(
         func: f,
         pos: k,
         field: sel,
         reach: {"deep", {"", "", "", 0}},
         object: x
       ) do
    field_insensitive_entry(func: f, pos: k, reach: {"deep", {"", "", "", 0}}, object: x)
  end

  @doc """
  What a use may reach: pid_target's rules, read through the
  field-insensitive pass.
  """
  relation field_insensitive_process_use(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             api_kind: symbol,
             process: object
           )

  rule field_insensitive_process_use(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, source: s)
    s != {:param, _}
    s != {:load, _}
    field_insensitive_points_to(func: f, source: s, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  # A load off a parameter is resolved at each caller, through its
  # summary (targets_field), not in place.
  rule field_insensitive_process_use(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, source: {:load, l})
    not param_load(f, l)
    field_insensitive_points_to(func: f, source: {:load, l}, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, source: {:load, l})
    field_load(func: f, load: l, field: sel, source: bs)
    bs != {:param, _}
    field_insensitive_field_reads(func: f, source: bs, field: sel, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, source: {:param, k})
    field_insensitive_entry(func: f, pos: k, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, source: {:load, l})
    field_load(func: f, load: l, field: sel, source: {:param, k})
    field_insensitive_entry_field_reads(func: f, pos: k, field: sel, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", source: s)
    s != {:param, _}
    targets_param(func: g, pos: k, api_kind: kind, site: id)
    field_insensitive_points_to(func: f, source: s, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", source: {:param, j})
    targets_param(func: g, pos: k, api_kind: kind, site: id)
    field_insensitive_entry(func: f, pos: j, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", source: s)
    s != {:param, _}
    targets_field(func: g, pos: k, field: sel, api_kind: kind, site: id)
    field_insensitive_field_reads(func: f, source: s, field: sel, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", source: {:param, j})
    targets_field(func: g, pos: k, field: sel, api_kind: kind, site: id)
    field_insensitive_entry_field_reads(func: f, pos: j, field: sel, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_call_site_target(id: id, func: g, api_kind: kind, process: p) do
    field_insensitive_process_use(site: id, api_kind: kind, process: p)
    process_call_var(id: id, func: g, api_kind: kind)
  end

  # ── Hub objects ─────────────────────────────────────────────────────

  @doc """
  How many variables the field-insensitive pass finds holding each
  object, anywhere in them: none, for an object no variable holds.
  """
  relation hub_spread(object: object, holders: number), private: true

  rule hub_spread(x, n) do
    object(x)
    n = count(field_insensitive_points_to(func: f, source: s, object: x))
  end

  @doc """
  Every variable of the program, as TermFlow names them, but literals: a
  value spreads through variables, and a literal names its process
  directly. Its spellings still count among a named process's holders
  (hub_spread), so a name spelled in many functions weighs toward a hub
  more than its spread through values alone would.
  """
  relation program_var(func: func_id, source: source), private: true

  rule program_var(g, {:param, k}) do
    runs_field_insensitive_pass()
    call_arg_var(callee: g, arg_pos: k)
  end

  rule program_var(f, s) do
    runs_field_insensitive_pass()
    call_arg_var(caller: f, source: s)
    s != {:literal, _}
  end

  rule program_var(f, {:load, l}) do
    runs_field_insensitive_pass()
    field_load(func: f, load: l)
  end

  rule program_var(f, {:term, o}) do
    runs_field_insensitive_pass()
    term_allocation(func: f, term: o)
  end

  rule program_var(f, {:result, c}) do
    runs_field_insensitive_pass()
    call_result_var(id: c, func: f)
  end

  relation program_var_count(vars: number), private: true

  rule program_var_count(n) do
    runs_field_insensitive_pass()
    n = count(program_var(f, s))
  end

  # An object is a hub where more than one of the program's variables in
  # this many holds it: a large share, which the exact pass would carry
  # into most of what it derives.
  @hub_one_in 100

  # And where more than this many do: a large share of a small program is
  # few variables, which the exact pass affords.
  @hub_least_holders 1000

  relation hub_object(object: object)

  rule hub_object(x) do
    hub_spread(x, n)
    program_var_count(t)
    n > @hub_least_holders
    n * @hub_one_in > t
  end

  # The field-insensitive stage (Argus.Rules.PointsToFieldInsensitive) resolves every object so.
  rule hub_object(x) do
    every_object_a_hub()
    object(x)
  end

  # A hub object's targets and names are the field-insensitive pass's.
  rule pid_target(func: f, anchor: a, site: id, kind: kind, process: p) do
    field_insensitive_process_use(func: f, anchor: a, site: id, api_kind: kind, process: p)
    hub_object(p)
  end

  rule message_target(id: id, func: g, api_kind: kind, process: p) do
    field_insensitive_call_site_target(id: id, func: g, api_kind: kind, process: p)
    hub_object(p)
  end

  rule named_pid(n, p) do
    field_insensitive_named_pid(n, p)
    hub_object(p)
  end
end
