defmodule Argus.Rules.Clientlib.Processes do
  @moduledoc """
  Interprocedural points-to, composing `Argus.Extractors.TermFlow` summaries.
  Processes use allocation-site identities; factory results and supervised children
  receive caller-specific instances mapped to their base by `instance`. Terms use
  construction sites and field selectors.
  Variable kinds are process, param, result, name, self, term, load, reply, table and
  dictionary. Parameters merge possible callers, except unchanged returned parameters
  are resolved from each call's own argument. Only terms containing a process or table
  object are followed.
  Run once in points_to.dl and expose results through staged_processes.dl. Sends and
  signals have separate consumer views. In selective mode, hub_objects.dl resolves hub
  objects field-insensitively; full mode excludes none.
  Requires imports, behaviours, callbacks, process_statem, and runs_elsewhere, with
  hub_objects.dl included alongside it.
  """

  use Herbrand.Rules

  # ── Processes ───────────────────────────────────────────────────────

  @doc """
  A process running a module's callbacks, identified by an explicit start or a
  supervisor child spec. The spec can identify the callback module even when its own
  start call is not visible.
  """
  relation server_process(process: symbol, mod: symbol)

  rule server_process(p, m), do: process_start(process: p, kind: "server", runs: m)

  rule server_process(p, m) do
    supervisor_child(supervisor: s, position: pos, child_mod: m)
    supervised_process(p, s, pos)
    behaves_as(m, "GenServer")
  end

  @doc """
  Factory instances

  A process factory's returned pid is renamed at each call that retains it,
  distinguishing private instances from supervised siblings. Wrapped results use
  `result <site>` and `start <site>` identities; child specs receive their own
  instance. `instance` retains the original allocation as base, which also represents
  unseen callers.
  """
  relation start_term(term: symbol, process: symbol)

  rule start_term(t, b) do
    process_start(id: t, process: b)
    term_allocation(term: t, shape: "tuple", tag: ":ok", arity: "2")
    field_store(term: t, field: "{1}", var_kind: "process", var: b)
  end

  @doc """
  A start_link of code outside the program (a dependency not analyzed): by OTP's
  convention it answers `{:ok, pid}` of a process it starts, linked to its caller.
  It stands as a factory whose start is out of sight, `outside <callee>` both its
  result and its allocation, so each call that keeps the result names its own
  instance as a factory's does. A program that holds the callee resolves it in its
  code instead.
  """
  relation outside_start(callee: func_id)

  rule outside_start(g) do
    call_result_var(callee: g)
    not function_def(func: g)
    match(".*:start_link/[0-9]+", g)
  end

  @doc """
  The object an outside start stands for, named once for every rule
  that reads it.
  """
  relation outside_object(callee: func_id, object: symbol)

  rule outside_object(g, "outside " <> g), do: outside_start(g)

  rule start_term(o, o), do: outside_object(object: o)

  @doc """
  `func` returns `x`, allocated while it ran: its own start's result, or
  its callee's returned as it is.
  """
  relation fresh_return(func: func_id, object: symbol)

  rule fresh_return(g, o), do: outside_object(g, o)

  rule fresh_return(g, t) do
    return_var(g, "term", t)
    start_term(term: t)
  end

  rule fresh_return(g, b) do
    return_var(g, "process", b)
    process_start(func: g, process: b)
  end

  rule fresh_return(g, x) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    fresh_return(h, x)
  end

  relation fresh_base(object: symbol, base: symbol)

  rule fresh_base(t, b), do: start_term(t, b)
  rule fresh_base(b, b), do: process_start(process: b)

  @doc "A call that keeps a factory's fresh value: the instance it names."
  relation kept_fresh(site: instr_id, func: func_id, object: symbol)

  rule kept_fresh(c, f, x) do
    call_result_var(c, f, g)
    fresh_return(g, x)
    not return_var(f, "result", c)
  end

  @doc "A process and the start site it comes from."
  relation instance(process: symbol, base: symbol)

  rule instance(b, b), do: process_start(process: b)

  rule instance(i, b) do
    kept_fresh(site: c, object: x)
    kept_instance(c, i)
    fresh_base(x, b)
  end

  rule instance(p, b) do
    supervisor_child(supervisor: s, position: pos, child_mod: m)
    supervised_process(p, s, pos)
    fresh_return(start_mfa, x)
    start_mfa = m <> ":start_link/1"
    fresh_base(x, b)
  end

  rule server_process(i, m) do
    instance(i, b)
    process_start(process: b, kind: "server", runs: m)
  end

  @doc """
  A supervisor's child, and a process a function keeps for itself: the
  two a rule about siblings must tell apart. A child is named here alone,
  `child <supervisor>#<position>`, and every rule about one reads it here:
  the full and selective stages must name it alike.
  """
  relation supervised_process(process: symbol, supervisor: symbol, pos: number)

  rule supervised_process("child " <> s <> "#" <> to_string(pos), s, pos) do
    supervisor_child(supervisor: s, position: pos)
  end

  relation private_process(process: symbol, func: func_id, site: instr_id)

  rule private_process(i, f, c) do
    kept_fresh(site: c, func: f)
    kept_instance(c, i)
  end

  rule private_process(b, f, id) do
    process_start(id: id, func: f, process: b)
    not fresh_return(f, b)
    not fresh_return(f, id)
  end

  @doc "Every process the program names."
  relation process(process: symbol)

  rule process(p), do: instance(process: p)
  rule process(p), do: server_process(process: p)

  # Recursive join plans start from newly derived tuples rather than rescanning static
  # arguments, loads, and returns. `load_base` and `update_base` factor joins so new
  # fields meet only the relevant operations.

  @doc """
  A parameter, a callee's result, a term's field: each may point to a
  process or to a term.
  """
  relation param_points_to(func: symbol, pos: symbol, object: symbol)
  relation return_points_to(func: func_id, object: symbol)
  relation field_points_to(term: symbol, field: symbol, object: symbol)

  @doc "A registered name may hold a pid of `proc`."
  relation named_pid(name: symbol, process: symbol)

  @doc "A source, as seen from inside `func`, may point to `x`."
  relation var_points_to(func: symbol, var_kind: symbol, var: symbol, object: symbol)

  @doc """
  The names each function reads, so the rules resolving them are bound by
  the function that uses them: a `name`, the process a lookup answers or a
  call's literal target, and a `literal`, which names the process
  registered under it wherever value flow carries it: handed to a helper,
  kept in a field, a server's state or the process dictionary. A term
  made of literals alone is no term value flow emits (docs/design/
  value-flow.md), and a name inside one goes unread. One that names no
  process points to none.
  """
  relation reads_name(func: func_id, var_kind: symbol, name: symbol)

  rule reads_name(f, sk, n) do
    call_arg_var(caller: f, var_kind: sk, var: n)
    name_kind(sk)
  end

  rule reads_name(f, sk, n) do
    return_var(f, sk, n)
    name_kind(sk)
  end

  rule reads_name(f, sk, n) do
    process_call_var(func: f, var_kind: sk, var: n)
    name_kind(sk)
  end

  rule reads_name(f, sk, n) do
    process_message_var(func: f, var_kind: sk, var: n)
    name_kind(sk)
  end

  rule reads_name(f, sk, n) do
    process_register_var(func: f, var_kind: sk, var: n)
    name_kind(sk)
  end

  rule reads_name(f, sk, n) do
    field_store(func: f, var_kind: sk, var: n)
    name_kind(sk)
  end

  rule reads_name(f, sk, n) do
    term_update_base(func: f, var_kind: sk, var: n)
    name_kind(sk)
  end

  rule reads_name(f, sk, n) do
    process_signal_var(func: f, var_kind: sk, var: n)
    name_kind(sk)
  end

  rule reads_name(f, sk, n) do
    task_operation_var(func: f, var_kind: sk, var: n)
    name_kind(sk)
  end

  rule reads_name(f, sk, n) do
    dictionary_put(func: f, var_kind: sk, var: n)
    name_kind(sk)
  end

  rule reads_name(f, "name", n), do: unmodeled_use(func: f, var_kind: "name", var: n)

  @doc "The variable kinds a registered name may be read as."
  relation name_kind(var_kind: symbol)

  facts name_kind: [{"name"}, {"literal"}]

  rule var_points_to(func: f, var_kind: "process", var: p, object: p) do
    process_start(func: f, process: p)
    not hub_object(p)
  end

  # Follow only terms containing a process or table object, directly or through another
  # term. Every field_points_to row points to such an object or term, so it also proves
  # that its containing term is relevant.
  rule var_points_to(func: f, var_kind: "term", var: o, object: o) do
    term_allocation(func: f, term: o)
    holds_object(o)
  end

  relation holds_object(term: symbol)

  rule holds_object(o), do: field_points_to(term: o)

  rule var_points_to(func: f, var_kind: "param", var: k, object: x), do: param_points_to(f, k, x)
  # A callee's result; a factory's fresh value, and a term the callee builds, are
  # renamed where they are kept.
  rule var_points_to(func: f, var_kind: "result", var: c, object: x) do
    call_result_var(c, f, g)
    return_points_to(g, x)
    not fresh_return(g, x)
    not built_kept(c, x)
  end

  # A callee that hands its parameter back returns, at this call, what
  # this call passed it (see "Returns" below).
  rule var_points_to(func: f, var_kind: "result", var: c, object: x) do
    call_result_var(c, f, g)
    passes(g, j)
    call_arg_var(id: c, caller: f, callee: g, arg_pos: j, via: "call", var_kind: sk, var: s)
    var_points_to(func: f, var_kind: sk, var: s, object: x)
    not fresh_return(g, x)
  end

  rule var_points_to(func: f, var_kind: "result", var: c, object: x) do
    call_result_var(c, f, g)
    fresh_return(g, x)
    return_var(f, "result", c)
    not hub_object(x)
  end

  # A library call running the program's fun on elements (element_fun) answers what the
  # fun answers, its parameters included: they are the elements and accumulator this call
  # hands it, and captures, both entries of the fun (returns_all), not a caller's
  # arguments to resolve per call.
  rule var_points_to(func: f, var_kind: "result", var: c, object: x) do
    element_fun(id: c, caller: f, fun: g)
    call_result_var(c, f, g)
    returns_all(g, x)
    not fresh_return(g, x)
  end

  rule var_points_to(func: f, var_kind: "result", var: c, object: i) do
    kept_fresh(c, f, x)
    process_start(process: x)
    kept_instance(c, i)
    not hub_object(i)
  end

  # A kept `{:ok, pid}` is a term only while it holds its instance: one the
  # selective stage resolves field-insensitively (hub_objects.dl) is left to
  # that pass, as the field below is.
  rule var_points_to(func: f, var_kind: "result", var: c, object: r) do
    kept_fresh(c, f, x)
    start_term(term: x)
    kept_result(c, r)
    kept_instance(c, i)
    not hub_object(i)
  end

  rule var_points_to(func: f, var_kind: "result", var: c, object: i) do
    built_call(call: c, func: f, inst: i)
    holds_object(i)
  end

  rule var_points_to(func: f, var_kind: sk, var: n, object: p) do
    reads_name(f, sk, n)
    named_pid(n, p)
    not hub_object(p)
  end

  rule var_points_to(func: f, var_kind: "dictionary", var: k, object: x) do
    dictionary_read(func: f, key: k, putter: g, var_kind: sk, var: s)
    var_points_to(func: g, var_kind: sk, var: s, object: x)
  end

  # A helper returning a dictionary entry returns the value held by the caller's process
  # at that call.
  rule var_points_to(func: f, var_kind: "result", var: c, object: x) do
    call_result_var(c, f, g)
    returns_key(g, k)
    var_points_to(func: f, var_kind: "dictionary", var: k, object: x)
  end

  rule var_points_to(func: f, var_kind: "self", var: "self", object: p) do
    self_pid(f, p)
    not hub_object(p)
  end

  # ETS tables are allocated objects named "table <site>". They are neither processes nor
  # field-bearing terms. tables.dl uses these identities to track tables allocated by
  # :ets.new/2.
  rule var_points_to(func: f, var_kind: "table", var: t, object: t) do
    table_allocation(func: f, table: t)
    not hub_object(t)
  end

  # GenServer.call may return the reply field of any {:reply, reply, state} from the
  # server's handle_call/3, without filtering by request clause.
  rule var_points_to(func: f, var_kind: "reply", var: id, object: x) do
    message_target(id: id, func: f, api_kind: "call", process: p)
    server_process(p, m)
    function_def(func: h, mod: m, name: "handle_call", arity: 3)
    returns_all(h, t)
    term_shape(term: t, kind: "tuple", tag: ":reply")
    field_points_to(t, "{1}", x)
  end

  # A load reads a field of whatever its base points to.
  rule var_points_to(func: f, var_kind: "load", var: l, object: x) do
    load_base(func: f, load: l, field: sel, term: o)
    reads_field(o, sel, x)
  end

  @doc """
  Index field loads by their source term, so new field facts join only that term's
  loads.
  """
  relation load_base(func: func_id, load: symbol, field: symbol, term: symbol)

  rule load_base(func: f, load: l, field: sel, term: o) do
    field_load(func: f, load: l, field: sel, var_kind: bk, var: bs)
    var_points_to(func: f, var_kind: bk, var: bs, object: o)
    not shaped_load(l)
  end

  # A tuple element read past a match (field_load_match) reads the tuples
  # the match fits alone: `{:ok, x}` is no `{:error, e}`, a reply triple no
  # `{:noreply, state}`. Read from every tuple its variable points to, one
  # call's `{:cont, socket}` holds what another's `{:halt, reply, socket}`
  # holds there, and a cycle through them can join every term's fields
  # (Phoenix LiveView's full stage held 566,000 field rows; 125,000 so).
  rule load_base(func: f, load: l, field: sel, term: o) do
    field_load(func: f, load: l, field: sel, var_kind: bk, var: bs)
    field_load_match(l, tag, n)
    var_points_to(func: f, var_kind: bk, var: bs, object: o)
    fits_match(o, tag, n)
  end

  relation shaped_load(load: symbol)

  rule shaped_load(l), do: field_load_match(load: l)

  @doc """
  A tuple a match of `tag` and `arity` may have matched: one of that
  arity, or of an arity not known (0), whose tag is that one or not
  known ("").
  """
  relation fits_match(term: symbol, tag: symbol, arity: symbol)

  rule fits_match(o, tag, n) do
    field_load_match(tag: tag, arity: n)
    term_shape(term: o, kind: "tuple", tag: t, arity: a)
    (a = n) or (a = "0")
    (t = tag) or (t = "") or (tag = "")
  end

  @doc """
  A field read sees the named field and unknown-key writes. Unknown-key reads see only
  unknown-key writes, avoiding merges of every struct field. Derive results only for
  selectors the program reads.
  """
  relation reads_field(term: symbol, field: symbol, object: symbol)
  relation field_read(term: symbol, field: symbol)

  rule field_read(o, sel), do: load_base(field: sel, term: o)

  rule field_read(o, sel) do
    targets_field(func: g, field: sel)
    call_arg_var(caller: f, callee: g, via: "call", var_kind: sk, var: s)
    var_points_to(func: f, var_kind: sk, var: s, object: o)
  end

  rule reads_field(o, sel, x) do
    field_read(o, sel)
    field_points_to(o, sel, x)
  end

  rule reads_field(o, sel, x) do
    field_read(o, sel)
    term_shape(term: o, kind: "map")
    field_points_to(o, "*", x)
  end

  # Enumerating a map yields its {key, value} pairs: an element read (`[]`) of a map
  # is a pair the map stands for, `pair <map>`, its key what the map holds under `@key`
  # (keys that are not literals) and its value any other field. `**` reads any field
  # (Tuple.to_list/1).
  rule reads_field(o, "[]", p) do
    pair_map(p, o)
    holds_object(o)
  end

  rule field_points_to(p, "{0}", x) do
    pair_map(p, o)
    field_points_to(o, "@key", x)
  end

  rule field_points_to(p, "{1}", x) do
    pair_map(p, o)
    field_points_to(o, sel, x)
    sel != "@key"
  end

  rule reads_field(o, "**", x) do
    field_read(o, "**")
    field_points_to(term: o, object: x)
  end

  @doc """
  A pair's key is the field of the map it is made of: a read of its value
  under a key (`opts[:key]`, a match of `{:key, v}`) reads the map's field
  under that key, or under one not known, not the pair's every value.
  Read whole, every lookup in a map read every field of it, and of every
  map its source points to.
  """
  relation keyed_pair_load(func: func_id, load: symbol, map: symbol, field: symbol)

  rule keyed_pair_load(func: f, load: l, map: o, field: tag) do
    field_load(func: f, load: l, field: "{1}", var_kind: bk, var: bs)
    field_load_match(l, tag, "2")
    tag != ""
    var_points_to(func: f, var_kind: bk, var: bs, object: p)
    pair_map(p, o)
  end

  @doc "The pair a map's enumeration yields, named here alone."
  relation pair_map(pair: symbol, map: symbol)

  rule pair_map("pair " <> o, o) do
    field_read(o, "[]")
    term_shape(term: o, kind: "map")
  end

  rule var_points_to(func: f, var_kind: "load", var: l, object: x) do
    keyed_pair_load(func: f, load: l, map: o, field: sel)
    field_points_to(o, sel, x)
  end

  rule var_points_to(func: f, var_kind: "load", var: l, object: x) do
    keyed_pair_load(func: f, load: l, map: o)
    field_points_to(o, "*", x)
  end

  rule field_points_to(o, sel, x) do
    field_store(func: f, term: o, field: sel, var_kind: sk, var: s)
    var_points_to(func: f, var_kind: sk, var: s, object: x)
  end

  # A kept `{:ok, pid}` holds its own instance.
  rule field_points_to(r, "{1}", i) do
    kept_fresh(site: c, object: x)
    start_term(term: x)
    kept_result(c, r)
    kept_instance(c, i)
    not hub_object(i)
  end

  @doc """
  The instance a kept start holds, named by the start's call site. A relation of
  its own so the negation above reads a column, not a computed value, and so
  every rule names the instance alike.
  """
  relation kept_instance(call: instr_id, instance: symbol)

  rule kept_instance(c, "start " <> c), do: kept_fresh(site: c)

  @doc "The `{:ok, pid}` a kept start answers, named by the start's call site."
  relation kept_result(call: instr_id, result: symbol)

  rule kept_result(c, "result " <> c) do
    kept_fresh(site: c, object: x)
    start_term(term: x)
  end

  # An update keeps the fields it does not set; a cons cell's tail holds
  # the rest of the elements.
  rule field_points_to(o, sel, x) do
    update_keeps(o, b, sel)
    field_points_to(b, sel, x)
  end

  @doc """
  The fields an update keeps of its base, by selector: negated per
  selector, before the base's values join, rather than per value held
  there. Negated after the join, the engine held every value the base's
  fields held to check it: on Ash's deps 4.8 million rows, a fifth of
  the full stage's.
  """
  relation update_keeps(term: symbol, base: symbol, field: symbol)

  rule update_keeps(o, b, sel) do
    update_base(o, b)
    field_selector(b, sel)
    not term_update_overwrites(o, sel)
  end

  relation field_selector(term: symbol, field: symbol)

  rule field_selector(o, sel), do: field_points_to(term: o, field: sel)

  @doc """
  The term an update copies the fields it does not set from: one of its
  own kind, a map's base a map and a cons cell's tail a list, as it is
  when the update runs (`%{m | k: v}` and `Map.put/3` raise on anything
  else). What its source points to may be of every kind, where a
  parameter or a field merges the terms of unrelated callers; copied,
  every field of each of them would hold what all the others hold,
  tuple elements in a map, a struct's fields in a list.
  """
  relation update_base(term: symbol, base: symbol)

  rule update_base(o, b) do
    term_update_base(func: f, term: o, var_kind: bk, var: bs)
    var_points_to(func: f, var_kind: bk, var: bs, object: b)
    term_allocation(func: f, term: o, shape: kind)
    term_kind(b, kind)
  end

  @doc "A term's kind: a map, a tuple or a list."
  relation term_kind(term: symbol, kind: symbol)

  rule term_kind(o, kind), do: term_shape(term: o, kind: kind)

  # ── Built terms ─────────────────────────────────────────────────────
  #
  # A helper that builds a term from its parameters and hands it back (a
  # `maybe_put/3` around `Map.put/3`, a protocol message's constructor) is
  # one term to the rules above, holding what every caller handed it: a
  # caller reading a field of what it got back reads every other caller's
  # values, and each term it builds of those holds them all, so the terms
  # grow with the square of the calls (ex_mcp's map helpers took field_points_to
  # past the budget, even selective). A call that keeps such a term, as
  # kept_fresh keeps a factory's pid, gets an instance of its own, `built
  # <call> <term>`: a field the helper fills from its parameter holds what
  # that call passed there, through any helper that hands the term on as
  # its own result; one filled from anything else holds what that source
  # points to where it is, as the term itself does. The term the helper
  # builds stays, holding every call's values, for what reads it without a
  # call: the helper itself, a fun's answer to a library call (element_fun),
  # a callback's return.

  @doc """
  A term `func` builds, or a callee hands it, and `func` returns. A
  factory's start (fresh_return) and a task's handle keep their identity.
  """
  relation built_return(func: func_id, term: symbol)

  rule built_return(g, o) do
    return_var(g, "term", o)
    not start_term(term: o)
    not process_start(id: o)
  end

  # A fun's answer to a library call the function returns stays the fun's
  # term: the library hands the fun nothing a call site of this function
  # passed, so an instance per call would hold nothing.
  rule built_return(g, o) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    not element_fun(id: c, caller: g, fun: h)
    built_return(h, o)
  end

  @doc """
  Field `sel` of `obj`, as `func` returns it, holds `func`'s parameter `pos`;
  built_local, what a source holds in `home`.
  """
  relation built_param(func: func_id, term: symbol, field: symbol, pos: symbol)

  relation built_local(
             func: func_id,
             term: symbol,
             field: symbol,
             home: func_id,
             var_kind: symbol,
             var: symbol
           )

  rule built_param(func: g, term: o, field: sel, pos: j) do
    built_return(g, o)
    field_store(func: g, term: o, field: sel, var_kind: "param", var: j)
  end

  rule built_param(func: g, term: o, field: sel, pos: j) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    built_param(func: h, term: o, field: sel, pos: i)
    call_arg_var(id: c, caller: g, callee: h, arg_pos: i, via: "call", var_kind: "param", var: j)
  end

  rule built_local(func: g, term: o, field: sel, home: g, var_kind: sk, var: s) do
    built_return(g, o)
    field_store(func: g, term: o, field: sel, var_kind: sk, var: s)
    sk != "param"
  end

  rule built_local(func: g, term: o, field: sel, home: g, var_kind: sk, var: s) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    built_param(func: h, term: o, field: sel, pos: i)
    call_arg_var(id: c, caller: g, callee: h, arg_pos: i, via: "call", var_kind: sk, var: s)
    sk != "param"
  end

  rule built_local(func: g, term: o, field: sel, home: home, var_kind: sk, var: s) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    built_local(func: h, term: o, field: sel, home: home, var_kind: sk, var: s)
  end

  @doc """
  The base an update `func` returns copies the fields it does not set
  from: `func`'s parameter `pos`, or a source in `home`.
  """
  relation built_base_param(func: func_id, term: symbol, pos: symbol)

  relation built_base_local(
             func: func_id,
             term: symbol,
             home: func_id,
             var_kind: symbol,
             var: symbol
           )

  rule built_base_param(g, o, j) do
    built_return(g, o)
    term_update_base(func: g, term: o, var_kind: "param", var: j)
  end

  rule built_base_param(g, o, j) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    built_base_param(h, o, i)
    call_arg_var(id: c, caller: g, callee: h, arg_pos: i, via: "call", var_kind: "param", var: j)
  end

  rule built_base_local(func: g, term: o, home: g, var_kind: sk, var: s) do
    built_return(g, o)
    term_update_base(func: g, term: o, var_kind: sk, var: s)
    sk != "param"
  end

  rule built_base_local(func: g, term: o, home: g, var_kind: sk, var: s) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    built_base_param(h, o, i)
    call_arg_var(id: c, caller: g, callee: h, arg_pos: i, via: "call", var_kind: sk, var: s)
    sk != "param"
  end

  rule built_base_local(func: g, term: o, home: home, var_kind: sk, var: s) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    built_base_local(func: h, term: o, home: home, var_kind: sk, var: s)
  end

  @doc """
  The call `call` in `func` keeps `obj` that `callee` returns, as the
  instance `inst`. A call `func` returns hands the term on instead, to
  be kept further up; a library call running a fun hands the fun no
  arguments of its own, its answer the term itself (returns_all).
  """
  relation built_call(call: instr_id, func: func_id, callee: func_id, term: symbol, inst: symbol)

  rule built_call(call: c, func: f, callee: g, term: o, inst: "built " <> c <> " " <> o) do
    call_result_var(c, f, g)
    built_return(g, o)
    not return_var(f, "result", c)
    not element_fun(id: c, caller: f, fun: g)
  end

  relation built_kept(call: instr_id, term: symbol)

  rule built_kept(c, o), do: built_call(call: c, term: o)

  rule field_points_to(i, sel, x) do
    built_call(call: c, func: f, callee: g, term: o, inst: i)
    built_param(func: g, term: o, field: sel, pos: j)
    call_arg_var(id: c, caller: f, callee: g, arg_pos: j, via: "call", var_kind: sk, var: s)
    var_points_to(func: f, var_kind: sk, var: s, object: x)
  end

  rule field_points_to(i, sel, x) do
    built_call(callee: g, term: o, inst: i)
    built_local(func: g, term: o, field: sel, home: h, var_kind: sk, var: s)
    var_points_to(func: h, var_kind: sk, var: s, object: x)
  end

  @doc """
  An instance's base, and the fields it keeps of it: those its term does
  not set.
  """
  relation built_base(inst: symbol, term: symbol, base: symbol)

  rule built_base(i, o, b) do
    built_call(call: c, func: f, callee: g, term: o, inst: i)
    built_base_param(g, o, j)
    call_arg_var(id: c, caller: f, callee: g, arg_pos: j, via: "call", var_kind: sk, var: s)
    var_points_to(func: f, var_kind: sk, var: s, object: b)
    term_allocation(func: g, term: o, shape: kind)
    term_kind(b, kind)
  end

  rule built_base(i, o, b) do
    built_call(callee: g, term: o, inst: i)
    built_base_local(func: g, term: o, home: h, var_kind: sk, var: s)
    var_points_to(func: h, var_kind: sk, var: s, object: b)
    term_allocation(func: g, term: o, shape: kind)
    term_kind(b, kind)
  end

  rule update_keeps(i, b, sel) do
    built_base(i, o, b)
    field_selector(b, sel)
    not term_update_overwrites(o, sel)
  end

  @doc """
  A term's shape: its construction's, an instance's its term's, or the
  shape a rule gives a term it names (a map's pair, whose tag `@pair` fits
  no tagged match, which reads it by its key; a kept start's `{:ok, pid}`).
  """
  relation term_shape(term: symbol, kind: symbol, tag: symbol, arity: symbol)

  rule term_shape(term: o, kind: kind, tag: tag, arity: n) do
    term_allocation(term: o, shape: kind, tag: tag, arity: n)
  end

  rule term_shape(term: i, kind: kind, tag: tag, arity: n) do
    built_call(term: o, inst: i)
    term_allocation(term: o, shape: kind, tag: tag, arity: n)
  end

  rule term_shape(term: p, kind: "tuple", tag: "@pair", arity: "2"), do: pair_map(pair: p)
  rule term_shape(term: r, kind: "tuple", tag: ":ok", arity: "2"), do: kept_result(result: r)

  # Fresh returns
  #
  # Keep unchanged returned parameters in `passes`, resolving them against each caller's
  # argument. `return_points_to` contains other values. Split forwarded callee results the
  # same way to avoid mixing one caller's argument into every other's result.
  rule return_points_to(g, x) do
    return_var(g, k, s)
    k != "param"
    k != "result"
    k != "dictionary"
    var_points_to(func: g, var_kind: k, var: s, object: x)
  end

  rule return_points_to(g, x) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    return_points_to(h, x)
  end

  # Returning what a library call running a fun answers returns what that call resolves
  # to here, the fun's parameters included (var_points_to above).
  rule return_points_to(g, x) do
    return_var(g, "result", c)
    element_fun(id: c, caller: g)
    var_points_to(func: g, var_kind: "result", var: c, object: x)
  end

  # What the callee allocated while it ran (fresh_return) is the caller's
  # result by whichever of these rules it also arrives.
  rule return_points_to(g, x) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    fresh_return(h, x)
  end

  rule return_points_to(g, x) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    passes(h, i)
    call_arg_var(id: c, caller: g, callee: h, arg_pos: i, via: "call", var_kind: sk, var: s)
    sk != "param"
    var_points_to(func: g, var_kind: sk, var: s, object: x)
  end

  @doc """
  `func` may return its parameter `pos` as it was passed: directly, or
  as a callee's result that hands back what `func` passed it there.
  """
  relation passes(func: func_id, pos: symbol)

  rule passes(g, j), do: return_var(g, "param", j)

  rule passes(g, j) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    passes(h, i)
    call_arg_var(id: c, caller: g, callee: h, arg_pos: i, via: "call", var_kind: "param", var: j)
  end

  @doc """
  All returned values, including forwarded parameters. This also models callback
  results whose arguments are supplied by the runtime.
  """
  relation returns_all(func: func_id, object: symbol)

  rule returns_all(g, x), do: return_points_to(g, x)

  rule returns_all(g, x) do
    passes(g, j)
    param_points_to(g, j, x)
  end

  rule returns_all(g, x) do
    returns_key(g, k)
    var_points_to(func: g, var_kind: "dictionary", var: k, object: x)
  end

  @doc """
  `entry_points_to` contains runtime-supplied arguments: init, spawn, child-spec, closure
  captures, callback state, and messages. `param_points_to` also includes ordinary callers.
  Resolve callback and spawned-body uses against entry arguments rather than lifting
  them to runtime machinery.
  """
  relation entry_points_to(func: symbol, pos: symbol, object: symbol)

  rule entry_points_to(g, k, x) do
    entry_arg(caller: f, func: g, pos: k, var_kind: sk, var: s)
    var_points_to(func: f, var_kind: sk, var: s, object: x)
  end

  @doc """
  Process-start arguments passed to entry functions. Keep these non-call call_arg_var rows
  separate from ordinary call arguments.
  """
  relation entry_arg(caller: func_id, func: func_id, pos: symbol, var_kind: symbol, var: symbol)

  rule entry_arg(caller: f, func: g, pos: k, var_kind: sk, var: s) do
    call_arg_var(caller: f, callee: g, arg_pos: k, via: via, var_kind: sk, var: s)
    via != "call"
  end

  rule param_points_to(g, k, x), do: entry_points_to(g, k, x)

  rule param_points_to(g, k, x) do
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", var_kind: sk, var: s)
    var_points_to(func: f, var_kind: sk, var: s, object: x)
  end

  # A registration (register/2, :global.register_name/2, Registry.register/3,
  # or a start with a literal name) stores the pid it resolves to.
  rule named_pid(n, p) do
    process_register_var(func: f, name: n, var_kind: k, var: s)
    var_points_to(func: f, var_kind: k, var: s, object: p)
    process(p)
  end

  # A name registered by a start names every instance of it.
  rule named_pid(n, i) do
    named_pid(n, b)
    instance(i, b)
    i != b
  end

  # A child spec's `name:` names the child it starts.
  rule named_pid(n, p) do
    supervisor_child_name(s, pos, n)
    supervisor_child(supervisor: s, position: pos, child_mod: m)
    supervised_process(p, s, pos)
    behaves_as(m, "GenServer")
  end

  @doc """
  Fallback to named_process for unresolved names. Its module-level assumption can
  misattribute Process.register calls that register another process's PID.
  """
  relation resolved_name(name: symbol)

  rule resolved_name(n), do: process_register_var(name: n)
  rule resolved_name(n), do: supervisor_child_name(name: n)

  rule named_pid(n, p) do
    named_process(mod, n)
    not resolved_name(n)
    server_process(p, mod)
  end

  # Process-dictionary points-to
  #
  # A literal-key read may see puts from functions sharing a same-process caller or
  # callbacks of one module. Order and erases are ignored here; dictionary.dl handles
  # ordering. Shared code can merge different processes' values.
  # External puts, computed keys, applies, and separate APIs used sequentially by an
  # unseen caller are not connected.

  @doc """
  A helper returning a dictionary key is resolved at each call in the caller's process,
  like a forwarded parameter. Keep it out of shared `return_points_to` so server and
  external callers do not inherit each other's dictionary values.
  """
  relation returns_key(func: func_id, key: symbol)

  rule returns_key(g, k), do: return_var(g, "dictionary", k)

  rule returns_key(g, k) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    returns_key(h, k)
  end

  @doc """
  A dictionary read of `key` in `func`, and each put of it the same
  process may make, in `putter`, of the source (sk, s).
  """
  relation dictionary_read(
             func: func_id,
             key: symbol,
             putter: func_id,
             var_kind: symbol,
             var: symbol
           )

  rule dictionary_read(func: f, key: k, putter: g, var_kind: sk, var: s) do
    reads_dictionary(f, k)
    dictionary_put(func: g, key: k, var_kind: sk, var: s)
    shares_dictionary(f, g)
  end

  @doc """
  The dict sources each function reads, so the rules resolving them are
  bound by the function that uses them.
  """
  relation reads_dictionary(func: func_id, key: symbol)

  rule reads_dictionary(f, k), do: call_arg_var(caller: f, var_kind: "dictionary", var: k)
  rule reads_dictionary(f, k), do: return_var(f, "dictionary", k)
  rule reads_dictionary(f, k), do: process_call_var(func: f, var_kind: "dictionary", var: k)
  rule reads_dictionary(f, k), do: process_message_var(func: f, var_kind: "dictionary", var: k)
  rule reads_dictionary(f, k), do: process_register_var(func: f, var_kind: "dictionary", var: k)
  rule reads_dictionary(f, k), do: field_store(func: f, var_kind: "dictionary", var: k)
  rule reads_dictionary(f, k), do: term_update_base(func: f, var_kind: "dictionary", var: k)
  rule reads_dictionary(f, k), do: process_signal_var(func: f, var_kind: "dictionary", var: k)
  rule reads_dictionary(f, k), do: field_load(func: f, var_kind: "dictionary", var: k)
  rule reads_dictionary(f, k), do: table_use(func: f, var_kind: "dictionary", var: k)
  rule reads_dictionary(f, k), do: dictionary_put(func: f, var_kind: "dictionary", var: k)
  rule reads_dictionary(f, k), do: task_operation_var(func: f, var_kind: "dictionary", var: k)
  rule reads_dictionary(f, k), do: unmodeled_use(func: f, var_kind: "dictionary", var: k)

  rule reads_dictionary(f, k) do
    call_result_var(func: f, callee: g)
    returns_key(g, k)
  end

  # Seed same-process dictionary reachability from reads and writes whose keys have a
  # corresponding write or read elsewhere.
  instance dict_stack = SameProcessReach

  rule dict_stack.seed(f, f) do
    reads_dictionary(f, k)
    dictionary_put(key: k)
  end

  rule dict_stack.seed(g, g) do
    dictionary_put(func: g, key: k)
    reads_dictionary(key: k)
  end

  @doc """
  `func` and other may share a process dictionary if one stack reaches both or they are
  callbacks of the same module.
  """
  relation shares_dictionary(func: func_id, other: func_id)

  rule shares_dictionary(f, g) do
    reads_dictionary(f, k)
    dictionary_put(func: g, key: k)
    dict_stack.reaches(a, f)
    dict_stack.reaches(a, g)
  end

  rule shares_dictionary(f, g) do
    reads_dictionary(f, k)
    dictionary_put(func: g, key: k)
    dict_stack.reaches(a, f)
    process_entry(m, a)
    process_entry(m, b)
    dict_stack.reaches(b, g)
  end

  # ── Who runs a function ─────────────────────────────────────────────

  @doc """
  self() resolves to the server or spawned process running the function and propagates
  along its own stack. Exclude spawned, stored, or deferred fun execution. Traverse
  only paths leading to a self() use.
  """
  relation self_pid(func: symbol, process: symbol)

  rule self_pid(f, p) do
    process_entry(m, f)
    server_process(p, m)
  end

  rule self_pid(f, p) do
    instance(p, b)
    process_start(process: b, kind: "spawn", runs: f)
  end

  rule self_pid(g, p) do
    self_pid(f, p)
    same_process_call(f, g)
    self_relevant(g)
  end

  @doc """
  Call edges that execute on the caller's stack. Exclude closure creation and function
  arguments started elsewhere.
  """
  relation same_process_call(caller: func_id, callee: symbol)

  rule same_process_call(f, g) do
    call_edge(f, g)
    not runs_elsewhere(f, g)
  end

  relation reads_self(func: func_id)

  rule reads_self(f), do: call_arg_var(caller: f, var_kind: "self")
  rule reads_self(f), do: return_var(func: f, var_kind: "self")
  rule reads_self(f), do: process_call_var(func: f, var_kind: "self")
  rule reads_self(f), do: process_message_var(func: f, var_kind: "self")
  rule reads_self(f), do: process_register_var(func: f, var_kind: "self")
  rule reads_self(f), do: field_store(func: f, var_kind: "self")
  rule reads_self(f), do: term_update_base(func: f, var_kind: "self")
  rule reads_self(f), do: process_signal_var(func: f, var_kind: "self")

  relation self_relevant(func: func_id)

  rule self_relevant(f), do: reads_self(f)

  rule self_relevant(f) do
    same_process_call(f, g)
    self_relevant(g)
  end

  # ── A GenServer's state ─────────────────────────────────────────────

  @doc """
  Callback return tuples supply the state for the next handler or terminate/2. Select
  the state field from ok, reply, noreply and stop tuples, including forms with
  trailing timeout or continue values.
  """
  relation state_out(mod: symbol, func: func_id)
  relation state_in(mod: symbol, func: func_id, pos: symbol)
  relation state_slot(tag: symbol, arity: symbol, field: symbol)

  facts state_slot: [
          {":ok", "2", "{1}"},
          {":ok", "3", "{1}"},
          {":reply", "3", "{2}"},
          {":reply", "4", "{2}"},
          {":noreply", "2", "{1}"},
          {":noreply", "3", "{1}"},
          {":stop", "3", "{2}"},
          {":stop", "4", "{3}"}
        ]

  rule state_out(m, f) do
    behaves_as(m, "GenServer")
    function_def(func: f, mod: m, name: "init", arity: 1)
  end

  # terminate/2's return goes nowhere: no callback is called with it.
  rule state_out(m, f) do
    state_in(mod: m, func: f)
    not function_def(func: f, mod: m, name: "terminate", arity: 2)
  end

  rule state_in(m, f, "2") do
    behaves_as(m, "GenServer")
    function_def(func: f, mod: m, name: "handle_call", arity: 3)
  end

  rule state_in(m, f, "1") do
    behaves_as(m, "GenServer")
    function_def(func: f, mod: m, name: name, arity: 2)

    (name = "handle_cast") or (name = "handle_info") or (name = "handle_continue") or
      (name = "terminate")
  end

  @doc "A term the server may hold as its state."
  relation state_points_to(mod: symbol, object: symbol)

  rule state_points_to(m, x) do
    state_out(m, g)
    returns_all(g, t)
    term_shape(term: t, kind: "tuple", tag: tag, arity: n)
    state_slot(tag, n, sel)
    field_points_to(t, sel, x)
  end

  rule entry_points_to(f, k, x) do
    state_in(m, f, k)
    state_points_to(m, x)
  end

  # ── What the pids reach ─────────────────────────────────────────────

  @doc """
  Parameter-based process targets

  Summarize target parameters or their immediate fields and resolve them at each
  caller, preserving caller-specific dependencies and anchors. Summaries support
  arbitrary helper depth; nested fields fall back to context-insensitive resolution.
  Runtime entry arguments use `entry_points_to` locally because process machinery is not a
  waiting caller.
  """
  relation targets_param(func: func_id, pos: symbol, api_kind: symbol, site: instr_id)

  relation targets_field(
             func: func_id,
             pos: symbol,
             field: symbol,
             api_kind: symbol,
             site: instr_id
           )

  @doc """
  Everything that goes to a process: a call, cast or send (process_call_var),
  an exit signal, a monitor or a link (process_signal_var).
  """
  relation pid_use(id: instr_id, func: func_id, kind: symbol, var_kind: symbol, var: symbol)

  rule pid_use(id: id, func: f, kind: kind, var_kind: sk, var: s) do
    process_call_var(id: id, func: f, api_kind: kind, var_kind: sk, var: s)
  end

  rule pid_use(id: id, func: f, kind: kind, var_kind: sk, var: s) do
    process_signal_var(id: id, func: f, signal: kind, var_kind: sk, var: s)
  end

  rule targets_param(func: g, pos: k, api_kind: kind, site: id) do
    pid_use(id: id, func: g, kind: kind, var_kind: "param", var: k)
  end

  rule targets_param(func: f, pos: j, api_kind: kind, site: id) do
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", var_kind: "param", var: j)
    targets_param(func: g, pos: k, api_kind: kind, site: id)
  end

  rule targets_field(func: g, pos: k, field: sel, api_kind: kind, site: id) do
    pid_use(id: id, func: g, kind: kind, var_kind: "load", var: l)
    field_load(func: g, load: l, field: sel, var_kind: "param", var: k)
  end

  rule targets_field(func: f, pos: j, field: sel, api_kind: kind, site: id) do
    call_arg_var(caller: f, callee: g, arg_pos: k, via: "call", var_kind: "param", var: j)
    targets_field(func: g, pos: k, field: sel, api_kind: kind, site: id)
  end

  @doc """
  A load whose base is a parameter: resolved through its summary, not in
  place (unless the parameter is an entry's).
  """
  relation param_load(func: func_id, load: symbol)

  rule param_load(f, l), do: field_load(func: f, load: l, var_kind: "param")

  @doc "A field of what a source points to, a map's unknown-key field included."
  relation var_field_points_to(
             func: func_id,
             var_kind: symbol,
             var: symbol,
             field: symbol,
             object: symbol
           )

  rule var_field_points_to(func: f, var_kind: sk, var: s, field: sel, object: x) do
    targets_field(func: g, field: sel)
    call_arg_var(caller: f, callee: g, via: "call", var_kind: sk, var: s)
    var_points_to(func: f, var_kind: sk, var: s, object: o)
    reads_field(o, sel, x)
  end

  @doc """
  A call, cast, send, exit, monitor, link, or unlink targeting proc. `site` is the
  actual use; `anchor` is func's call into a helper, or the site itself. The stage
  exports calls/casts/sends as process_call and signals as process_signal; signals.dl
  combines them.
  """
  relation process_call(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             api_kind: symbol,
             process: symbol
           )

  # A target `func` resolves itself.
  rule process_call(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, var_kind: sk, var: s)
    sk != "param"
    sk != "load"
    var_points_to(func: f, var_kind: sk, var: s, object: p)
    process(p)
  end

  rule process_call(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, var_kind: "load", var: l)
    not param_load(f, l)
    var_points_to(func: f, var_kind: "load", var: l, object: p)
    process(p)
  end

  # A field read from a source other than a parameter.
  rule process_call(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, var_kind: "load", var: l)
    field_load(func: f, load: l, var_kind: bk)
    bk != "param"
    load_base(func: f, load: l, field: sel, term: o)
    reads_field(o, sel, p)
    process(p)
  end

  # An entry's own parameter, or a field of it.
  rule process_call(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, var_kind: "param", var: k)
    entry_points_to(f, k, p)
    process(p)
  end

  rule process_call(func: f, anchor: id, site: id, api_kind: kind, process: p) do
    pid_use(id: id, func: f, kind: kind, var_kind: "load", var: l)
    field_load(func: f, load: l, field: sel, var_kind: "param", var: k)
    entry_points_to(f, k, o)
    load_base(func: f, load: l, field: sel, term: o)
    reads_field(o, sel, p)
    process(p)
  end

  # A helper's parameter, resolved at the caller that knows the pid.
  rule process_call(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", var_kind: sk, var: s)
    sk != "param"
    targets_param(func: g, pos: k, api_kind: kind, site: id)
    var_points_to(func: f, var_kind: sk, var: s, object: p)
    process(p)
  end

  rule process_call(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", var_kind: "param", var: j)
    targets_param(func: g, pos: k, api_kind: kind, site: id)
    entry_points_to(f, j, p)
    process(p)
  end

  # A helper reading a field of its parameter: the caller's term's field.
  rule process_call(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", var_kind: sk, var: s)
    sk != "param"
    targets_field(func: g, pos: k, field: sel, api_kind: kind, site: id)
    var_field_points_to(func: f, var_kind: sk, var: s, field: sel, object: p)
    process(p)
  end

  rule process_call(func: f, anchor: a, site: id, api_kind: kind, process: p) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", var_kind: "param", var: j)
    targets_field(func: g, pos: k, field: sel, api_kind: kind, site: id)
    entry_points_to(f, j, o)
    reads_field(o, sel, p)
    process(p)
  end

  @doc """
  The call, cast or send at `id` in `func` may target `proc`, whoever
  supplies it.
  """
  relation call_site_target(id: instr_id, func: func_id, api_kind: symbol, process: symbol)

  rule call_site_target(id: id, func: g, api_kind: kind, process: p) do
    process_call(site: id, api_kind: kind, process: p)
    process_call_var(id: id, func: g, api_kind: kind)
  end

  @doc """
  Resolve destinations of call/cast/send messages and call replies. The selective stage
  may use field-insensitive targets for hub objects; see hub_objects.dl.
  """
  relation message_target(id: instr_id, func: func_id, api_kind: symbol, process: symbol)

  rule message_target(id: id, func: g, api_kind: kind, process: p) do
    call_site_target(id: id, func: g, api_kind: kind, process: p)
  end

  @doc """
  A synchronous call provably targets its own process, by self() or a name held
  exclusively by that module's servers. gen exits with calling_self.
  """
  relation self_call(func: func_id, site: instr_id)

  rule self_call(f, id) do
    process_call_var(id: id, func: f, api_kind: "call", var_kind: "self", var: "self")
  end

  # self() handed to a helper that calls its parameter: the call into the
  # helper, in the function that owns the self().
  rule self_call(f, a) do
    call_arg_var(id: a, caller: f, callee: g, arg_pos: k, via: "call", var_kind: "self")
    targets_param(func: g, pos: k, api_kind: "call")
  end

  relation named_module(name: symbol, mod: symbol)

  rule named_module(n, m) do
    named_pid(n, p)
    server_process(p, m)
  end

  relation named_otherwise(name: symbol, mod: symbol)

  rule named_otherwise(n, m) do
    named_module(n, m)
    named_pid(n, p)
    not server_process(p, m)
  end

  rule self_call(f, id) do
    process_call_var(id: id, func: f, api_kind: "call", var_kind: sk, var: n)
    name_kind(sk)
    process_entry(m, f)
    named_module(n, m)
    not named_otherwise(n, m)
  end

  # ── Messages ────────────────────────────────────────────────────────

  @doc """
  A call, cast or send passes its message to the resolved server handler's first
  parameter. Match the message and target from the same call site.
  """
  relation message_handler(api_kind: symbol, name: symbol, arity: number)

  facts message_handler: [
          {"call", "handle_call", 3},
          {"cast", "handle_cast", 2},
          {"info", "handle_info", 2}
        ]

  rule entry_points_to(h, "0", x) do
    process_message_var(id: id, func: f, api_kind: kind, var_kind: sk, var: s)
    var_points_to(func: f, var_kind: sk, var: s, object: x)
    message_target(id: id, func: f, api_kind: kind, process: p)
    server_process(p, m)
    message_handler(kind, name, arity)
    function_def(func: h, mod: m, name: name, arity: arity)
  end

  @doc """
  gen_statem data flow. Return tuples supply data for the next state function or
  terminate/3. Handle ok, next_state, keep_state, repeat_state, stop and stop_and_reply
  forms, including optional actions.
  """
  relation statem_data_slot(tag: symbol, arity: symbol, field: symbol)

  facts statem_data_slot: [
          {":ok", "3", "{2}"},
          {":ok", "4", "{2}"},
          {":next_state", "3", "{2}"},
          {":next_state", "4", "{2}"},
          {":keep_state", "2", "{1}"},
          {":keep_state", "3", "{1}"},
          {":repeat_state", "2", "{1}"},
          {":repeat_state", "3", "{1}"},
          {":stop", "3", "{2}"},
          {":stop_and_reply", "4", "{3}"}
        ]

  relation statem_data_out(mod: symbol, func: symbol)

  rule statem_data_out(m, f) do
    statem_process(m)
    function_def(func: f, mod: m, name: "init", arity: 1)
  end

  rule statem_data_out(m, f), do: statem_event_clause(mod: m, func: f)

  @doc """
  State functions take (event_type, content, data); handle_event/4 takes
  (event_type, content, state, data); terminate/3 (reason, state, data).
  """
  relation statem_data_in(mod: symbol, func: func_id, pos: symbol)

  rule statem_data_in(m, f, "2") do
    statem_event_clause(mod: m, func: f)
    function_def(func: f, mod: m, arity: 3)
  end

  rule statem_data_in(m, f, "3") do
    statem_event_clause(mod: m, func: f)
    function_def(func: f, mod: m, name: "handle_event", arity: 4)
  end

  rule statem_data_in(m, f, "2") do
    statem_process(m)
    function_def(func: f, mod: m, name: "terminate", arity: 3)
  end

  relation statem_data_points_to(mod: symbol, object: symbol)

  rule statem_data_points_to(m, x) do
    statem_data_out(m, g)
    returns_all(g, t)
    term_shape(term: t, kind: "tuple", tag: tag, arity: n)
    statem_data_slot(tag, n, sel)
    field_points_to(t, sel, x)
  end

  rule entry_points_to(f, k, x) do
    statem_data_in(m, f, k)
    statem_data_points_to(m, x)
  end

  # A call, cast or send to a gen_statem is an event: its message is the
  # state function's content, the second parameter.
  rule entry_points_to(h, "1", x) do
    process_message_var(id: id, func: f, api_kind: kind, var_kind: sk, var: s)
    var_points_to(func: f, var_kind: sk, var: s, object: x)
    message_target(id: id, func: f, api_kind: kind, process: p)
    server_process(p, m)
    statem_event_clause(mod: m, func: h)
  end
end
