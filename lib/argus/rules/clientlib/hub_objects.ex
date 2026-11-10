defmodule Argus.Rules.Clientlib.HubObjects do
  @moduledoc """
  The selective points-to fallback. When the full stage exceeds its budget,
  points_to_selective.dl enables this field-insensitive pass. Context-insensitive
  parameters can otherwise merge large heaps.
  Only in selective mode, classify an object as a hub when more than 1% of the
  program's variables, and more than 1,000 of them, hold it. Resolve hub objects
  field-insensitively and the rest field-sensitively, using field-insensitive targets
  for messages and replies involving hub processes. Field-insensitive rows
  over-approximate the full stage's.
  The full stage's budget, not an object's spread, triggers the fallback. In full mode
  these rules produce no rows; in field-insensitive mode (points_to_field_insensitive.dl),
  which runs when even the selective stage exceeds its budget, every object is a hub.
  Included by points_to.dl after processes.dl.
  """

  use Herbrand.Rules

  relation stage_mode(mode: symbol)

  # Where an object sits in a variable's value: Top is the value itself, Under is one
  # field, Below is deeper under that field, and Deep has an unknown path. Fields retain
  # term shape, but individual terms are merged per variable. Stores move objects down;
  # loads move them up or retain Deep. Uses accept Top or Deep.
  type ShapedField :: record(field: symbol, kind: symbol, tag: symbol, arity: symbol)
  type Reach :: record(tag: symbol, at: ShapedField)

  relation object(object: symbol)

  rule object(p) do
    stage_mode("selective")
    process(p)
  end

  rule object(t) do
    stage_mode("selective")
    table_allocation(table: t)
  end

  relation field_insensitive_points_to(
             func: symbol,
             var_kind: symbol,
             var: symbol,
             reach: Reach,
             object: symbol
           )

  relation field_insensitive_entry(func: func_id, pos: symbol, reach: Reach, object: symbol)
  relation field_insensitive_return(func: func_id, reach: Reach, object: symbol)
  relation field_insensitive_return_all(func: func_id, reach: Reach, object: symbol)
  relation field_insensitive_named_pid(name: symbol, process: symbol)

  relation field_insensitive_call_site_target(
             id: instr_id,
             func: func_id,
             api_kind: symbol,
             process: symbol
           )

  relation field_insensitive_term_shape(term: symbol, kind: symbol, tag: symbol, arity: symbol)

  rule field_insensitive_term_shape(term: o, kind: kind, tag: tag, arity: ar) do
    stage_mode("selective")
    term_allocation(term: o, shape: kind, tag: tag, arity: ar)
  end

  relation reach_top(reach: Reach)
  relation reach_top_tag(tag: symbol)

  facts reach_top_tag: [{"top"}, {"deep"}]

  rule reach_top(r) do
    reach_top_tag(t)
    r = {t, {"", "", "", ""}}
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "process",
         var: p,
         reach: {"top", {"", "", "", ""}},
         object: p
       ) do
    stage_mode("selective")
    process_start(func: f, process: p)
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "self",
         var: "self",
         reach: {"top", {"", "", "", ""}},
         object: p
       ) do
    stage_mode("selective")
    self_pid(f, p)
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "table",
         var: t,
         reach: {"top", {"", "", "", ""}},
         object: t
       ) do
    stage_mode("selective")
    table_allocation(func: f, table: t)
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: sk,
         var: n,
         reach: {"top", {"", "", "", ""}},
         object: p
       ) do
    reads_name(f, sk, n)
    field_insensitive_named_pid(n, p)
  end

  rule field_insensitive_points_to(func: f, var_kind: "dictionary", var: k, reach: r, object: x) do
    dictionary_read(func: f, key: k, putter: g, var_kind: sk, var: s)
    field_insensitive_points_to(func: g, var_kind: sk, var: s, reach: r, object: x)
  end

  # A store: one field further down.
  rule field_insensitive_points_to(
         func: f,
         var_kind: "term",
         var: o,
         reach: {"under", {sel, kind, tag, ar}},
         object: x
       ) do
    field_store(func: f, term: o, field: sel, var_kind: sk, var: s)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: r, object: x)
    r = {"top", {"", "", "", ""}}
    field_insensitive_term_shape(term: o, kind: kind, tag: tag, arity: ar)
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "term",
         var: o,
         reach: {"below", {sel, kind, tag, ar}},
         object: x
       ) do
    field_store(func: f, term: o, field: sel, var_kind: sk, var: s)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: r, object: x)
    r != {"top", {"", "", "", ""}}
    field_insensitive_term_shape(term: o, kind: kind, tag: tag, arity: ar)
  end

  @doc """
  The field an object sits under or below, with the tag and field as columns of their
  own: a negation reads columns, not a value taken apart from a tuple. Only for the
  variables an update copies (field_insensitive_update_base): over every variable it
  would copy all of field_insensitive_points_to, on Ash's deps 3.3 million rows of
  which the updates read a fraction.
  """
  relation field_insensitive_field(
             func: func_id,
             var_kind: symbol,
             var: symbol,
             tag: symbol,
             field: symbol,
             object: symbol
           )

  rule field_insensitive_field(func: f, var_kind: sk, var: s, tag: t, field: sel, object: x) do
    field_insensitive_update_base(f, sk, s)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: r, object: x)
    r = {t, at}
    at = {sel, _, _, _}
  end

  relation field_insensitive_update_base(func: func_id, var_kind: symbol, var: symbol)

  rule field_insensitive_update_base(f, sk, s) do
    stage_mode("selective")
    term_update_base(func: f, var_kind: sk, var: s)
  end

  # An update keeps the fields it does not set, as fields of its own shape.
  rule field_insensitive_points_to(
         func: f,
         var_kind: "term",
         var: o,
         reach: {"under", {sel, kind, tag, ar}},
         object: x
       ) do
    term_update_base(func: f, term: o, var_kind: bk, var: bs)
    field_insensitive_field(func: f, var_kind: bk, var: bs, tag: "under", field: sel, object: x)
    not term_update_overwrites(o, sel)
    field_insensitive_term_shape(term: o, kind: kind, tag: tag, arity: ar)
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "term",
         var: o,
         reach: {"below", {sel, kind, tag, ar}},
         object: x
       ) do
    term_update_base(func: f, term: o, var_kind: bk, var: bs)
    field_insensitive_field(func: f, var_kind: bk, var: bs, tag: "below", field: sel, object: x)
    not term_update_overwrites(o, sel)
    field_insensitive_term_shape(term: o, kind: kind, tag: tag, arity: ar)
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "term",
         var: o,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    term_update_base(func: f, term: o, var_kind: bk, var: bs)
    field_insensitive_points_to(func: f, var_kind: bk, var: bs, reach: reach_1, object: x)
    reach_1 = {"deep", {"", "", "", ""}}
  end

  # A load: the field, or a map's field under a key not known.
  rule field_insensitive_points_to(
         func: f,
         var_kind: "load",
         var: l,
         reach: {"top", {"", "", "", ""}},
         object: x
       ) do
    field_load(func: f, load: l, field: sel, var_kind: bk, var: bs)
    field_insensitive_points_to(func: f, var_kind: bk, var: bs, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {sel, _, _, _}
    reach_1_tag = "under"
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "load",
         var: l,
         reach: {"top", {"", "", "", ""}},
         object: x
       ) do
    field_load(func: f, load: l, var_kind: bk, var: bs)
    field_insensitive_points_to(func: f, var_kind: bk, var: bs, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {reach_1_at_sel, reach_1_at_kind, _, _}
    reach_1_tag = "under"
    reach_1_at_sel = "*"
    reach_1_at_kind = "map"
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "load",
         var: l,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_load(func: f, load: l, field: sel, var_kind: bk, var: bs)
    field_insensitive_points_to(func: f, var_kind: bk, var: bs, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {sel, _, _, _}
    reach_1_tag = "below"
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "load",
         var: l,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_load(func: f, load: l, var_kind: bk, var: bs)
    field_insensitive_points_to(func: f, var_kind: bk, var: bs, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {reach_1_at_sel, reach_1_at_kind, _, _}
    reach_1_tag = "below"
    reach_1_at_sel = "*"
    reach_1_at_kind = "map"
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "load",
         var: l,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_load(func: f, load: l, var_kind: bk, var: bs)
    field_insensitive_points_to(func: f, var_kind: bk, var: bs, reach: reach_1, object: x)
    reach_1 = {"deep", {"", "", "", ""}}
  end

  # An element read of a map is a pair of it (`pair <map>`, processes.dl): an
  # object under or below one of the map's fields is under or below the pair's
  # value, one under a key not a literal (`@key`) under its key.
  rule field_insensitive_points_to(
         func: f,
         var_kind: "load",
         var: l,
         reach: {reach_1_tag, {pair_sel, "tuple", "@pair", "2"}},
         object: x
       ) do
    field_load(func: f, load: l, field: "[]", var_kind: bk, var: bs)
    field_insensitive_points_to(func: f, var_kind: bk, var: bs, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {reach_1_at_sel, reach_1_at_kind, _, _}
    (reach_1_tag = "under") or (reach_1_tag = "below")
    reach_1_at_kind = "map"
    reach_1_at_sel != "@key"
    pair_sel = "{1}"
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "load",
         var: l,
         reach: {reach_1_tag, {pair_sel, "tuple", "@pair", "2"}},
         object: x
       ) do
    field_load(func: f, load: l, field: "[]", var_kind: bk, var: bs)
    field_insensitive_points_to(func: f, var_kind: bk, var: bs, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {reach_1_at_sel, reach_1_at_kind, _, _}
    (reach_1_tag = "under") or (reach_1_tag = "below")
    reach_1_at_kind = "map"
    reach_1_at_sel = "@key"
    pair_sel = "{0}"
  end

  # Separate call parameters from entry arguments and fresh returns. Forwarded parameters
  # retain each call's argument. Factory values are renamed through direct or forwarded
  # factory returns, conservatively covering the full stage's results.
  rule field_insensitive_points_to(func: g, var_kind: "param", var: k, reach: r, object: x) do
    field_insensitive_entry(func: g, pos: k, reach: r, object: x)
  end

  rule field_insensitive_points_to(func: g, var_kind: "param", var: k, reach: r, object: x) do
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", var_kind: sk, var: s)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: r, object: x)
  end

  rule field_insensitive_entry(func: g, pos: k, reach: r, object: x) do
    call_arg_var(caller: f, callee: g, arg_pos: k, via: via, var_kind: sk, var: s)
    via != "call"
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: r, object: x)
  end

  relation field_insensitive_fresh(func: func_id, reach: Reach, object: symbol)
  relation fresh_route(func: func_id, var_kind: symbol, var: symbol)

  rule fresh_route(g, "term", t) do
    stage_mode("selective")
    return_var(g, "term", t)
    start_term(term: t)
  end

  rule fresh_route(g, "process", b) do
    stage_mode("selective")
    return_var(g, "process", b)
    process_start(func: g, process: b)
  end

  rule field_insensitive_fresh(g, r, x) do
    fresh_route(g, k, s)
    field_insensitive_points_to(func: g, var_kind: k, var: s, reach: r, object: x)
  end

  rule field_insensitive_fresh(g, r, x) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    field_insensitive_fresh(h, r, x)
  end

  rule field_insensitive_return(g, r, x) do
    return_var(g, k, s)
    k != "param"
    k != "result"
    k != "dictionary"
    not fresh_route(g, k, s)
    field_insensitive_points_to(func: g, var_kind: k, var: s, reach: r, object: x)
  end

  rule field_insensitive_return(g, r, x) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    field_insensitive_return(h, r, x)
  end

  rule field_insensitive_return(g, r, x) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    passes(h, i)
    call_arg_var(id: c, caller: g, callee: h, arg_pos: i, via: "call", var_kind: sk, var: s)
    sk != "param"
    field_insensitive_points_to(func: g, var_kind: sk, var: s, reach: r, object: x)
  end

  rule field_insensitive_points_to(func: f, var_kind: "result", var: c, reach: r, object: x) do
    call_result_var(c, f, g)
    field_insensitive_return(g, r, x)
  end

  rule field_insensitive_points_to(func: f, var_kind: "result", var: c, reach: r, object: x) do
    call_result_var(c, f, g)
    returns_key(g, k)
    field_insensitive_points_to(func: f, var_kind: "dictionary", var: k, reach: r, object: x)
  end

  rule field_insensitive_points_to(func: f, var_kind: "result", var: c, reach: r, object: x) do
    call_result_var(c, f, g)
    return_var(f, "result", c)
    field_insensitive_fresh(g, r, x)
  end

  rule field_insensitive_points_to(func: f, var_kind: "result", var: c, reach: r, object: x) do
    call_result_var(c, f, g)
    passes(g, j)
    call_arg_var(id: c, caller: f, callee: g, arg_pos: j, via: "call", var_kind: sk, var: s)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: r, object: x)
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "result",
         var: c,
         reach: {"top", {"", "", "", ""}},
         object: i
       ) do
    stage_mode("selective")
    kept_fresh(c, f, x)
    kept_instance(c, i)
    process_start(process: x)
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "result",
         var: c,
         reach: {"under", {"{1}", "", "", ""}},
         object: i
       ) do
    stage_mode("selective")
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
    field_insensitive_points_to(func: g, var_kind: "param", var: j, reach: r, object: x)
  end

  rule field_insensitive_return_all(g, r, x) do
    field_insensitive_returns_read(g)
    returns_key(g, k)
    field_insensitive_points_to(func: g, var_kind: "dictionary", var: k, reach: r, object: x)
  end

  @doc """
  The functions whose every return a rule reads: a server's state (field_insensitive_state_slot) and a
  call's reply. The rest of the program's returns are half a million rows on Ash's
  deps that nothing reads.
  """
  relation field_insensitive_returns_read(func: func_id)

  rule field_insensitive_returns_read(g) do
    stage_mode("selective")
    state_out(func: g)
  end

  rule field_insensitive_returns_read(g) do
    stage_mode("selective")
    statem_data_out(func: g)
  end

  rule field_insensitive_returns_read(h) do
    stage_mode("selective")
    function_def(func: h, name: "handle_call", arity: 3)
  end

  @doc """
  Resolve a state slot to its returned tuple field: Top for an object directly in the
  field, Deep for deeper or unknown contents.
  """
  relation field_insensitive_state_slot(
             func: func_id,
             tag: symbol,
             arity: symbol,
             field: symbol,
             reach: Reach,
             object: symbol
           )

  relation field_insensitive_state_slot_wanted(tag: symbol, arity: symbol, field: symbol)

  rule field_insensitive_state_slot_wanted(tag, n, sel) do
    stage_mode("selective")
    state_slot(tag, n, sel)
  end

  rule field_insensitive_state_slot_wanted(tag, n, sel) do
    stage_mode("selective")
    statem_data_slot(tag, n, sel)
  end

  rule field_insensitive_state_slot(
         func: g,
         tag: tag,
         arity: n,
         field: sel,
         reach: {"top", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_return_all(g, reach_1, x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {sel, reach_1_at_kind, tag, n}
    reach_1_tag = "under"
    reach_1_at_kind = "tuple"
  end

  rule field_insensitive_state_slot(
         func: g,
         tag: tag,
         arity: n,
         field: sel,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_return_all(g, reach_1, x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {sel, reach_1_at_kind, tag, n}
    reach_1_tag = "below"
    reach_1_at_kind = "tuple"
  end

  rule field_insensitive_state_slot(
         func: g,
         tag: tag,
         arity: n,
         field: sel,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_state_slot_wanted(tag, n, sel)
    field_insensitive_return_all(g, reach_1, x)
    reach_1 = {"deep", {"", "", "", ""}}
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

  rule field_insensitive_entry(func: h, pos: "0", reach: r, object: x) do
    process_message_var(id: id, func: f, api_kind: kind, var_kind: sk, var: s)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: r, object: x)
    field_insensitive_call_site_target(id: id, func: f, api_kind: kind, process: p)
    server_process(p, m)
    message_handler(kind, name, arity)
    function_def(func: h, mod: m, name: name, arity: arity)
  end

  rule field_insensitive_entry(func: h, pos: "1", reach: r, object: x) do
    process_message_var(id: id, func: f, api_kind: kind, var_kind: sk, var: s)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: r, object: x)
    field_insensitive_call_site_target(id: id, func: f, api_kind: kind, process: p)
    server_process(p, m)
    statem_event_clause(mod: m, func: h)
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "reply",
         var: id,
         reach: {"top", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_call_site_target(id: id, func: f, api_kind: "call", process: p)
    server_process(p, m)
    function_def(func: h, mod: m, name: "handle_call", arity: 3)
    field_insensitive_return_all(h, reach_1, x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {reach_1_at_sel, reach_1_at_kind, reach_1_at_tag, _}
    reach_1_tag = "under"
    reach_1_at_sel = "{1}"
    reach_1_at_kind = "tuple"
    reach_1_at_tag = ":reply"
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "reply",
         var: id,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_call_site_target(id: id, func: f, api_kind: "call", process: p)
    server_process(p, m)
    function_def(func: h, mod: m, name: "handle_call", arity: 3)
    field_insensitive_return_all(h, reach_1, x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {reach_1_at_sel, reach_1_at_kind, reach_1_at_tag, _}
    reach_1_tag = "below"
    reach_1_at_sel = "{1}"
    reach_1_at_kind = "tuple"
    reach_1_at_tag = ":reply"
  end

  rule field_insensitive_points_to(
         func: f,
         var_kind: "reply",
         var: id,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_call_site_target(id: id, func: f, api_kind: "call", process: p)
    server_process(p, m)
    function_def(func: h, mod: m, name: "handle_call", arity: 3)
    field_insensitive_return_all(h, reach_1, x)
    reach_1 = {"deep", {"", "", "", ""}}
  end

  # Names, as the field-insensitive pass resolves them.
  rule field_insensitive_named_pid(n, p) do
    process_register_var(func: f, name: n, var_kind: k, var: s)
    field_insensitive_points_to(func: f, var_kind: k, var: s, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_named_pid(n, i) do
    field_insensitive_named_pid(n, b)
    instance(i, b)
    i != b
  end

  rule field_insensitive_named_pid(n, p) do
    stage_mode("selective")
    supervisor_child_name(s, pos, n)
    supervisor_child(supervisor: s, position: pos, child_mod: m)
    supervised_process(p, s, pos)
    behaves_as(m, "GenServer")
  end

  # The module-level guess only for a name no registration or child spec
  # resolves, as processes.dl's named_pid.
  rule field_insensitive_named_pid(n, p) do
    stage_mode("selective")
    named_process(mod, n)
    not resolved_name(n)
    server_process(p, mod)
  end

  @doc """
  What field `sel` of a variable holds: the object itself when it is that
  field, one at a path not known otherwise.
  """
  relation field_insensitive_field_asked(
             func: func_id,
             var_kind: symbol,
             var: symbol,
             field: symbol
           )

  rule field_insensitive_field_asked(func: f, var_kind: sk, var: s, field: sel) do
    stage_mode("selective")
    pid_use(func: f, var_kind: "load", var: l)
    field_load(func: f, load: l, field: sel, var_kind: sk, var: s)
    sk != "param"
  end

  rule field_insensitive_field_asked(func: f, var_kind: sk, var: s, field: sel) do
    stage_mode("selective")
    targets_field(func: g, pos: k, field: sel)
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", var_kind: sk, var: s)
    sk != "param"
  end

  relation field_insensitive_field_reads(
             func: func_id,
             var_kind: symbol,
             var: symbol,
             field: symbol,
             reach: Reach,
             object: symbol
           )

  rule field_insensitive_field_reads(
         func: f,
         var_kind: sk,
         var: s,
         field: sel,
         reach: {"top", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_field_asked(func: f, var_kind: sk, var: s, field: sel)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {sel, _, _, _}
    reach_1_tag = "under"
  end

  rule field_insensitive_field_reads(
         func: f,
         var_kind: sk,
         var: s,
         field: sel,
         reach: {"top", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_field_asked(func: f, var_kind: sk, var: s, field: sel)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {reach_1_at_sel, reach_1_at_kind, _, _}
    reach_1_tag = "under"
    reach_1_at_sel = "*"
    reach_1_at_kind = "map"
  end

  rule field_insensitive_field_reads(
         func: f,
         var_kind: sk,
         var: s,
         field: sel,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_field_asked(func: f, var_kind: sk, var: s, field: sel)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {sel, _, _, _}
    reach_1_tag = "below"
  end

  rule field_insensitive_field_reads(
         func: f,
         var_kind: sk,
         var: s,
         field: sel,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_field_asked(func: f, var_kind: sk, var: s, field: sel)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {reach_1_at_sel, reach_1_at_kind, _, _}
    reach_1_tag = "below"
    reach_1_at_sel = "*"
    reach_1_at_kind = "map"
  end

  rule field_insensitive_field_reads(
         func: f,
         var_kind: sk,
         var: s,
         field: sel,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_field_asked(func: f, var_kind: sk, var: s, field: sel)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: reach_1, object: x)
    reach_1 = {"deep", {"", "", "", ""}}
  end

  relation field_insensitive_entry_field_asked(func: func_id, pos: symbol, field: symbol)

  rule field_insensitive_entry_field_asked(f, k, sel) do
    stage_mode("selective")
    pid_use(func: f, var_kind: "load", var: l)
    field_load(func: f, load: l, field: sel, var_kind: "param", var: k)
  end

  rule field_insensitive_entry_field_asked(f, j, sel) do
    stage_mode("selective")
    targets_field(func: g, pos: k, field: sel)
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", var_kind: "param", var: j)
  end

  relation field_insensitive_entry_field_reads(
             func: func_id,
             pos: symbol,
             field: symbol,
             reach: Reach,
             object: symbol
           )

  rule field_insensitive_entry_field_reads(
         func: f,
         pos: k,
         field: sel,
         reach: {"top", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_entry_field_asked(f, k, sel)
    field_insensitive_entry(func: f, pos: k, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {sel, _, _, _}
    reach_1_tag = "under"
  end

  rule field_insensitive_entry_field_reads(
         func: f,
         pos: k,
         field: sel,
         reach: {"top", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_entry_field_asked(f, k, sel)
    field_insensitive_entry(func: f, pos: k, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {reach_1_at_sel, reach_1_at_kind, _, _}
    reach_1_tag = "under"
    reach_1_at_sel = "*"
    reach_1_at_kind = "map"
  end

  rule field_insensitive_entry_field_reads(
         func: f,
         pos: k,
         field: sel,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_entry_field_asked(f, k, sel)
    field_insensitive_entry(func: f, pos: k, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {sel, _, _, _}
    reach_1_tag = "below"
  end

  rule field_insensitive_entry_field_reads(
         func: f,
         pos: k,
         field: sel,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_entry_field_asked(f, k, sel)
    field_insensitive_entry(func: f, pos: k, reach: reach_1, object: x)
    reach_1 = {reach_1_tag, reach_1_at}
    reach_1_at = {reach_1_at_sel, reach_1_at_kind, _, _}
    reach_1_tag = "below"
    reach_1_at_sel = "*"
    reach_1_at_kind = "map"
  end

  rule field_insensitive_entry_field_reads(
         func: f,
         pos: k,
         field: sel,
         reach: {"deep", {"", "", "", ""}},
         object: x
       ) do
    field_insensitive_entry_field_asked(f, k, sel)
    field_insensitive_entry(func: f, pos: k, reach: reach_1, object: x)
    reach_1 = {"deep", {"", "", "", ""}}
  end

  @doc """
  What a use may reach: process_call's rules, read through the
  field-insensitive pass.
  """
  relation field_insensitive_process_use(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             api_kind: symbol,
             process: symbol
           )

  rule field_insensitive_process_use(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, var_kind: sk, var: s)
    sk != "param"
    sk != "load"
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  # A load off a parameter is resolved at each caller, through its
  # summary (targets_field), not in place.
  rule field_insensitive_process_use(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, var_kind: "load", var: l)
    not param_load(f, l)
    field_insensitive_points_to(func: f, var_kind: "load", var: l, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, var_kind: "load", var: l)
    field_load(func: f, load: l, field: sel, var_kind: bk, var: bs)
    bk != "param"
    field_insensitive_field_reads(func: f, var_kind: bk, var: bs, field: sel, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, var_kind: "param", var: k)
    field_insensitive_entry(func: f, pos: k, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, var_kind: "load", var: l)
    field_load(func: f, load: l, field: sel, var_kind: "param", var: k)
    field_insensitive_entry_field_reads(func: f, pos: k, field: sel, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", var_kind: sk, var: s)
    sk != "param"
    targets_param(func: g, pos: k, api_kind: kind, site: id)
    field_insensitive_points_to(func: f, var_kind: sk, var: s, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", var_kind: "param", var: j)
    targets_param(func: g, pos: k, api_kind: kind, site: id)
    field_insensitive_entry(func: f, pos: j, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", var_kind: sk, var: s)
    sk != "param"
    targets_field(func: g, pos: k, field: sel, api_kind: kind, site: id)
    field_insensitive_field_reads(func: f, var_kind: sk, var: s, field: sel, reach: r, object: p)
    reach_top(r)
    process(p)
  end

  rule field_insensitive_process_use(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", var_kind: "param", var: j)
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
  relation hub_spread(object: symbol, holders: number)

  rule hub_spread(x, n) do
    object(x)
    n = count(field_insensitive_points_to(func: f, var_kind: sk, var: s, object: x))
  end

  @doc """
  Every variable of the program, as TermFlow names them, but literals: a
  value spreads through variables, and a literal names its process
  directly. Its spellings still count among a named process's holders
  (hub_spread), so a name spelled in many functions weighs toward a hub
  more than its spread through values alone would.
  """
  relation program_var(func: func_id, var_kind: symbol, var: symbol)

  rule program_var(g, "param", k) do
    stage_mode("selective")
    call_arg_var(callee: g, arg_pos: k)
  end

  rule program_var(f, sk, s) do
    stage_mode("selective")
    call_arg_var(caller: f, var_kind: sk, var: s)
    sk != "literal"
  end

  rule program_var(f, "load", l) do
    stage_mode("selective")
    field_load(func: f, load: l)
  end

  rule program_var(f, "term", o) do
    stage_mode("selective")
    term_allocation(func: f, term: o)
  end

  rule program_var(f, "result", c) do
    stage_mode("selective")
    call_result_var(id: c, func: f)
  end

  relation program_var_count(vars: number)

  rule program_var_count(n) do
    stage_mode("selective")
    n = count(program_var(f, sk, s))
  end

  relation hub_object(object: symbol)

  rule hub_object(x) do
    hub_spread(x, n)
    program_var_count(t)
    n > 1000
    n * 100 > t
  end

  # The field-insensitive stage (points_to_field_insensitive.dl) resolves every object so.
  rule hub_object(x) do
    stage_mode("field_insensitive")
    object(x)
  end

  # A hub object's targets and names are the field-insensitive pass's.
  rule process_call(func: f, anchor: a, site: id, api_kind: kind, process: p) do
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
