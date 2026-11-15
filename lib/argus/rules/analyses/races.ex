defmodule Argus.Rules.Analyses.Races do
  @moduledoc """
  Check-then-act races on process names, ETS rows, and Mnesia records, plus ETS
  publication-order races and deletes by key that take other processes' rows. A finding
  requires a conflicting concurrent operation and a harmful result that no serial
  ordering produces.
  `CheckThenAct` follows dependent checks and acts across functions. `EtsTable`
  provides shared table identity. One `RunsConcurrently` instance classifies the
  processes running all candidate pairs and writes. See
  docs/analyses/races.md#interference-model and
  Christakis and Sagonas, PADL 2010.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.ProcessStatem
  include Argus.Rules.Clientlib.RequestEntry
  include Argus.Rules.Clientlib.Concurrency
  include Argus.Rules.Clientlib.CheckThenAct
  include Argus.Rules.Clientlib.Specs
  include Argus.Rules.Clientlib.Tables
  include Argus.Rules.Clientlib.Order
  include Argus.Rules.Clientlib.Dictionary
  include Argus.Rules.Clientlib.Vocabulary
  include Argus.Rules.Clientlib.Tooling
  include Argus.Rules.Clientlib.Escape

  # A finding in code only developers' tools or tests run steps down a
  # level (clientlib/tooling.dl, Argus.Findings.Tooling).
  output tooling

  instance runs = RunsConcurrently

  # Lookup followed by a name claim or release
  #
  # Two callers can both observe an unused name before either starts or registers it. An
  # unregister can also race with process exit or another unregister. Follow check/act
  # dependence across functions and match registry, source, and key. For start_child's
  # hidden name, accept a deciding nil check.
  # Suppress when the losing result or exception is handled, or when no competing process
  # can run the pair.

  instance names = CheckThenAct

  @doc """
  A lookup observes a free name and controls a claim, but another process can claim it
  first. The losing outcome is unhandled. `func` is their meeting point.
  """
  relation lookup_then_claim_race(
             func: func_id,
             lookup: instr_id,
             claim: instr_id,
             name: ProcessName
           )

  rule lookup_then_claim_race(func: func, lookup: lookup, claim: claim, name: name) do
    decides_claim(func: func, lookup: lookup, claim: claim, name: name)
    claimed_by_another_process(claim, func)
    not loser_taken(func, claim)
    not loser_dropped(func, claim)
  end

  # A process name's key and source, such as a literal or caller parameter, shared by the
  # lookup and claim.
  type ProcessName :: record(key_source: symbol, key: symbol)

  @doc """
  The lookup's absence result controls the claim, possibly across helpers. For
  start_child's hidden name, require an explicit nil check.
  """
  relation decides_claim(func: func_id, lookup: instr_id, claim: instr_id, name: ProcessName)

  rule decides_claim(func: f, lookup: c, claim: a, name: {ks, k}) do
    names.meets(f: f, c: c, a: a, ks: ks, k: k)
    name_act(act: a, api: api)
    api != "start_child"
  end

  rule decides_claim(func: f, lookup: c, claim: a, name: {ks, k}) do
    names.meets(f: f, c: c, a: a, ks: ks, k: k)
    name_lookup(id: c, checked: "checked")
  end

  # The resource is the registry: the local one (empty) or a Registry.
  rule names.check(site: c, func: f, rs: "literal", r: scope, ks: ks, k: k) do
    name_lookup(id: c, func: f, scope: scope, source: ks, key: k)
    scope != "dynamic"
  end

  rule names.check(site: c, func: f, rs: "dynamic", r: "", ks: ks, k: k) do
    name_lookup(id: c, func: f, scope: "dynamic", source: ks, key: k)
  end

  rule names.act(site: a, func: f, rs: "any", r: "", ks: "any", k: "") do
    creating_operation(id: a, func: f, api: "start_child")
  end

  rule names.act(site: a, func: f, rs: "literal", r: scope, ks: ks, k: k) do
    creating_operation(id: a, func: f, api: api, scope: scope, source: ks, key: k)
    api != "start_child"
    scope != "dynamic"
  end

  rule names.act(site: a, func: f, rs: "dynamic", r: "", ks: ks, k: k) do
    creating_operation(id: a, func: f, api: api, scope: "dynamic", source: ks, key: k)
    api != "start_child"
  end

  rule names.act(site: a, func: f, rs: "literal", r: "", ks: ks, k: k) do
    name_release(id: a, func: f, source: ks, key: k)
  end

  relation name_act(act: instr_id, func: func_id, api: symbol), inline: true

  rule name_act(a, f, api), do: creating_operation(id: a, func: f, api: api)
  rule name_act(a, f, api), do: name_release(id: a, func: f, api: api)

  @doc """
  The losing start result is compared, or its badarg is caught, at the meeting function
  or a caller receiving the result.
  """
  relation start_error_handled(func: func_id)

  rule start_error_handled(f), do: start_error_compared(func: f)

  rule start_error_handled(f) do
    call_edge(g, f)
    start_error_compared(func: g)
  end

  rule start_error_handled(f), do: rescues_argument_error(f)

  rule start_error_handled(f) do
    returns_call(g, f)
    start_error_handled(g)
  end

  @doc "The loser's outcome is taken where the pair meets or where the act is."
  relation loser_taken(meet: func_id, act: instr_id)

  rule loser_taken(f, a) do
    names.meets(f: f, a: a)
    name_act(act: a, api: api)
    api != "unregister"
    start_error_handled(f)
  end

  rule loser_taken(f, a) do
    names.meets(f: f, a: a)
    name_act(a, g, api)
    api != "unregister"
    start_error_handled(g)
  end

  rule loser_taken(f, a) do
    names.meets(f: f, a: a)
    name_act(act: a, api: "unregister")
    rescues_argument_error(f)
  end

  rule loser_taken(f, a) do
    names.meets(f: f, a: a)
    name_act(a, g, "unregister")
    rescues_argument_error(g)
  end

  @doc """
  A named start whose failure is a returned value may be safe when that result is
  ignored all the way back to the check: either winner leaves the name registered.
  Require unused results along every forwarding step. Exclude start_child,
  Registry.register, and raising APIs, whose losing outcomes have different effects.
  """
  relation act_callee(act: instr_id, callee: func_id)

  rule act_callee(a, {:mfa, m, n, ar}) do
    name_act(act: a)
    remote_call(id: a, mod: m, func: n, arity: ar)
  end

  relation act_result_read(act: instr_id)

  rule act_result_read(a) do
    name_act(act: a)
    site_depends(kind: "site", source: a)
  end

  rule act_result_read(a) do
    name_act(act: a)
    call_decided(kind: "site", source: a)
  end

  rule act_result_read(a) do
    name_act(act: a)
    call_arg_depends(kind: "site", source: a)
  end

  relation act_returned_by(act: instr_id, func: func_id)

  rule act_returned_by(a, g) do
    name_act(act: a)
    returns_depends(g, "site", a)
  end

  rule act_returned_by(a, h) do
    act_returned_by(a, g)
    returns_depends(h, "call", called)
    func_text(g, called)
  end

  relation result_used(func: func_id)

  rule result_used(g) do
    act_returned_by(func: g)
    func_text(g, called)
    site_depends(kind: "call", source: called)
  end

  rule result_used(g) do
    act_returned_by(func: g)
    func_text(g, called)
    call_decided(kind: "call", source: called)
  end

  rule result_used(g) do
    act_returned_by(func: g)
    func_text(g, called)
    call_arg_depends(kind: "call", source: called)
  end

  @doc """
  A named start's loser answer is dropped on its way back to the
  meeting function, and the program goes on by the name (above).
  """
  relation loser_dropped(meet: func_id, act: instr_id)

  rule loser_dropped(f, a) do
    names.meets(f: f, a: a)
    name_act(act: a, api: api)
    (api = "start") or (api = "start_link") or (api = "start_via")
    act_callee(a, callee)
    callee_returns(callee, "can_fail")
    not act_result_read(a)
    not act_returned_by(a, f)
    not returned_and_used(a)
  end

  relation returned_and_used(act: instr_id)

  rule returned_and_used(a) do
    act_returned_by(a, g)
    result_used(g)
  end

  rule runs.seed(f), do: names.meets(f: f)

  @doc """
  Competing name operations

  A rival may be another execution of the pair or a separate process claiming the same
  literal name in the same registry. Resolve names at the operation or at callers
  handing literals to helpers.
  """
  relation claims_name(act: instr_id, func: func_id, scope: symbol, key: symbol)

  rule claims_name(act: a, func: g, scope: scope, key: k) do
    creating_operation(id: a, func: g, api: api, scope: scope, source: "literal", key: k)
    api != "start_child"
  end

  rule claims_name(act: a, func: g, scope: "", key: k) do
    name_release(id: a, func: g, source: "literal", key: k)
  end

  # A helper claiming the name its parameter holds claims, in each caller,
  # the literals that caller hands it: its own, or ones its own callers
  # hand it through any chain of wrappers (the values stage's arg_value).
  rule claims_name(act: a, func: g, scope: scope, key: k) do
    creating_operation(id: a, func: h, api: api, scope: scope, source: "param", key: q)
    api != "start_child"
    arg_value(caller: g, callee: h, pos: q, value: k)
  end

  rule runs.seed(g), do: claims_name(func: g)

  relation pair_scope(func: func_id, act: instr_id, scope: symbol), inline: true

  rule pair_scope(f, a, scope), do: names.meets(f: f, a: a, rs: "literal", r: scope)

  @doc """
  Another process claims the pair's name while the pair's own process is
  between its lookup and its act.
  """
  relation other_claimant(func: func_id, act: instr_id)

  rule other_claimant(f, a) do
    names.meets(f: f, a: a, ks: "literal", k: k)
    pair_scope(f, a, scope)
    claims_name(act: a2, func: g, scope: scope, key: k)
    a2 != a
    runs.beside_single_process(f, g)
  end

  @doc """
  A rival can claim the name: another execution of this multi-process function, or a
  separate process claiming the same literal name.
  """
  relation claimed_by_another_process(claim: instr_id, func: func_id)

  rule claimed_by_another_process(a, f) do
    names.meets(f: f, a: a)
    not runs.single_process(f)
  end

  rule claimed_by_another_process(a, f), do: other_claimant(f, a)

  relation registry_race(
             mod: module_name,
             func: func_id,
             lookup_api: symbol,
             create_api: symbol,
             key_source: symbol,
             key: symbol,
             check: instr_id,
             act: instr_id
           )

  output registry_race

  rule registry_race(
         mod: mod,
         func: func,
         lookup_api: lookup_api,
         create_api: create_api,
         key_source: key_source,
         key: key,
         check: lookup,
         act: claim
       ) do
    lookup_then_claim_race(func: func, lookup: lookup, claim: claim, name: row)
    row = {key_source, key}
    name_lookup(id: lookup, api: lookup_api)
    name_act(act: claim, api: create_api)
    function_def(func: func, mod: mod)
  end

  # ETS read followed by a write
  #
  # Require one public-table key, a concurrent rival write, and a harm witness. Protected
  # tables have one writer. Follow checks, writes, and table parameters across functions,
  # including unnamed allocations and externally supplied tables. Atomic alternatives
  # include insert_new, update_counter, and select_replace.

  instance rows = CheckThenAct

  relation deciding_read_operation(operation: symbol)

  facts deciding_read_operation: [{"lookup"}, {"lookup_element"}, {"member"}]

  # Key matches act as lookups. Exclude select match specifications and dynamic keys
  # because their keys are not extracted.
  facts deciding_read_operation: [{"match"}, {"match_object"}]

  relation plain_write_operation(operation: symbol)

  facts plain_write_operation: [{"insert"}, {"delete"}, {"delete_object"}, {"update_element"}]

  @doc """
  Represent the operation's table as its local parameter or possible EtsTable
  identities. Translate parameters at each call to preserve caller-specific tables.
  """
  relation ets_table_ident(id: instr_id, ts: symbol, t: symbol)

  rule ets_table_ident(id, "param", to_string(p)) do
    ets_operation(id: id, table_ref: "dynamic")
    ets_operation_param(id, p)
  end

  rule ets_table_ident(id, ts, t) do
    ets_operation(id: id)
    not handed_table(id)
    race_table(id, k, t)
    table_source(k, ts)
  end

  relation handed_table(id: instr_id)

  rule handed_table(id) do
    ets_operation(id: id, table_ref: "dynamic")
    ets_operation_param(id: id)
  end

  # Tables one site makes per element
  #
  # An :ets.new/2 in a closure or comprehension body, or in a function that calls itself,
  # makes a table for each element it runs on (`Map.new(specs, fn {tag, type} -> {tag,
  # :ets.new(tag, [type, :public])} end)`), and points-to knows them all as the one site.
  # Where operations read the site's tables from two or more struct or map fields, each
  # field is a table of its own: different fields are assumed to hold different tables,
  # and one table kept under two fields is a blind spot. An operation whose table no field
  # names may touch any of them, and one tables.dl knows only by its field (the `field`
  # fallback, where points-to found no table) may touch the site's table under that field.

  @doc """
  The table an operation touches, as the races below compare tables: its EtsTable
  identity, a sliced site's tables told apart by their fields.
  """
  relation race_table(id: instr_id, kind: symbol, ident: symbol)

  rule race_table(id, k, t) do
    ets_table(id, k, t)
    k != "new"
  end

  rule race_table(id, "new", t) do
    ets_table(id, "new", t)
    not sliced_site(t)
  end

  rule race_table(id, "new", t) do
    ets_table(id, "new", n)
    operation_field(id, s)
    sliced_table(t, n, s)
  end

  rule race_table(id, "new", t) do
    ets_table(id, "new", n)
    open_field(id)
    sliced_table(ident: t, site: n)
  end

  rule race_table(id, "new", t) do
    ets_table(id: id, kind: "field")
    operation_field(id, s)
    sliced_table(ident: t, field: s)
  end

  relation table_per_element(site: instr_id)

  rule table_per_element(n) do
    ets_new(id: n, func: f)
    function_def(func: f, name: name)
    match("-.*", name)
  end

  rule table_per_element(n) do
    ets_new(id: n, func: f)
    local_call(caller: f, target: f)
  end

  @doc "The fields operations read a per-element site's tables from."
  relation site_field(site: instr_id, field: symbol)

  rule site_field(n, s) do
    ets_table(id, "new", n)
    table_per_element(n)
    ets_table_field(id, s)
  end

  relation sliced_site(site: instr_id)

  rule sliced_site(n) do
    site_field(n, s)
    site_field(n, s2)
    s != s2
  end

  @doc "The table a sliced site keeps under one field, spelled \"site field\"."
  relation sliced_table(ident: symbol, site: instr_id, field: symbol)

  rule sliced_table(n <> " " <> s, n, s) do
    sliced_site(n)
    site_field(n, s)
  end

  @doc """
  The fields an operation's table is read from: its own path's, or, for a table that is
  a parameter itself, the fields its callers read it from.
  """
  relation operation_field(id: instr_id, field: symbol)

  rule operation_field(id, s), do: ets_table_field(id, s)

  rule operation_field(id, s) do
    ets_operation(id: id, func: g)
    ets_table_path(id: id, source: "param", root: p, path: "")
    param_field(g, p, s)
  end

  @doc "An operation one of whose tables no field names."
  relation open_field(id: instr_id)

  rule open_field(id) do
    ets_operation(id: id)
    not has_table_path(id)
  end

  rule open_field(id) do
    ets_operation(id: id)
    ets_table_path(id: id, source: src, path: "")
    src != "param"
  end

  rule open_field(id) do
    ets_operation(id: id, func: g)
    ets_table_path(id: id, source: "param", root: p, path: "")
    param_open(g, p)
  end

  relation has_table_path(id: instr_id)

  rule has_table_path(id), do: ets_table_path(id: id)

  @doc """
  Table parameters of sliced sites' operations, and the parameters forwarding them:
  those param_open asks about. A field a caller reads the table from is param_field's
  (clientlib/imports.dl).
  """
  relation field_param_needed(func: func_id, pos: symbol)

  rule field_param_needed(g, p) do
    ets_operation(id: id, func: g)
    ets_table_path(id: id, source: "param", root: p, path: "")
    ets_table(id, "new", n)
    sliced_site(n)
  end

  rule field_param_needed(c, to_string(m)) do
    field_param_needed(g, p)
    call_arg_forward(caller: c, callee: g, arg_pos: n, forward_pos: m)
    p = to_string(n)
  end

  @doc """
  A caller hands the parameter something no field names, or the parameter has callers
  out of view.
  """
  relation param_open(func: func_id, pos: symbol), demand: field_param_needed(func, pos)

  rule param_open(g, p) do
    call_arg(caller: c, callee: g, arg_pos: n)
    p = to_string(n)
    not call_arg_field(caller: c, callee: g, arg_pos: n)
    not call_arg_forward(caller: c, callee: g, arg_pos: n)
  end

  rule param_open(g, p) do
    call_arg_forward(caller: c, callee: g, arg_pos: n, forward_pos: m)
    p = to_string(n)
    param_open(c, q)
    q = to_string(m)
  end

  rule param_open(g, p) do
    runs.outside_caller(g)
  end

  rule param_open(g, p) do
    not field_param_filled(g, p)
  end

  relation field_param_filled(func: func_id, pos: symbol), demand: field_param_needed(func, pos)

  rule field_param_filled(g, p) do
    call_arg(callee: g, arg_pos: n)
    p = to_string(n)
  end

  rule field_param_filled(g, p) do
    call_arg_field(callee: g, arg_pos: n)
    p = to_string(n)
  end

  rule field_param_filled(g, p) do
    call_arg_forward(callee: g, arg_pos: n)
    p = to_string(n)
  end

  @doc "A race table some site makes :public: a sliced table by its site's options."
  relation race_table_public(kind: symbol, ident: symbol)

  rule race_table_public(k, t), do: table_public(k, t)

  rule race_table_public("new", t) do
    sliced_table(ident: t, site: n)
    table_public("new", n)
  end

  rule rows.check(site: read, func: func, rs: table_kind, r: table, ks: key_kind, k: key) do
    deciding_read(read, func)

    local_table_and_key(
      operation: read,
      table_kind: table_kind,
      table: table,
      key_kind: key_kind,
      key: key
    )
  end

  rule rows.act(site: write, func: func, rs: table_kind, r: table, ks: key_kind, k: key) do
    plain_write(write, func)

    local_table_and_key(
      operation: write,
      table_kind: table_kind,
      table: table,
      key_kind: key_kind,
      key: key
    )
  end

  @doc """
  A read whose answer a caller can decide on, and a write that is not
  one of the atomic forms.
  """
  relation deciding_read(read: instr_id, func: func_id)
  relation plain_write(write: instr_id, func: func_id)

  rule deciding_read(r, f) do
    ets_operation(id: r, func: f, operation: op, kind: "read")
    deciding_read_operation(op)
  end

  rule plain_write(w, f) do
    ets_operation(id: w, func: f, operation: op, kind: "write")
    plain_write_operation(op)
  end

  @doc """
  An operation's table and key, the table in its own function's terms
  (ets_table_ident) or as clientlib/tables.dl knows it (ets_table).
  """
  relation local_table_and_key(
             operation: instr_id,
             table_kind: symbol,
             table: symbol,
             key_kind: symbol,
             key: symbol
           )

  relation table_and_key(
             operation: instr_id,
             table_kind: symbol,
             table: symbol,
             key_kind: symbol,
             key: symbol
           )

  rule local_table_and_key(operation: op, table_kind: ts, table: t, key_kind: ks, key: k) do
    ets_table_ident(op, ts, t)
    operation_key(op, ks, k)
  end

  rule table_and_key(operation: op, table_kind: tk, table: t, key_kind: ks, key: k) do
    ets_table(op, tk, t)
    operation_key(op, ks, k)
  end

  @doc """
  Use the inserted object's first element as key unless a known custom keypos selects
  element N - 1, supplied by ets_value.
  """
  relation operation_key(operation: instr_id, key_kind: symbol, key: symbol)

  rule operation_key(op, ks, k) do
    ets_key(op, ks, k)
    not keyed_past_zero(operation: op)
  end

  rule operation_key(op, ks, k) do
    keyed_past_zero(op, v)
    ets_value(id: op, pos: pos, source: ks, value: k)
    to_string(pos + 1) == v
  end

  relation keyed_past_zero(operation: instr_id, keypos: symbol)

  rule keyed_past_zero(op, v) do
    ets_operation(id: op, operation: o, kind: "write")
    ets_insert_operation(o)
    ets_table(op, tk, t)
    site_table(n, tk, t)
    ets_option(n, "keypos", v)
    v != "1"
  end

  @doc """
  ETS accessors

  A function containing one ETS operation on a named table and no other shared-state
  operation acts as an accessor. Anchor at the meeting function's direct accessor call,
  otherwise at the operation. Accessors retain normal key and harm checks; writing a
  constant without a conflicting rival is not a race.
  """
  relation ets_accessor(func: func_id, operation: instr_id, key_kind: symbol)

  rule ets_accessor(g, w, "param") do
    lone_ets_operation(g, w)
    operation_key(operation: w, key_kind: ks)
    ks != "literal"
    ks != "dynamic"
  end

  rule ets_accessor(g, w, "fixed") do
    lone_ets_operation(g, w)
    operation_key(operation: w, key_kind: "literal")
  end

  relation lone_ets_operation(func: func_id, operation: instr_id)

  rule lone_ets_operation(g, w) do
    ets_operation(id: w, func: g, table_ref: name)
    name != "dynamic"
    count(ets_operation(id: w2, func: g, table_ref: name2, operation: a, kind: b)) == 1
    not other_shared_operation(g)
  end

  relation other_shared_operation(func: func_id)

  rule other_shared_operation(g), do: mnesia_operation(func: g)
  rule other_shared_operation(g), do: name_lookup(func: g)
  rule other_shared_operation(g), do: creating_operation(func: g)
  rule other_shared_operation(g), do: name_release(func: g)

  @doc """
  Where `func` calls the accessor holding `op`: the site a lifted
  operation is reported at.
  """
  relation accessor_call(func: func_id, operation: instr_id, site: instr_id)

  rule accessor_call(f, w, c) do
    rows.meets(f: f, a: w)
    ets_accessor(func: g, operation: w)
    g != f
    function_def(func: g, mod: m, name: n, arity: a)
    call_site(id: c, caller: f, callee_mod: m, callee_func: n, arity: a)
  end

  rule accessor_call(f, r, c) do
    rows.meets(f: f, c: r)
    ets_accessor(func: g, operation: r)
    g != f
    function_def(func: g, mod: m, name: n, arity: a)
    call_site(id: c, caller: f, callee_mod: m, callee_func: n, arity: a)
  end

  @doc """
  The site a pair's operation is reported at in the function where it
  meets: the operation, or the call to the accessor holding it.
  """
  relation reported_at(func: func_id, operation: instr_id, site: instr_id),
    prefer: [by: [:func, :operation]]

  rule reported_at(f, op, c), do: accessor_call(f, op, c)
  rule reported_at(f, op, op), tier: 1, do: rows.meets(f: f, c: op)
  rule reported_at(f, op, op), tier: 1, do: rows.meets(f: f, a: op)

  @doc """
  The read controls or supplies the write on one row in `func`. Use shared `EtsTable`
  identity or the table supplied through func's parameter. Exclude dictionary fallback
  tables when func has already set the dictionary key (`skips_default`).
  """
  relation decides_write(func: func_id, read: instr_id, write: instr_id, row: EtsRow)

  rule decides_write(func: f, read: r, write: w, row: {table, ks, k}) do
    rows.meets(f: f, c: r, a: w, rs: ts, r: t, ks: ks, k: k)
    table_in(func: f, source: ts, ident: t, table: table)
    not skips_default(f, r, table)
    not skips_default(f, w, table)
  end

  @doc "The table a pair meets on in `func`, from how func's terms name it."
  relation table_in(func: func_id, source: symbol, ident: symbol, table: EtsTable)

  rule table_in(func: f, source: ts, ident: t, table: {k, t}) do
    rows.meets(f: f, rs: ts, r: t)
    table_source(k, ts)
  end

  rule table_in(func: f, source: "param", ident: p, table: {k, t}) do
    rows.meets(f: f, rs: "param", r: p)
    param_table(func: f, pos: p, kind: k, ident: t)
    not sliced_kind(k, t)
  end

  # A sliced site's table handed in as a parameter: any of its fields' tables.
  rule table_in(func: f, source: "param", ident: p, table: {"new", t}) do
    rows.meets(f: f, rs: "param", r: p)
    param_table(func: f, pos: p, kind: "new", ident: n)
    sliced_table(ident: t, site: n)
  end

  relation sliced_kind(kind: symbol, ident: instr_id)

  rule sliced_kind("new", n), do: sliced_site(n)

  @doc """
  The same pairs, by the table and the key alone: what the rivals and
  the harms below are asked of.
  """
  relation reads_then_writes(
             func: func_id,
             read: instr_id,
             write: instr_id,
             table: EtsTable,
             key: symbol
           )

  rule reads_then_writes(func: f, read: r, write: w, table: table, key: k) do
    decides_write(func: f, read: r, write: w, row: row)
    row = {table, _, k}
  end

  # Externally supplied tables
  #
  # A table parameter forwarded from an external library entry has unknown allocation
  # options. Treat it like a public table when multiple processes run the writer:
  # protected/private tables would reject non-owner writes. A single-process pair has no
  # assumed external rival; only visible forwarded uses can name this table.

  rule runs.seed(f), do: reads_then_writes(func: f)

  @doc """
  Rival writes

  A rival is another execution of the pair or a same-row write in a different running
  process. Resolve parameter keys at callers; only external entries retain
  arbitrary-key writes. Newly minted keys cannot collide with previously read rows and
  are excluded. A rival alone is insufficient; the next section requires a harm
  witness.
  """
  relation rival_table(table: EtsTable), inline: true

  rule rival_table(table), do: contended(table: table)

  @doc "The tables a pair, or a delete by key after a read or a kill (below), is on in `func`."
  relation contended(func: func_id, table: EtsTable), inline: true

  rule contended(f, table), do: reads_then_writes(func: f, table: table)
  rule contended(f, table), do: broad_delete(func: f, table: table)

  rule runs.seed(f), do: contended(func: f)

  @doc "The tables a write or a counter bump may touch (clientlib/tables.dl)."
  relation ets_operation_table(id: instr_id, table: EtsTable)

  rule ets_operation_table(id, {k, t}) do
    race_table(id, k, t)
    ets_operation(id: id)
  end

  @doc "A write of a table some pair touches, in the function holding it."
  relation table_write(write: instr_id, func: func_id, table: EtsTable)

  rule table_write(w, g, table) do
    ets_operation(id: w, func: g, operation: op, kind: "write")
    row_write_operation(op)
    ets_operation_table(w, table)
    rival_table(table)
  end

  @doc "Writes of rows. setopts and give_away change a table's options and its owner."
  relation row_write_operation(operation: symbol)

  rule row_write_operation(op) do
    ets_operation(operation: op, kind: "write")
    op != "setopts"
    op != "give_away"
  end

  @doc """
  The write's locally constructed key. A "minted" key is freshly generated and cannot
  equal another independently generated key.
  """
  relation write_key(write: instr_id, key_kind: symbol, key: symbol)

  rule write_key(w, "minted", w) do
    table_write(write: w)
    minted_key(w)
  end

  rule write_key(w, ks, k) do
    table_write(write: w)
    operation_key(w, ks, k)
    not minted_key(w)
  end

  # A write with no key the extractor names (select_delete, delete_all_
  # objects, deleting the table) touches any row.
  rule write_key(w, "any", "") do
    table_write(write: w)
    not operation_key(operation: w)
  end

  @doc """
  rival_write(w, h, table, ks, k): calling `h` may make write `w` of
  `table`, at the row h names (ks, k).
  """
  relation rival_write(
             write: instr_id,
             func: func_id,
             table: EtsTable,
             key_kind: symbol,
             key: symbol
           )

  rule rival_write(write: w, func: g, table: table, key_kind: ks, key: k) do
    table_write(w, g, table)
    write_key(w, ks, k)
    ks != "param"
  end

  @doc "A parameter key, carried up to every caller that fills it."
  relation param_write(write: instr_id, func: func_id, table: EtsTable, pos: symbol)

  rule param_write(write: w, func: g, table: table, pos: q) do
    table_write(w, g, table)
    write_key(w, "param", q)
  end

  rule param_write(write: w, func: h, table: table, pos: to_string(p)) do
    param_write(write: w, func: g, table: table, pos: q)
    call_arg_forward(caller: h, callee: g, arg_pos: n, forward_pos: p)
    q = to_string(n)
  end

  rule rival_write(write: w, func: h, table: table, key_kind: "literal", key: v) do
    param_write(write: w, func: g, table: table, pos: q)
    call_arg(caller: h, callee: g, arg_pos: n, value: v)
    v != "dynamic"
    q = to_string(n)
  end

  # A tuple the caller builds: `add({tab, :where_to_write}, v)`.
  rule rival_write(write: w, func: h, table: table, key_kind: "tuple", key: "") do
    param_write(write: w, func: g, table: table, pos: q)
    call_arg_tuple(caller: h, callee: g, arg_pos: n)
    q = to_string(n)
  end

  # Anything else a caller computes is a key the facts cannot name.
  rule rival_write(write: w, func: h, table: table, key_kind: "dynamic", key: "") do
    param_write(write: w, func: g, table: table, pos: q)
    call_arg(caller: h, callee: g, arg_pos: n, value: "dynamic")
    q = to_string(n)
  end

  rule rival_write(write: w, func: h, table: table, key_kind: "element", key: "") do
    param_write(write: w, func: g, table: table, pos: q)
    call_arg_element(caller: h, callee: g, arg_pos: n)
    q = to_string(n)
  end

  # External callers may supply any key. The same applies to parameters with no visible
  # caller, including passed closures and dynamically applied functions.
  rule rival_write(write: w, func: g, table: table, key_kind: "param", key: q) do
    param_write(write: w, func: g, table: table, pos: q)
    runs.outside_caller(g)
  end

  rule rival_write(write: w, func: g, table: table, key_kind: "param", key: q) do
    param_write(write: w, func: g, table: table, pos: q)
    not param_filled(g, q)
  end

  relation param_filled(func: func_id, pos: symbol)

  rule param_filled(g, to_string(n)) do
    param_write(func: g)
    call_arg(callee: g, arg_pos: n)
  end

  rule param_filled(g, to_string(n)) do
    param_write(func: g)
    call_arg_forward(callee: g, arg_pos: n)
  end

  @doc """
  Keys treated as disjoint: distinct literals, incompatible tuple shapes, process-owned
  self() rows, and minted keys. Literal keys are also assumed distinct from computed
  keys; collisions where computation reproduces a literal are a known blind spot.
  """
  relation keys_apart(ks: symbol, k: symbol, ks2: symbol, k2: symbol), demand: key_asked(ks, k)

  rule keys_apart(ks: ks, k: k, ks2: "literal", k2: k2) do
    ks = "literal"
    rival_write(key_kind: "literal", key: k2)
    k != k2
  end

  rule keys_apart(ks: "literal", k: k, ks2: "tuple", k2: k2) do
    not match("[{].*", k)
    rival_write(key_kind: "tuple", key: k2)
  end

  rule keys_apart(ks: "tuple", k: k, ks2: "literal", k2: k2) do
    rival_write(key_kind: "literal", key: k2)
    not match("[{].*", k2)
  end

  rule keys_apart(ks: "literal", k: k, ks2: "self", k2: k2) do
    rival_write(key_kind: "self", key: k2)
  end

  rule keys_apart(ks: "self", k: k, ks2: ks2, k2: k2) do
    rival_write(key_kind: ks2, key: k2)
    (ks2 = "literal") or (ks2 = "self")
  end

  rule keys_apart(ks: ks, k: k, ks2: "minted", k2: k2) do
    rival_write(key_kind: "minted", key: k2)
  end

  rule keys_apart(ks: ks, k: k, ks2: "literal", k2: k2) do
    ks != "literal"
    ks != "any"
    ks != "tuple"
    rival_write(key_kind: "literal", key: k2)
  end

  rule keys_apart(ks: "literal", k: k, ks2: ks2, k2: k2) do
    rival_write(key_kind: ks2, key: k2)
    computed_in_view(ks2)
  end

  # Two tuple keys of different arity, or with different literals at one position, are
  # different rows: `{id, :meta}` is not `{id, :seq}`, nor `{:collected, id, name}`. A
  # literal element is assumed apart from a computed one, as a literal key is from a
  # computed key. A parameter element may be any value, so it is apart from nothing;
  # elements compare by position and literal alone, which mean the same in every
  # function.
  rule keys_apart(ks: "tuple", k: k, ks2: "tuple", k2: k2) do
    rival_write(key_kind: "tuple", key: k2)
    tuple_elements_apart(k, k2)
  end

  relation tuple_elements_apart(k: symbol, k2: symbol)

  rule tuple_elements_apart(k, k2) do
    tuple_key_pair(k, k2)
    tuple_key_element(key: k, pos: p)
    not tuple_key_position(k2, p)
  end

  rule tuple_elements_apart(k, k2) do
    tuple_key_pair(k, k2)
    tuple_key_element(key: k2, pos: p)
    not tuple_key_position(k, p)
  end

  rule tuple_elements_apart(k, k2) do
    tuple_key_pair(k, k2)
    tuple_key_element(key: k, pos: p, source: "literal", value: v)
    tuple_key_element(key: k2, pos: p, source: "literal", value: v2)
    v != v2
  end

  rule tuple_elements_apart(k, k2) do
    tuple_key_pair(k, k2)
    tuple_key_element(key: k, pos: p, source: "literal")
    tuple_key_element(key: k2, pos: p, source: s2)
    computed_element(s2)
  end

  rule tuple_elements_apart(k, k2) do
    tuple_key_pair(k, k2)
    tuple_key_element(key: k, pos: p, source: s)
    computed_element(s)
    tuple_key_element(key: k2, pos: p, source: "literal")
  end

  @doc "A pair's tuple key and a rival's, both with known elements."
  relation tuple_key_pair(k: symbol, k2: symbol)

  rule tuple_key_pair(k, k2) do
    key_asked("tuple", k)
    rival_write(key_kind: "tuple", key: k2)
    tuple_key_position(key: k)
    tuple_key_position(key: k2)
  end

  @doc """
  A tuple key's elements, by the key's spelling: one spelling, one shape. A spelling a
  match pattern also has is left out, since there `:_` is a wildcard and not a literal.
  """
  relation tuple_key_element(key: symbol, pos: number, source: symbol, value: symbol)

  rule tuple_key_element(key: k, pos: p, source: s, value: v) do
    ets_key(op, "tuple", k)
    ets_key_element(id: op, pos: p, source: s, value: v)
    not pattern_tuple_key(k)
  end

  relation tuple_key_position(key: symbol, pos: number)

  rule tuple_key_position(k, p), do: tuple_key_element(key: k, pos: p)

  relation pattern_tuple_key(key: symbol)

  rule pattern_tuple_key(k) do
    ets_key(op, "tuple", k)
    ets_operation(id: op, operation: "match")
  end

  rule pattern_tuple_key(k) do
    ets_key(op, "tuple", k)
    ets_operation(id: op, operation: "match_object")
  end

  @doc """
  Elements a function computes, as computed_in_view's keys are computed, and the
  calling process, which no literal is.
  """
  relation computed_element(source: symbol)

  facts computed_element: [{"local"}, {"field"}, {"self"}]

  rule computed_element(s) do
    tuple_key_element(source: s)
    match("element [0-9]+", s)
  end

  @doc """
  Computed keys include local/dynamic values, map fields, and parameter elements.
  External or unfilled parameters may name any key.
  """
  relation computed_in_view(key_kind: symbol)

  facts computed_in_view: [{"dynamic"}, {"local"}, {"field"}, {"element"}]

  rule computed_in_view(ks) do
    rival_write(key_kind: ks)
    match("element [0-9]+", ks)
  end

  @doc """
  The key a pair meets on, in the meeting function's terms, and the
  table it is on.
  The keys keys_apart is asked about: a pair's, and a broad delete's.
  """
  relation key_asked(key_kind: symbol, key: symbol), inline: true

  rule key_asked(ks, k), do: pair_key(key_kind: ks, key: k)
  rule key_asked(ks, k), do: broad_delete(key_kind: ks, key: k)

  relation pair_key(func: func_id, table: EtsTable, key_kind: symbol, key: symbol)

  rule pair_key(func: f, table: table, key_kind: ks, key: k) do
    decides_write(func: f, row: row)
    row = {table, ks, k}
  end

  relation pair_key_of(
             func: func_id,
             read: instr_id,
             write: instr_id,
             key_kind: symbol,
             key: symbol
           )

  rule pair_key_of(func: f, read: r, write: w, key_kind: ks, key: k) do
    reads_then_writes(func: f, read: r, write: w)
    rows.meets(f: f, c: r, a: w, ks: ks, k: k)
  end

  rule runs.seed(h), do: rival_write(func: h)

  # A function reached after process startup from callbacks, spawned bodies, requests, or
  # external callers. Init-only writes are assumed ordered before the pair's process
  # starts. Known limit: later-sibling initialization and isolated restarts can overlap
  # the pair but are not modeled here.
  instance writer_walk = BackwardToFunction, edge: own_stack_edge

  rule writer_walk.seed(h, h), do: rival_write(func: h)

  relation writes_after_start(func: func_id)

  rule writes_after_start(g) do
    process_entry(func: c)
    writer_walk.reaches(c, g)
    not startup_callback(c)
  end

  rule writes_after_start(g) do
    runs.outside_caller(c)
    writer_walk.reaches(c, g)
  end

  rule writes_after_start(g) do
    request_entry(func: e)
    writer_walk.reaches(e, g)
  end

  rule writes_after_start(g) do
    runs.spawned(runs: runs)
    writer_walk.reaches(r, g)
    runs = {:runs_function, r}
  end

  @doc """
  A rival write can overlap the pair, or a broad delete, when its function runs
  concurrently after startup and no handoff orders it. Attribute execution to the writing
  function, even when the key is named by a caller.
  """
  relation concurrent(func: func_id, rival_func: func_id, rival_write: instr_id)

  rule concurrent(f, h, w2) do
    contended(f, table)
    not runs.single_process(f)
    rival_write(write: w2, func: h, table: table)
    writes_after_start(h)
  end

  rule concurrent(f, h, w2) do
    contended(f, table)
    runs.single_process(f)
    runs.entry_reaches(m, f)
    rival_write(write: w2, func: h, table: table)
    table_write(write: w2, func: g)
    # Another process runs h toward g after startup while m runs f.
    (runs.up_reaches(m2, h) and m2 != m and not runs.handed_off(m2, m, f) and
       not runs.handed_off(m, m2, g)) or
      (runs.seed(g) and request_entry(func: e) and runs.walk.reaches(e, h)) or
      (runs.seed(g) and runs.outside_reaches(h))
  end

  rule runs.seed(g), do: table_write(func: g)

  @doc """
  A write `w2` through `h` may occur between pair `(r, w)` in `f` on the same row. The
  pair can rival itself when multiple processes run it, except for self()-keyed or
  exclusively held rows.
  """
  relation rival(
             func: func_id,
             read: instr_id,
             write: instr_id,
             rival_write: instr_id,
             rival_func: func_id
           )

  rule rival(func: f, read: r, write: w, rival_write: w, rival_func: f) do
    reads_then_writes(func: f, read: r, write: w)
    not runs.single_process(f)
    pair_key_of(func: f, read: r, write: w, key_kind: ks)
    ks != "self"
    not held_row(w)
  end

  rule rival(func: f, read: r, write: w, rival_write: w2, rival_func: h) do
    reads_then_writes(func: f, read: r, write: w, table: table)
    pair_key_of(func: f, read: r, write: w, key_kind: ks, key: k)
    rival_write(write: w2, func: h, table: table, key_kind: ks2, key: k2)
    w2 != w
    not keys_apart(ks: ks, k: k, ks2: ks2, k2: k2)
    concurrent(f, h, w2)
  end

  # The pair's write may also be called independently, such as an accessor used by both
  # an incrementer and a resetter. Calls merely executing the pair are not separate
  # rivals. A helper used by a single-process pair counts if another process also runs
  # it.
  rule rival(func: f, read: r, write: w, rival_write: w, rival_func: h) do
    reads_then_writes(func: f, read: r, write: w, table: table)
    runs.single_process(f)
    pair_key_of(func: f, read: r, write: w, key_kind: ks, key: k)
    rival_write(write: w, func: h, table: table, key_kind: ks2, key: k2)
    h != f
    not keys_apart(ks: ks, k: k, ks2: ks2, k2: k2)
    concurrent(f, h, w)
  end

  rule rival(func: f, read: r, write: w, rival_write: w, rival_func: h) do
    reads_then_writes(func: f, read: r, write: w, table: table)
    not runs.single_process(f)
    pair_key_of(func: f, read: r, write: w, key_kind: ks, key: k)
    rival_write(write: w, func: h, table: table, key_kind: ks2, key: k2)
    not writer_walk.reaches(f, h)
    not writer_walk.reaches(h, f)
    not keys_apart(ks: ks, k: k, ks2: ks2, k2: k2)
    concurrent(f, h, w)
  end

  rule writer_walk.seed(f, f), do: reads_then_writes(func: f)

  # Harm witnesses
  # - lost_update: writing back read-derived data overwrites a rival's change. A deletion
  # conflicts only if the act can recreate the row.
  # - clobber: an independent value overwrites a row a rival has counted in.
  # - stale_fill: a computed refill lands after a rival invalidates or replaces its
  # source value.
  # - state_delete: a decision based on row contents deletes a rival's replacement.
  # Presence-only deletes and discarded cache copies do not qualify.
  # - claim: both callers receive a successful claim verdict.
  # - take: both callers receive the removed row's value.
  # - decides_more: the check also triggers another shared write or external effect.
  # - guarded: a row-value comparison permits writes that can land in the wrong order.
  # - minted: callers receive distinct new values but only one remains stored.
  # The first four require a row-changing rival. The remaining cases require a rival
  # making the same decision, except `guarded`, which accepts any rival. Without a harm
  # witness, duplicate default writes, refills, deletes, and markers are not reported.
  instance ets_carried = PairCarries, fresh: fill_source

  rule ets_carried.pair(f, r, w), do: reads_then_writes(func: f, read: r, write: w)
  rule ets_carried.read_in(r, g), do: ets_operation(id: r, func: g, kind: "read")
  rule ets_carried.write_in(w, h), do: ets_operation(id: w, func: h, kind: "write")

  @doc "A write of a value, and the writes that make a row."
  relation value_write(w: instr_id)

  rule value_write(w) do
    ets_operation(id: w, operation: op, kind: "write")
    (op = "insert") or (op = "update_element")
  end

  relation makes_row(write: instr_id)

  rule makes_row(w), do: ets_operation(id: w, operation: "insert", kind: "write")
  rule makes_row(w), do: ets_operation(id: w, operation: "insert_new", kind: "write")

  rule makes_row(w) do
    ets_operation(id: w, operation: "update_counter", kind: "write")
    remote_call(id: w, mod: ":ets", func: "update_counter", arity: 4)
  end

  relation removal(write: instr_id)

  rule removal(w) do
    ets_operation(id: w, operation: op, kind: "write")
    ets_removal_operation(op)
  end

  @doc """
  A write that changes what the row holds: stores a value, counts in it,
  or removes it.
  """
  relation changes_row(write: instr_id)

  rule changes_row(w) do
    ets_operation(id: w, operation: op, kind: "write")
    op != "insert_new"
  end

  @doc """
  Counting writes include update_counter, read-derived write-backs, and replacement of
  rows holding atomics/counters arrays whose accumulated counts would be lost.
  """
  relation counts_in(write: instr_id, func: func_id)

  rule counts_in(w, h) do
    rival_write(write: w, func: h)
    ets_operation(id: w, operation: "update_counter")
  end

  rule counts_in(w, h) do
    rival_write(write: w, func: h)
    stores_counters(w)
  end

  rule counts_in(w, h) do
    rival_write(write: w, func: h)
    rival_value(write: w, func: h, kind: k, source: s)
    rival_made.made(h, k, s)
  end

  @doc """
  Translate a rival's stored value into the function naming its key, through the same
  lifted caller chain used for the key.
  """
  relation rival_value(write: instr_id, func: func_id, kind: symbol, source: symbol)

  rule rival_value(write: w, func: g, kind: k, source: s) do
    table_write(write: w, func: g)
    value_write(w)
    site_reads(site: w, func: g, kind: k, source: s)
  end

  rule rival_value(write: w, func: h, kind: k, source: s) do
    rival_value(write: w, func: g, kind: "param", source: p)
    param_write(write: w, func: g)
    call_arg_reads(caller: h, callee: g, arg_pos: n, kind: k, source: s)
    p = to_string(n)
  end

  # Made of a read of the table, in the rival's terms (MadeOfRead, asked
  # of the rivals' values).
  instance rival_made = MadeOfRead

  rule rival_made.read(r), do: ets_operation(id: r, kind: "read")

  rule rival_made.write(w, g) do
    table_write(write: w, func: g)
    value_write(w)
  end

  rule rival_made.asked(h, k, s) do
    rival_value(write: w, func: h, kind: k, source: s)
    rival_write(write: w, func: h)
  end

  relation stores_counters(write: instr_id)

  rule stores_counters(w) do
    ets_operation(id: w, operation: op, kind: "write")
    ets_insert_operation(op)
    ets_value(id: w, source: "local", value: made)
    remote_call(id: made, mod: m, func: "new", arity: 2)
    (m = ":atomics") or (m = ":counters")
  end

  @doc """
  A refill obtains its value from a call or another store, such as Mnesia or a
  registry. Other values are local to the writer.
  """
  relation fill_source(kind: symbol, source: symbol)

  rule fill_source("call", g), do: site_reads(kind: "call", source: g)
  rule fill_source("call", g), do: call_arg_reads(kind: "call", source: g)

  rule fill_source("site", r) do
    site_reads(kind: "site", source: r)
    not ets_operation(id: r)
  end

  rule fill_source("site", r) do
    call_arg_reads(kind: "site", source: r)
    not ets_operation(id: r)
  end

  @doc """
  A refill row is a cached value computed on a miss or stale read. Other writes
  establish independent state, such as a pid, caller value, or count.
  """
  relation refill_row(write: instr_id)

  rule refill_row(w), do: ets_carried.fills(write: w)

  @doc "A rival that makes the row with a value of its own, not a refill."
  relation makes_own_row(write: instr_id)

  rule makes_own_row(w) do
    makes_row(w)
    not refill_row(w)
  end

  @doc """
  A rival that rewrites the row with a value of its own, or removes it:
  what makes a refill stale.
  """
  relation invalidates(write: instr_id, func: func_id)

  rule invalidates(w, h) do
    rival_write(write: w, func: h)
    removal(w)
  end

  rule invalidates(w, h) do
    rival_write(write: w, func: h)
    value_write(w)
    not refill_row(w)
  end

  rule invalidates(w, h), do: counts_in(w, h)

  @doc """
  A rival that makes the pair's decision too: the pair itself, or
  another pair's write.
  """
  relation decides_too(
             func: func_id,
             read: instr_id,
             write: instr_id,
             rival_write: instr_id,
             rival_func: func_id
           )

  rule decides_too(func: f, read: r, write: w, rival_write: w, rival_func: f) do
    rival(func: f, read: r, write: w, rival_write: w, rival_func: f)
  end

  rule decides_too(func: f, read: r, write: w, rival_write: w2, rival_func: h) do
    rival(func: f, read: r, write: w, rival_write: w2, rival_func: h)
    rows.meets(a: w2)
  end

  @doc """
  Fresh values come from random APIs, unique integers, references, or project wrappers
  returning them.
  """
  relation unique_api(api: symbol)

  facts unique_api: [
          {"System.unique_integer/0"},
          {"System.unique_integer/1"},
          {":erlang.unique_integer/0"},
          {":erlang.unique_integer/1"},
          {":erlang.make_ref/0"},
          {"Kernel.make_ref/0"}
        ]

  relation mints(callee: func_id)

  rule mints(g) do
    impure_call(id: id, category: "random")
    remote_call(id: id, mod: m, func: n, arity: a)
    g = {:mfa, m, n, a}
  end

  rule mints(g) do
    function_def(func: g)
    impure_call(caller: g, category: "random")
  end

  rule mints(g) do
    function_def(func: g)
    impure_call(caller: g, api: api)
    unique_api(api)
  end

  rule mints(g) do
    function_def(func: g)
    returns_depends(g, "call", called)
    mints(g2)
    func_text(g2, called)
  end

  @doc """
  The write's value is minted by a call the writing function also
  returns, to a caller that uses it or one outside the program.
  """
  relation mint_handed_out(w: instr_id)

  rule mint_handed_out(w) do
    rows.act(site: w, func: h)
    site_reads(site: w, func: h, kind: "call", source: called)
    mints(g)
    func_text(g, called)
    returns_depends(h, "call", called)
    result_leaves(h)
  end

  relation result_leaves(func: func_id)

  rule result_leaves(h) do
    rows.act(func: h)
    api_export(h)
  end

  rule result_leaves(h) do
    rows.act(func: h)
    func_text(h, called)
    site_depends(kind: "call", source: called)
  end

  rule result_leaves(h) do
    rows.act(func: h)
    func_text(h, called)
    call_decided(kind: "call", source: called)
  end

  rule result_leaves(h) do
    rows.act(func: h)
    func_text(h, called)
    call_arg_depends(kind: "call", source: called)
  end

  rule result_leaves(h) do
    rows.act(func: h)
    func_text(h, called)
    returns_depends(kind: "call", source: called)
  end

  @doc """
  The pair's decision escapes through a returned result to a branching caller or an
  external export. A constant-return spec rules out a returned decision.
  """
  relation decision_returned(meet: func_id, func: func_id, check: instr_id)

  rule decision_returned(f, f, c) do
    reads_then_writes(func: f, read: c)
    rows.carries(f: f, kind: kind, source: src, c: c)
    returns_depends(f, kind, src)
  end

  rule decision_returned(f, g, c) do
    decision_returned(f, h, c)
    func_text(h, called)
    rows.carries(f: g, kind: "call", source: called, c: c)
    returns_depends(g, "call", called)
  end

  relation decision_escapes(meet: func_id, check: instr_id)

  rule decision_escapes(f, c) do
    decision_returned(f, g, c)
    func_text(g, called)
    call_decided(kind: "call", source: called)
  end

  rule decision_escapes(f, c) do
    decision_returned(f, g, c)
    api_export(g)
    not callee_returns(g, "constant")
  end

  @doc """
  A verdict escapes when the function returns a control-selected result without
  read-derived data. Returning a row or cached value alone is not a claim.
  """
  relation verdict_escapes(func: func_id, check: instr_id)

  rule verdict_escapes(f, c) do
    decision_escapes(f, c)
    not ets_carried.answers(f, c)
  end

  @doc """
  Inspect additional decisions and effects only along this pair's returned-read path to
  its meeting function. Shared accessors can belong to separate pairs with different
  decisions.
  """
  relation pair_path(meet: func_id, check: instr_id, func: func_id)

  rule pair_path(f, c, f), do: reads_then_writes(func: f, read: c)

  rule pair_path(f, c, g) do
    reads_then_writes(func: f, read: c)
    rows.carried_through(f, c, through)
    function_of_text(through, g)
  end

  @doc """
  The decision tests row contents beyond the key, directly or through a helper.
  Presence checks and key comparisons alone do not establish a content-dependent
  decision.
  """
  relation tests_row_fields(meet: func_id, read: instr_id)

  rule tests_row_fields(f, r) do
    pair_path(f, r, g)
    rows.carries(f: g, kind: kind, source: src, c: r)
    field_decides(func: g, kind: kind, source: src, pos: pos)
    pos >= 1
  end

  rule tests_row_fields(f, r) do
    pair_path(f, r, g)
    rows.carries(f: g, kind: kind, source: src, c: r)
    call_arg_depends(caller: g, callee: h, arg_pos: n, kind: kind, source: src)
    field_decides(func: h, kind: "param", source: q, pos: pos)
    q = to_string(n)
    pos >= 1
  end

  @doc """
  A guard compares a non-key row field with the value later stored, along this pair's
  data path or in a receiving helper.
  """
  relation guards_row(meet: func_id, read: instr_id, write: instr_id)

  rule guards_row(f, r, w) do
    reads_then_writes(func: f, read: r, write: w)
    pair_path(f, r, g)
    rows.carries(f: g, kind: kind, source: src, c: r)
    field_compared(func: g, kind: kind, source: src, pos: pos, other_kind: ok, other_source: os)
    pos >= 1
    rows.act(site: w, func: g)
    site_reads(site: w, func: g, kind: ok, source: os)
  end

  rule guards_row(f, r, w) do
    reads_then_writes(func: f, read: r, write: w)
    pair_path(f, r, g)
    rows.carries(f: g, kind: kind, source: src, c: r)
    field_compared(func: g, kind: kind, source: src, pos: pos, other_kind: ok, other_source: os)
    pos >= 1
    rows.act(site: w, func: h)
    site_reads(site: w, func: h, kind: "param", source: q)
    call_arg_reads(caller: g, callee: h, arg_pos: n, kind: ok, source: os)
    q = to_string(n)
  end

  rule guards_row(f, r, w) do
    reads_then_writes(func: f, read: r, write: w)
    pair_path(f, r, g)
    rows.carries(f: g, kind: kind, source: src, c: r)
    call_arg_depends(caller: g, callee: h, arg_pos: n, kind: kind, source: src)
    field_compared(func: h, kind: "param", source: q, pos: pos, other_kind: ok, other_source: os)
    q = to_string(n)
    pos >= 1
    rows.act(site: w, func: h)
    site_reads(site: w, func: h, kind: ok, source: os)
  end

  @doc """
  The read controls additional effects beyond the paired write: sends, external
  effects, other shared-state writes, or messages passed through one helper.
  """
  relation decides_more(meet: func_id, read: instr_id, write: instr_id)

  rule decides_more(f, r, w) do
    reads_then_writes(func: f, read: r, write: w)
    pair_path(f, r, g)
    rows.carries(f: g, kind: kind, source: src, c: r)
    effect_decided(g, kind, src)
  end

  rule decides_more(f, r, w) do
    reads_then_writes(func: f, read: r, write: w, table: table)
    pair_path(f, r, g)
    rows.carries(f: g, kind: kind, source: src, c: r)
    site_depends(site: s, func: g, kind: kind, source: src)
    s != w
    other_state_write(s, table)
  end

  rule decides_more(f, r, w) do
    reads_then_writes(func: f, read: r, write: w)
    row_sends.sends(f, r)
  end

  # Also count a helper receiving read-derived or read-controlled data and changing other
  # state on its same-process stack. A helper merely called after a miss, without
  # receiving that data, may only compute the refill and does not qualify.
  rule decides_more(f, r, w) do
    decision_hands(meet: f, read: r, write: w, helper: h)
    reads_then_writes(func: f, read: r, write: w, table: table)
    decision_reach.reaches(h, k)
    changes_table(k, table2)
    table2 != table
  end

  rule decides_more(f, r, w) do
    decision_hands(meet: f, read: r, write: w, helper: h)
    decision_reach.reaches(h, k)
    changes_other_state(k)
  end

  @doc """
  The helpers a pair's decision hands a value that carries the read, on
  the pair's path, by data (call_arg_reads).
  """
  relation decision_hands(meet: func_id, read: instr_id, write: instr_id, helper: func_id)

  rule decision_hands(meet: f, read: r, write: w, helper: h) do
    reads_then_writes(func: f, read: r, write: w)
    pair_path(f, r, g)
    rows.carries(f: g, kind: kind, source: src, c: r)
    call_arg_reads(caller: g, callee: h, kind: kind, source: src)
  end

  # What the helper runs in its caller's process.
  instance decision_reach = ForwardFromFunction

  rule decision_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule decision_reach.root(h, h), do: decision_hands(helper: h)

  @doc "changes_table(func, table): func writes the ETS table `table`."
  relation changes_table(func: func_id, table: EtsTable)

  rule changes_table(k, table) do
    ets_operation(id: s, func: k, kind: "write")
    ets_operation_table(s, table)
  end

  @doc """
  Other state changes include shared stores, registration, sends, peer calls/casts, and
  external runtime writes to processes, ports, files, networks, or nodes.
  """
  relation changes_other_state(func: func_id)

  rule changes_other_state(k) do
    shared_write(s)
    not ets_operation(id: s)

    mnesia_operation(id: s, func: k) or creating_operation(id: s, func: k) or
      name_release(id: s, func: k)
  end

  rule changes_other_state(k), do: delivers_message(k)

  rule changes_other_state(k) do
    impure_call(caller: k, category: category, mode: "write")

    (category = "io") or (category = "process") or (category = "port") or (category = "node") or
      (category = "network") or (category = "code_loading")
  end

  @doc """
  A decision-controlled write to another shared store. Further writes to the pair's own
  table belong to the same race.
  """
  relation other_state_write(site: instr_id, table: EtsTable)

  rule other_state_write(s, table) do
    rival_table(table)
    ets_operation(id: s, kind: "write")
    ets_operation_table(s, table2)
    table2 != table
  end

  rule other_state_write(s, table) do
    rival_table(table)
    shared_write(s)
    not ets_operation(id: s)
  end

  relation shared_write(site: instr_id), inline: true

  rule shared_write(s), do: ets_operation(id: s, kind: "write")
  rule shared_write(s), do: mnesia_operation(id: s, kind: "write")
  rule shared_write(s), do: creating_operation(id: s)
  rule shared_write(s), do: name_release(id: s)

  # A send, a call or a cast, where the read's value decides on the pair's
  # path or one call down (DecisionSends, clientlib/check_then_act.dl).
  instance row_sends = DecisionSends

  rule row_sends.carried(meet: f, func: g, kind: kind, source: src, read: r) do
    pair_path(f, r, g)
    rows.carries(f: g, kind: kind, source: src, c: r)
  end

  @doc """
  A rival is a different write or a separate invocation of the paired write, possibly
  with a caller-supplied key.
  """
  relation other_site(func: func_id, write: instr_id, rival_write: instr_id, rival_func: func_id)

  rule other_site(func: f, write: w, rival_write: w2, rival_func: h) do
    rival(func: f, write: w, rival_write: w2, rival_func: h)
    w2 != w
  end

  rule other_site(func: f, write: w, rival_write: w, rival_func: h) do
    rival(func: f, write: w, rival_write: w, rival_func: h)
    h != f
  end

  @doc """
  A refill from a mutable store or a call not known to depend only on its arguments.
  Pure key-derived values cannot become stale between computation and insertion;
  unknown effects remain potentially changing sources.
  """
  relation fills_from_source(func: func_id, read: instr_id, write: instr_id)

  rule fills_from_source(f, r, w) do
    ets_carried.fresh_used(func: f, read: r, write: w, kind: kind, source: src)
    changing_source(kind, src)
  end

  relation changing_source(kind: symbol, source: symbol)

  rule changing_source("site", s), do: fill_source("site", s)

  rule changing_source("call", called) do
    fill_source("call", called)
    reads_state(g)
    func_text(g, called)
  end

  @doc """
  A function, or a call site's callee outside the program, whose answer
  may depend on state that changes.
  """
  relation reads_state(func: func_id)

  rule reads_state(g) do
    fill_source("call", called)
    unknown_call(callee: g)
    func_text(g, called)
  end

  rule reads_state(g) do
    fill_source("call", called)
    protocol_dispatch(id: id)
    remote_call(id: id, mod: m, func: n, arity: a)
    g = {:mfa, m, n, a}
    func_text(g, called)
  end

  rule reads_state(g) do
    fill_source("call", called)
    impure_call(id: id, category: category, mode: "read")
    category != "time"
    category != "random"
    remote_call(id: id, mod: m, func: n, arity: a)
    g = {:mfa, m, n, a}
    func_text(g, called)
  end

  rule reads_state(g), do: state_reader(g)

  @doc "A program function that reads changing state on its own stack."
  relation state_reader(func: func_id)

  rule state_reader(g) do
    function_def(func: g)
    unknown_call(caller: g)
  end

  rule state_reader(g) do
    function_def(func: g)
    protocol_dispatch(caller: g)
  end

  rule state_reader(g) do
    impure_call(caller: g, category: category, mode: "read")
    category != "time"
    category != "random"
  end

  rule state_reader(g), do: ets_operation(func: g, kind: "read")
  rule state_reader(g), do: mnesia_operation(func: g, kind: "read")

  rule state_reader(g) do
    local_call(caller: g, target: h)
    state_reader(h)
  end

  rule state_reader(g) do
    remote_call(caller: g, mod: m, func: n, arity: a)
    h = {:mfa, m, n, a}
    function_def(func: h)
    state_reader(h)
  end

  @doc """
  ets_harm_by(f, r, w, kind, w2, h): rival write w2 through h witnesses harm kind for
  read/write pair (r, w), meeting in f.
  """
  relation ets_harm_by(
             func: func_id,
             read: instr_id,
             write: instr_id,
             kind: symbol,
             rival_write: instr_id,
             rival_func: func_id
           )

  rule ets_harm_by(
         func: f,
         read: r,
         write: w,
         kind: "lost_update",
         rival_write: w2,
         rival_func: h
       ) do
    ets_carried.carries(f, r, w)
    value_write(w)
    rival(func: f, read: r, write: w, rival_write: w2, rival_func: h)
    changes_row(w2)
    not removal(w2)
  end

  rule ets_harm_by(
         func: f,
         read: r,
         write: w,
         kind: "lost_update",
         rival_write: w2,
         rival_func: h
       ) do
    ets_carried.carries(f, r, w)
    makes_row(w)
    rival(func: f, read: r, write: w, rival_write: w2, rival_func: h)
    removal(w2)
  end

  rule ets_harm_by(func: f, read: r, write: w, kind: "clobber", rival_write: w2, rival_func: h) do
    value_write(w)
    rival(func: f, read: r, write: w, rival_write: w2, rival_func: h)
    other_site(func: f, write: w, rival_write: w2, rival_func: h)
    counts_in(w2, h)
  end

  # Competing inserts create separate counter arrays. Replacing one array with another
  # loses counts accumulated in the replaced array.
  rule ets_harm_by(func: f, read: r, write: w, kind: "clobber", rival_write: w, rival_func: f) do
    stores_counters(w)
    rival(func: f, read: r, write: w, rival_write: w, rival_func: f)
  end

  rule ets_harm_by(func: f, read: r, write: w, kind: "stale_fill", rival_write: w2, rival_func: h) do
    fills_from_source(f, r, w)
    rival(func: f, read: r, write: w, rival_write: w2, rival_func: h)
    other_site(func: f, write: w, rival_write: w2, rival_func: h)
    invalidates(w2, h)
    not removal(w2)
  end

  rule ets_harm_by(func: f, read: r, write: w, kind: "stale_fill", rival_write: w2, rival_func: h) do
    fills_from_source(f, r, w)
    makes_row(w)
    rival(func: f, read: r, write: w, rival_write: w2, rival_func: h)
    other_site(func: f, write: w, rival_write: w2, rival_func: h)
    removal(w2)
  end

  rule ets_harm_by(
         func: f,
         read: r,
         write: w,
         kind: "state_delete",
         rival_write: w2,
         rival_func: h
       ) do
    ets_operation(id: w, operation: "delete")
    tests_row_fields(f, r)
    rival(func: f, read: r, write: w, rival_write: w2, rival_func: h)
    other_site(func: f, write: w, rival_write: w2, rival_func: h)
    makes_own_row(w2)
  end

  rule ets_harm_by(
         func: f,
         read: r,
         write: w,
         kind: "state_delete",
         rival_write: w2,
         rival_func: h
       ) do
    ets_operation(id: w, operation: "delete")
    tests_row_fields(f, r)
    rival(func: f, read: r, write: w, rival_write: w2, rival_func: h)
    other_site(func: f, write: w, rival_write: w2, rival_func: h)
    counts_in(w2, h)
  end

  rule ets_harm_by(func: f, read: r, write: w, kind: "claim", rival_write: w2, rival_func: h) do
    makes_row(w)
    verdict_escapes(f, r)
    decides_too(func: f, read: r, write: w, rival_write: w2, rival_func: h)
    not overwrites_found_row(f, r, w)
  end

  @doc """
  A claim takes the row where the read found none, or found it holding what lets it be
  taken (a seat still `:free`). A write the read reaches only where it found the row,
  decided by its presence alone, overwrites the row, whatever the caller is told: an
  upsert refused while the table is full and the key is new.
  """
  relation overwrites_found_row(meet: func_id, read: instr_id, write: instr_id)

  rule overwrites_found_row(f, r, w) do
    reads_then_writes(func: f, read: r, write: w)
    ets_written_when_found(r, w)
    not tests_row_fields(f, r)
  end

  rule ets_harm_by(func: f, read: r, write: w, kind: "take", rival_write: w2, rival_func: h) do
    ets_operation(id: w, operation: "delete")
    not tests_row_fields(f, r)
    decision_escapes(f, r)
    ets_carried.answers(f, r)
    decides_too(func: f, read: r, write: w, rival_write: w2, rival_func: h)
  end

  rule ets_harm_by(
         func: f,
         read: r,
         write: w,
         kind: "decides_more",
         rival_write: w2,
         rival_func: h
       ) do
    decides_more(f, r, w)
    decides_too(func: f, read: r, write: w, rival_write: w2, rival_func: h)
  end

  # Competing refills copy the same source. Their order matters only when that source
  # changes, providing evidence of a stale fill.
  rule ets_harm_by(func: f, read: r, write: w, kind: "guarded", rival_write: w2, rival_func: h) do
    guards_row(f, r, w)
    not ets_carried.fills(f, r, w)
    rival(func: f, read: r, write: w, rival_write: w2, rival_func: h)
  end

  rule ets_harm_by(func: f, read: r, write: w, kind: "minted", rival_write: w, rival_func: f) do
    mint_handed_out(w)
    rival(func: f, read: r, write: w, rival_write: w, rival_func: f)
  end

  @doc """
  Rows addressed by minted keys

  If every row-creating write mints a reference or unique integer key, and the pair
  only updates or deletes existing rows, assume each holder operates on its own row.
  The pair is then not its own rival. Known limit: facts do not track sharing one
  minted key among several processes.
  """
  relation minting_call(mod: module_name, func: symbol, arity: number)

  facts minting_call: [
          {":erlang", "make_ref", 0},
          {":erlang", "monitor", 2},
          {":erlang", "monitor", 3},
          {":erlang", "unique_integer", 0},
          {":erlang", "unique_integer", 1},
          {"System", "unique_integer", 0},
          {"System", "unique_integer", 1}
        ]

  relation minted_key(write: instr_id)

  rule minted_key(w) do
    makes_row(w)
    operation_key(w, "local", made)
    remote_call(id: made, mod: m, func: n, arity: a)
    minting_call(m, n, a)
  end

  @doc """
  The table's row-creating writes all use freshly minted keys. Require at least one
  such write and no other key source.
  """
  relation mints_rows(kind: symbol, table: symbol)
  relation names_rows(kind: symbol, table: symbol)

  rule mints_rows(k, t) do
    race_table(w, k, t)
    minted_key(w)
  end

  rule names_rows(k, t) do
    race_table(w, k, t)
    makes_row(w)
    not minted_key(w)
  end

  @doc """
  Every row uses a minted key, so only its creator can name it. Holding the table alone
  does not establish access to a specific row.
  """
  relation mints_every_row(kind: symbol, table: symbol)

  rule mints_every_row(k, t) do
    mints_rows(k, t)
    not names_rows(k, t)
  end

  @doc """
  The table may contain rows keyed by supplied or computed values. held_row tests the
  opposite case.
  """
  relation on_table_not_all_minted(write: instr_id)

  rule on_table_not_all_minted(w) do
    reads_then_writes(write: w)
    race_table(w, k, t)
    not mints_every_row(k, t)
  end

  relation held_row(write: instr_id)

  rule held_row(w) do
    reads_then_writes(write: w)
    ets_table(id: w)
    not makes_row(w)
    not on_table_not_all_minted(w)
  end

  # A write another process makes, as made by calling `func`: the
  # function that names its key (rival, above).
  type RivalWrite :: record(write: symbol, func: func_id)

  @doc """
  The table is public or supplied by external callers, allowing writes from multiple
  caller processes.
  """
  relation on_public_table(row: EtsRow)

  rule on_public_table({{tk, t}, ks, k}) do
    decides_write(row: row)
    row = {table_id, ks, k}
    table_id = {tk, t}
    race_table_public(tk, t)
  end

  rule on_public_table({{"handed_in", t}, ks, k}) do
    decides_write(row: row)
    row = {table_id, ks, k}
    table_id = {table_kind, t}
    table_kind = "handed_in"
  end

  @doc """
  A competing process can write the same row between the paired read and write, either
  by running the pair again or executing another write.
  """
  relation lands_between(rival: RivalWrite, read: instr_id, write: instr_id, func: func_id)

  rule lands_between(rival: {w2, h}, read: r, write: w, func: f) do
    rival(func: f, read: r, write: w, rival_write: w2, rival_func: h)
  end

  @doc """
  The rival's interleaving causes harm that neither serial ordering produces.
  ets_harm_by supplies the witness.
  """
  relation harms(rival: RivalWrite, read: instr_id, write: instr_id, func: func_id, harm: symbol)

  rule harms(rival: {w2, h}, read: r, write: w, func: f, harm: k) do
    ets_harm_by(func: f, read: r, write: w, kind: k, rival_write: w2, rival_func: h)
  end

  @doc """
  A read controls or feeds a same-row write on shared writable storage, and an
  intervening rival causes harm. `func` is where read and write meet.
  """
  relation read_then_write_race(
             func: func_id,
             read: instr_id,
             write: instr_id,
             row: EtsRow,
             harm: symbol
           )

  rule read_then_write_race(func: func, read: read, write: write, row: row, harm: harm) do
    decides_write(func: func, read: read, write: write, row: row)
    on_public_table(row)
    lands_between(rival: rival, read: read, write: write, func: func)
    harms(rival: rival, read: read, write: write, func: func, harm: harm)
  end

  @doc """
  Every race, at the sites it is reported at: the operations, or the
  calls to the accessors holding them.
  """
  relation ets_race(
             mod: module_name,
             func: func_id,
             name: symbol,
             key: symbol,
             read: instr_id,
             write: instr_id,
             kind: symbol
           )

  rule ets_race(
         mod: mod,
         func: func,
         name: name,
         key: key,
         read: read_at,
         write: write_at,
         kind: harm
       ) do
    read_then_write_race(func: func, read: read, write: write, row: row, harm: harm)
    row = {table, _, key}
    table_shown_as(func, table, name)
    reported_at(func, read, read_at)
    reported_at(func, write, write_at)
    in_module(func, mod)
  end

  @doc """
  Display tables by registered name, allocation name, field-site names, or the
  receiving zero-based parameter for externally supplied tables.
  """
  relation table_shown_as(func: func_id, table: EtsTable, name: symbol)

  rule table_shown_as(f, {"named", t}, t) do
    decides_write(func: f, row: row)
    row = {table_id, _, _}
    table_id = {table_kind, t}
    table_kind = "named"
  end

  rule table_shown_as(f, {tk, t}, name) do
    decides_write(func: f, row: row)
    row = {table_id, _, _}
    table_id = {tk, t}
    tk != "named"
    tk != "handed_in"
    table_made_at(tk, t, n)
    ets_new(id: n, name: name)
  end

  # A sliced site's table, by the field it is kept under.
  rule table_shown_as(f, {"new", t}, "field " <> s) do
    decides_write(func: f, row: row)
    row = {table_id, _, _}
    table_id = {tk, t}
    tk = "new"
    sliced_table(ident: t, field: s)
  end

  rule table_shown_as(f, {"handed_in", t}, "param " <> p) do
    decides_write(func: f, row: row)
    row = {table_id, _, _}
    table_id = {table_kind, t}
    table_kind = "handed_in"
    param_table(func: f, pos: p, kind: "handed_in", ident: t)
  end

  @doc """
  How much an interleaving costs, strongest first: the finding is
  reported at its strongest harm.
  """
  relation ets_harm_rank(kind: symbol, rank: number)

  facts ets_harm_rank: [
          {"lost_update", 0},
          {"claim", 1},
          {"take", 2},
          {"guarded", 3},
          {"clobber", 4},
          {"state_delete", 5},
          {"minted", 6},
          {"decides_more", 7},
          {"stale_fill", 8}
        ]

  @doc """
  Report one finding per write, choosing strongest harm, then least read and meeting
  function (`OnePerWrite`). Group writes decided by the same read in one function as
  branches of one race; keep the strongest finding and attach other sites as evidence.
  """
  relation ets_best_rank(func: func_id, read: instr_id, write: instr_id, rank: min(number))

  rule ets_best_rank(func: f, read: r, write: w, rank: m) do
    ets_race(func: f, read: r, write: w, kind: k)
    ets_harm_rank(k, m)
  end

  instance ets_writes = OnePerWrite

  rule ets_writes.race(func: f, read: r, write: w, kind: "", rank: n) do
    ets_best_rank(func: f, read: r, write: w, rank: n)
  end

  rule ets_writes.write_in(s, f) do
    ets_race(write: s)
    ets_operation(id: s, func: f)
  end

  rule ets_writes.write_in(s, f) do
    ets_race(write: s)
    call_site(id: s, caller: f)
  end

  relation ets_check_then_act(
             mod: module_name,
             func: func_id,
             name: symbol,
             key: symbol,
             read: instr_id,
             write: instr_id,
             kind: symbol
           )

  output ets_check_then_act

  rule ets_check_then_act(mod: mod, func: f, name: t, key: key, read: r, write: w, kind: k) do
    ets_writes.reported(func: f, read: r, write: w)
    race_rank(func: f, read: r, write: w, rank: n)
    ets_harm_rank(k, n)
    ets_race(mod: mod, func: f, name: t, key: key, read: r, write: w2, kind: k)
    same_race(f, w, w2)
  end

  @doc """
  Group later writes with the reported write. Anchor at the first write and report the
  strongest harm across the group.
  """
  relation same_race(func: func_id, write: instr_id, other: instr_id), inline: true

  rule same_race(f, w, w), do: ets_writes.reported(func: f, write: w)
  rule same_race(f, w, w2), do: ets_writes.also_writes(w, w2, f)

  relation race_rank(func: func_id, read: instr_id, write: instr_id, rank: number)

  relation same_race_rank(func: func_id, read: instr_id, write: instr_id, rank: min(number))

  rule same_race_rank(func: f, read: r, write: w, rank: m) do
    same_race(f, w, w2)
    ets_best_rank(func: f, read: r, write: w2, rank: m)
  end

  rule race_rank(func: f, read: r, write: w, rank: n) do
    ets_writes.reported(func: f, read: r, write: w)
    same_race_rank(func: f, read: r, write: w, rank: n)
  end

  @doc """
  Related race sites: additional writes, other deciding/feeding reads, and conflicting
  rival writes, each with its reporting function.
  """
  relation ets_race_frame(write: instr_id, role: symbol, site: instr_id, func: func_id)
  output ets_race_frame

  rule ets_race_frame(write: w1, role: "also_writes", site: w2, func: f) do
    ets_writes.also_writes(w1, w2, f)
  end

  rule ets_race_frame(write: w, role: "read", site: r2, func: f2) do
    ets_check_then_act(read: r, write: w)
    ets_race(func: f2, read: r2, write: w)
    r2 != r
  end

  rule ets_race_frame(write: w_at, role: "rival", site: w2, func: h) do
    ets_check_then_act(func: f, read: r_at, write: w_at, kind: k)
    reported_at(f, r, r_at)
    reported_at(f, w, w_at)
    ets_harm_by(func: f, read: r, write: w, kind: k, rival_write: w2, rival_func: h)
    other_site(func: f, write: w, rival_write: w2, rival_func: h)
  end

  # Deletes by key that take rows other processes made
  #
  # :ets.delete/2 removes every row under a key. Where other processes make rows of their
  # own under it (an insert of a row holding the inserter's self()), a delete by key can
  # take a row its function never meant: one inserted after the function read the key's
  # rows (`after_read`), or one another process made after the function killed the
  # process the rows were for (`after_kill`). The read or the kill and the delete are in
  # one function. After a read, only plain inserts count: an insert_new cannot add a row
  # while the rows read are there.

  @doc "A delete by key, as opposed to deleting the table or one object."
  relation key_delete(delete: instr_id, func: func_id)

  rule key_delete(d, f) do
    ets_operation(id: d, func: f, operation: "delete", kind: "write")
    operation_key(operation: d)
  end

  @doc "An exit signal that may stop another process (stopping_exit: not `:normal`)."
  relation kills(site: instr_id, func: func_id)

  rule kills(e, f) do
    stopping_exit(id: e, func: f)
    remote_call(id: e, caller: f, mod: ":erlang", func: "exit", arity: 2)
  end

  @doc "Reads answering a key's rows."
  relation row_read_operation(operation: symbol)

  facts row_read_operation: [{"lookup"}, {"lookup_element"}, {"match"}, {"match_object"}]

  instance delete_order = RunsAfter

  rule delete_order.asked(r) do
    ets_operation(id: r, func: f, operation: op, kind: "read")
    row_read_operation(op)
    key_delete(func: f)
  end

  rule delete_order.asked(e) do
    kills(e, f)
    key_delete(func: f)
  end

  @doc """
  `func` deletes `key` of `table` at `delete` after `before`, a read of the same key or
  a kill.
  """
  relation broad_delete(
             func: func_id,
             before: instr_id,
             delete: instr_id,
             table: EtsTable,
             key_kind: symbol,
             key: symbol,
             kind: symbol
           )

  rule broad_delete(
         func: f,
         before: r,
         delete: d,
         table: table,
         key_kind: ks,
         key: k,
         kind: "after_read"
       ) do
    key_delete(d, f)
    ets_operation(id: r, func: f, operation: op, kind: "read")
    row_read_operation(op)
    delete_order.runs_after(r, d)
    operation_key(r, ks, k)
    ks != "dynamic"
    operation_key(d, ks, k)
    ets_operation_table(r, table)
    ets_operation_table(d, table)
  end

  rule broad_delete(
         func: f,
         before: e,
         delete: d,
         table: table,
         key_kind: ks,
         key: k,
         kind: "after_kill"
       ) do
    kills(e, f)
    key_delete(d, f)
    delete_order.runs_after(e, d)
    operation_key(d, ks, k)
    ets_operation_table(d, table)
  end

  @doc "An insert of a row holding the process making it: its own entry under the key."
  relation own_row_write(write: instr_id, operation: ets_insert)

  rule own_row_write(w, op) do
    ets_operation(id: w, operation: op, kind: "write")
    ets_insert_operation(op)
    ets_value(id: w, source: "self")
  end

  @doc "Another process can make its own row under the deleted key, through `rival_func`."
  relation takes_own_row(
             func: func_id,
             before: instr_id,
             delete: instr_id,
             rival_write: instr_id,
             rival_func: func_id
           )

  rule takes_own_row(func: f, before: b, delete: d, rival_write: w2, rival_func: h) do
    broad_delete(func: f, before: b, delete: d, table: table, key_kind: ks, key: k, kind: kind)
    rival_write(write: w2, func: h, table: table, key_kind: ks2, key: k2)
    own_row_write(w2, op)
    (kind = "after_kill") or (op = "insert")
    not keys_apart(ks: ks, k: k, ks2: ks2, k2: k2)
    concurrent(f, h, w2)
  end

  @doc "A table another process can write: public, or handed in by the program's users."
  relation writable_elsewhere(table: EtsTable)

  rule writable_elsewhere(table) do
    contended(table: table)
    table = {tk, t}
    race_table_public(tk, t)
  end

  rule writable_elsewhere(table) do
    contended(table: table)
    table = {tk, _}
    tk = "handed_in"
  end

  @doc """
  A delete by key on a shared table takes a row another process made for itself, which
  the function never read or which came after the kill. A delete ets_check_then_act reports
  is left to it.
  """
  relation broad_delete_race(func: func_id, before: instr_id, delete: instr_id, kind: symbol)

  rule broad_delete_race(func: f, before: b, delete: d, kind: kind) do
    broad_delete(func: f, before: b, delete: d, table: table, kind: kind)
    writable_elsewhere(table)
    takes_own_row(func: f, before: b, delete: d)
    not ets_check_then_act(write: d)
  end

  # One finding per function and trigger, at its first delete; the others are frames.
  instance broad_deletes = OnePerWrite

  rule broad_deletes.race(func: f, read: b, write: d, kind: kind, rank: 0) do
    broad_delete_race(func: f, before: b, delete: d, kind: kind)
  end

  rule broad_deletes.write_in(d, f), do: broad_delete_race(func: f, delete: d)

  relation ets_broad_delete(
             mod: module_name,
             func: func_id,
             name: symbol,
             key: symbol,
             before: instr_id,
             delete: instr_id,
             kind: symbol
           )

  output ets_broad_delete

  rule ets_broad_delete(mod: mod, func: f, name: name, key: k, before: b, delete: d, kind: kind) do
    broad_deletes.reported(func: f, read: b, write: d, kind: kind)
    broad_delete(func: f, before: b, delete: d, table: table, key: k, kind: kind)
    writable_elsewhere(table)
    deleted_table_shown_as(table, name)
    in_module(f, mod)
  end

  relation deleted_table_shown_as(table: EtsTable, name: symbol)

  rule deleted_table_shown_as(table, t) do
    contended(table: table)
    table = {tk, t}
    tk = "named"
  end

  rule deleted_table_shown_as(table, "field " <> s) do
    contended(table: table)
    table = {tk, t}
    tk = "new"
    sliced_table(ident: t, field: s)
  end

  rule deleted_table_shown_as(table, name) do
    contended(table: table)
    table = {tk, t}
    tk = "new"
    table_made_at(tk, t, n)
    ets_new(id: n, name: name)
  end

  rule deleted_table_shown_as(table, "an argument") do
    contended(table: table)
    table = {tk, _}
    tk = "handed_in"
  end

  relation ets_broad_delete_frame(delete: instr_id, role: symbol, site: instr_id, func: func_id)
  output ets_broad_delete_frame

  rule ets_broad_delete_frame(delete: d1, role: "also_deletes", site: d2, func: f) do
    broad_deletes.also_writes(d1, d2, f)
  end

  rule ets_broad_delete_frame(delete: d, role: "rival", site: w2, func: h) do
    ets_broad_delete(func: f, before: b, delete: d)
    takes_own_row(func: f, before: b, delete: d, rival_write: w2, rival_func: h)
  end

  # Premature publication
  #
  # A writer publishes value V in table A before creating the row keyed by V in B. A
  # concurrent reader can obtain V from A and fail on B's missing row. Write B before
  # publishing V; a losing insert_new publication may require cleanup.
  # Resolve writes through same-process helpers and translate parameter keys into caller
  # terms. `ets_effect_order` orders them within one iteration. Join value/key identities
  # and `EtsTable` identities without requiring a literal V.

  @doc """
  A writer publishes a value before its keyed row exists, and a concurrent reader can
  fail in that gap. reader_func supplies the reader's process context.
  """
  relation publish_order_race(
             writer: func_id,
             publish: instr_id,
             complete: instr_id,
             reader: instr_id,
             reader_func: func_id
           )

  rule publish_order_race(
         writer: writer,
         publish: publish,
         complete: complete,
         reader: reader,
         reader_func: reader_func
       ) do
    publishes_early(writer, publish, complete)
    fails_if_row_missing(reader, reader_func)
    looks_up_row_of(reader, complete)
    finds_published_value(reader, publish)
    can_read_in_the_gap(writer, reader_func)
  end

  @doc """
  The reader targets the completing write's shared table and can leak a missing-row
  exception. A matching local or all-caller rescue suppresses the crash.
  """
  relation looks_up_row_of(reader: instr_id, complete: instr_id)

  rule looks_up_row_of(r, w2) do
    readable_elsewhere(w2, bk, b)
    ets_table(r, bk, b)
  end

  @doc """
  A read of the published table hands its values out, and the reader's
  key may be one of them (key_may_come_from, below).
  """
  relation finds_published_value(reader: instr_id, publish: instr_id)

  rule finds_published_value(r, w1) do
    ets_table(w1, ak, a)
    handed_out_from(ak, a)
    key_may_come_from(r, ak, a)
  end

  @doc "A table some read hands a value out of (hands_out, below)."
  relation handed_out_from(kind: symbol, table: symbol)

  rule handed_out_from(ak, a) do
    ets_operation(id: ra, kind: "read")
    ets_table(ra, ak, a)
    hands_out(ra)
  end

  @doc """
  An explicit call instruction runs the callee on its caller's stack. runs_elsewhere
  applies only to execution edges lacking that direct call.
  """
  relation same_stack_site(site: instr_id, caller: func_id, callee: func_id)

  rule same_stack_site(c, f, g), do: local_call(id: c, caller: f, target: g)

  rule same_stack_site(c, f, g) do
    remote_call(id: c, caller: f, mod: m, func: n, arity: a)
    g = {:mfa, m, n, a}
    function_def(func: g)
  end

  relation object_insert(w: instr_id, func: func_id), inline: true

  rule object_insert(w, f), do: ets_operation(id: w, func: f, operation: "insert", kind: "write")

  rule object_insert(w, f) do
    ets_operation(id: w, func: f, operation: "insert_new", kind: "write")
  end

  relation reaches_insert(func: func_id)

  rule reaches_insert(f), do: object_insert(func: f)

  rule reaches_insert(f) do
    same_stack_site(caller: f, callee: g)
    reaches_insert(g)
  end

  relation lift_needed(func: func_id)

  rule lift_needed(f), do: ets_effect_order(func: f)

  rule lift_needed(g) do
    lift_needed(f)
    same_stack_site(caller: f, callee: g)
    reaches_insert(g)
  end

  @doc "`func` runs the insert `w` at `at`: w itself, or a call leading to it."
  relation insert_at(func: func_id, at: instr_id, w: instr_id), demand: lift_needed(func)

  rule insert_at(f, w, w) do
    object_insert(w, f)
  end

  rule insert_at(f, c, w) do
    same_stack_site(c, f, g)
    reaches_insert(g)
    insert_at(func: g, w: w)
  end

  @doc """
  The insert's key and the values past it, in `func`'s terms. A literal
  means the same everywhere; a parameter is what the call passes.
  """
  relation key_in(func: func_id, at: instr_id, w: instr_id, source: symbol, key: symbol)

  rule key_in(func: f, at: w, w: w, source: s, key: k) do
    insert_at(f, w, w)
    ets_key(w, s, k)
  end

  rule key_in(func: f, at: c, w: w, source: "literal", key: k) do
    insert_at(f, c, w)
    c != w
    same_stack_site(c, f, g)
    key_in(func: g, w: w, source: "literal", key: k)
  end

  rule key_in(func: f, at: c, w: w, source: s, key: k) do
    insert_at(f, c, w)
    c != w
    same_stack_site(c, f, g)
    key_in(func: g, w: w, source: "param", key: p)
    ets_call_arg(id: c, callee: g, pos: p, source: s, value: k)
  end

  relation value_in(
             func: func_id,
             at: instr_id,
             w: instr_id,
             pos: number,
             source: symbol,
             value: symbol
           )

  rule value_in(func: f, at: w, w: w, pos: pos, source: s, value: v) do
    insert_at(f, w, w)
    ets_value(id: w, pos: pos, source: s, value: v)
  end

  rule value_in(func: f, at: c, w: w, pos: pos, source: "literal", value: v) do
    insert_at(f, c, w)
    c != w
    same_stack_site(c, f, g)
    value_in(func: g, w: w, pos: pos, source: "literal", value: v)
  end

  rule value_in(func: f, at: c, w: w, pos: pos, source: s, value: v) do
    insert_at(f, c, w)
    c != w
    same_stack_site(c, f, g)
    value_in(func: g, w: w, pos: pos, source: "param", value: p)
    ets_call_arg(id: c, callee: g, pos: p, source: s, value: v)
  end

  @doc """
  W1 stores V in table A; W2 stores a row keyed by V in table B. Literal V needs no
  read from A.
  """
  relation publish_candidate(func: func_id, publish: instr_id, complete: instr_id)

  rule publish_candidate(f, w1, w2) do
    ets_effect_order(f, a1, a2)
    insert_at(f, a1, w1)
    insert_at(f, a2, w2)
    w1 != w2
    value_in(func: f, at: a1, w: w1, source: vs, value: v)
    vs != "literal"
    key_in(func: f, at: a2, w: w2, source: vs, key: v)
  end

  @doc """
  Require two distinct rows: V is a non-key value in the published row and the
  completing row's key. The tables may be the same. Rewriting one key twice is not
  publication.
  """
  relation publishes_early(func: func_id, publish: instr_id, complete: instr_id)

  rule publishes_early(f, w1, w2) do
    publish_candidate(f, w1, w2)
    ets_table(id: w1)
    ets_table(id: w2)
    insert_at(f, a1, w1)
    value_in(func: f, at: a1, w: w1, source: vs, value: v)
    key_in(func: f, at: a1, w: w1, source: ks)
    key_in(func: f, w: w2, source: vs, key: v)
    vs != ks
  end

  rule publishes_early(f, w1, w2) do
    publish_candidate(f, w1, w2)
    ets_table(id: w1)
    ets_table(id: w2)
    insert_at(f, a1, w1)
    value_in(func: f, at: a1, w: w1, source: vs, value: v)
    key_in(func: f, at: a1, w: w1, key: k)
    key_in(func: f, w: w2, source: vs, key: v)
    v != k
  end

  @doc """
  Reads that raise on a missing row. Exclude default-taking lookup_element/4 and
  update_counter/4, and update_element, which returns false.
  """
  relation raises_if_row_missing(r: instr_id, func: func_id)

  rule raises_if_row_missing(r, g) do
    ets_operation(id: r, func: g, operation: op)
    remote_call(id: r, mod: m, func: op, arity: a)
    ets_raises_without_row(m, op, a)
  end

  @doc "A read of A that hands out what it found: the way V reaches a reader."
  relation hands_out(r: instr_id)

  rule hands_out(r) do
    ets_operation(id: r, operation: "lookup")
    returns_depends(kind: "site", source: r)
  end

  rule hands_out(r) do
    ets_operation(id: r, operation: "lookup")
    site_reads(kind: "site", source: r)
  end

  rule hands_out(r) do
    ets_operation(id: r, operation: "lookup")
    call_arg_reads(kind: "site", source: r)
  end

  rule hands_out(r) do
    ets_operation(id: r, operation: op, kind: "read")
    op != "lookup"
    op != "member"
    op != "info"
  end

  @doc """
  The operation may access a table readable by another process.
  table_readable_elsewhere resolves field tables through their extracted names.
  """
  relation readable_elsewhere(id: instr_id, kind: symbol, ident: symbol)

  rule readable_elsewhere(id, k, t) do
    ets_table(id, k, t)
    table_readable_elsewhere(k, t)
  end

  @doc """
  Candidate readers raise on missing rows in a completing table. Exclude literal keys,
  which cannot have been obtained from the published value.
  """
  relation gap_reader(
             reader: instr_id,
             reader_func: func_id,
             published_kind: symbol,
             published: symbol
           )

  rule gap_reader(reader: r, reader_func: g, published_kind: ak, published: a) do
    publishes_early(publish: w1, complete: w2)
    ets_table(w1, ak, a)
    handed_out_from(ak, a)
    fails_if_row_missing(r, g)
    looks_up_row_of(r, w2)
    ets_key(id: r, source: ks)
    ks != "literal"
  end

  @doc """
  Reader key provenance

  The key must derive from the published table or an unknown external parameter/call
  result. Keys known to come from unrelated sources cannot hold its published values.
  """
  relation key_needed(func: func_id, kind: symbol, source: symbol)

  rule key_needed(g, "param", p) do
    gap_reader(reader: r, reader_func: g)
    ets_key(r, "param", p)
  end

  rule key_needed(g, k, s) do
    gap_reader(reader: r, reader_func: g)
    ets_key(id: r, source: ks)
    ks != "param"
    site_reads(site: r, func: g, kind: k, source: s)
  end

  rule key_needed(c, k, s) do
    key_needed(g, "param", p)
    call_arg_reads(caller: c, callee: g, arg_pos: n, kind: k, source: s)
    p = to_string(n)
  end

  rule key_needed(h, k, s) do
    key_needed(kind: "call", source: called)
    returns_depends(h, k, s)
    func_text(h, called)
  end

  relation from_table(func: func_id, kind: symbol, source: symbol, tk: symbol, t: symbol),
    demand: key_needed(func, kind, source)

  rule from_table(func: g, kind: "site", source: ra, tk: tk, t: t) do
    ets_operation(id: ra, func: g, kind: "read")
    ets_table(ra, tk, t)
  end

  rule from_table(func: g, kind: "call", source: called, tk: tk, t: t) do
    returns_depends(h, k, s)
    from_table(func: h, kind: k, source: s, tk: tk, t: t)
    func_text(h, called)
  end

  rule from_table(func: g, kind: "param", source: p, tk: tk, t: t) do
    call_arg_reads(caller: c, callee: g, arg_pos: n, kind: k, source: s)
    p = to_string(n)
    from_table(func: c, kind: k, source: s, tk: tk, t: t)
  end

  @doc "Sources whose origin the program does not show."
  relation open_source(func: func_id, kind: symbol, source: symbol)

  rule open_source(g, "param", p) do
    key_needed(g, "param", p)
    api_export(g)
  end

  rule open_source(g, "param", p) do
    key_needed(g, "param", p)
    fun_ref(callee: g)
  end

  rule open_source(g, "call", called) do
    key_needed(g, "call", called)
    not returns_tracked(called)
  end

  rule open_source(g, k, s) do
    key_needed(g, "param", p)
    call_arg_reads(caller: c, callee: g, arg_pos: n, kind: k, source: s)
    p = to_string(n)
    open_source(c, k, s)
  end

  rule open_source(g, "call", called) do
    key_needed(g, "call", called)
    returns_depends(h, k, s)
    open_source(h, k, s)
    func_text(h, called)
  end

  @doc "A function returns_depends has a row of, as a call source spells it."
  relation returns_tracked(called: symbol)

  rule returns_tracked(called) do
    returns_depends(func: h)
    func_text(h, called)
  end

  @doc """
  An unknown-origin key may be the published value when it reads a different table. If
  both mappings share one table, require evidence that the reader extracted V there;
  otherwise it might be reading the already-published row itself.
  """
  relation key_may_come_from(r: instr_id, tk: symbol, t: symbol)

  rule key_may_come_from(r, tk, t) do
    gap_reader(reader: r, reader_func: g, published_kind: tk, published: t)
    ets_key(r, "param", p)
    from_table(func: g, kind: "param", source: p, tk: tk, t: t)
  end

  rule key_may_come_from(r, tk, t) do
    gap_reader(reader: r, reader_func: g, published_kind: tk, published: t)
    ets_key(r, "param", p)
    open_source(g, "param", p)
    not ets_table(r, tk, t)
  end

  rule key_may_come_from(r, tk, t) do
    gap_reader(reader: r, reader_func: g, published_kind: tk, published: t)
    ets_key(id: r, source: ks)
    ks != "param"
    site_reads(site: r, func: g, kind: k, source: s)
    from_table(func: g, kind: k, source: s, tk: tk, t: t)
  end

  rule key_may_come_from(r, tk, t) do
    gap_reader(reader: r, reader_func: g, published_kind: tk, published: t)
    ets_key(id: r, source: ks)
    ks != "param"
    site_reads(site: r, func: g, kind: k, source: s)
    open_source(g, k, s)
    not ets_table(r, tk, t)
  end

  @doc """
  The writers and readers whose processes are asked about: the race
  but for the processes.
  """
  relation gap_read(writer: func_id, reader_func: func_id)

  rule gap_read(writer, reader_func) do
    publishes_early(writer, publish, complete)
    fails_if_row_missing(reader, reader_func)
    looks_up_row_of(reader, complete)
    finds_published_value(reader, publish)
  end

  rule runs.seed(f), do: gap_read(writer: f)
  rule runs.seed(g), do: gap_read(reader_func: g)

  @doc """
  The reader can run between the writes, either through concurrent instances or in a
  process distinct from the writer.
  """
  relation can_read_in_the_gap(writer: func_id, reader_func: func_id)

  rule can_read_in_the_gap(f, g) do
    gap_read(f, g)
    not runs.single_process(f)
  end

  rule can_read_in_the_gap(f, g) do
    gap_read(f, g)
    not runs.single_process(g)
  end

  rule can_read_in_the_gap(f, g) do
    gap_read(f, g)
    runs.beside_single_process(f, g)
  end

  @doc """
  Table identity is its kind plus name, allocation site, or module and field path for
  "named", "new", or "field", respectively.
  """
  relation ets_publish_order(
             mod: module_name,
             func: func_id,
             published_kind: symbol,
             published_in: symbol,
             completed_kind: symbol,
             completed_in: symbol,
             publish: instr_id,
             complete: instr_id,
             reader: instr_id
           )

  output ets_publish_order

  rule ets_publish_order(
         mod: mod,
         func: writer,
         published_kind: pub_kind,
         published_in: pub_table,
         completed_kind: row_kind,
         completed_in: row_table,
         publish: publish,
         complete: complete,
         reader: reader
       ) do
    publish_order_race(writer: writer, publish: publish, complete: complete, reader: reader)
    in_module(writer, mod)
    ets_table(publish, pub_kind, pub_table)
    ets_table(complete, row_kind, row_table)
    ets_table(reader, row_kind, row_table)
  end

  # Rows removed between check and use
  #
  # A read establishes row presence, then an operation such as update_counter/3 or
  # lookup_element/3 raises if the row disappears. Follow the pair across functions with
  # `CheckThenAct`. A concurrent take, row deletion, bulk deletion, or table deletion can
  # be the remover.
  # Unknown remover keys may match; exclude only keys considered disjoint, including
  # another process's self() row and distinct literal/computed-key classes.

  instance missing = CheckThenAct

  # Use table_source identities on both sides. Names, allocation sites and handed-in
  # tables retain identity across functions; fields retain it within their module.
  rule missing.check(site: read, func: func, rs: source, r: table, ks: key_kind, k: key) do
    deciding_read(read, func)

    table_and_key(
      operation: read,
      table_kind: table_kind,
      table: table,
      key_kind: key_kind,
      key: key
    )

    table_source(table_kind, source)
  end

  rule missing.act(site: act, func: func, rs: source, r: table, ks: key_kind, k: key) do
    raises_if_row_missing(act, func)

    table_and_key(
      operation: act,
      table_kind: table_kind,
      table: table,
      key_kind: key_kind,
      key: key
    )

    table_source(table_kind, source)
  end

  # Express the rule through whole-table helper relations. Each table carries both
  # EtsTable identity columns, keeping kind handling inside the helpers.

  @doc "A read that decides whether a row is there."
  relation checks_row_exists(check: instr_id)

  rule checks_row_exists(check), do: deciding_read(read: check)

  @doc """
  A missing-row exception can escape through the act and its call path (`Escape`).
  Check from the pair's meeting function, or the publication reader itself.
  """
  relation fails_if_row_missing(act: instr_id, func: func_id)

  rule fails_if_row_missing(act, func) do
    missing.meets(f: func, a: act)
    row_miss.escapes(act, func, "badarg")
  end

  rule fails_if_row_missing(reader, reader_func) do
    reads_completed_row(reader, reader_func)
    row_miss.escapes(reader, reader_func, "badarg")
  end

  # Check handlers at the act and intervening call sites. An unrelated rescue elsewhere
  # in a function does not cover the act.
  instance row_miss = Escape

  rule row_miss.asked(site: act, site_func: g, func: f, raise: "badarg") do
    missing.meets(f: f, a: act)
    raises_if_row_missing(act, g)
  end

  rule row_miss.asked(site: reader, site_func: g, func: g, raise: "badarg") do
    reads_completed_row(reader, g)
  end

  @doc """
  A publication-order race reader: a read that raises on a missing row in a table
  completed after early publication.
  """
  relation reads_completed_row(reader: instr_id, reader_func: func_id)

  rule reads_completed_row(r, g) do
    publishes_early(complete: complete)
    raises_if_row_missing(r, g)
    looks_up_row_of(r, complete)
  end

  @doc """
  A table accessible from another process. Tables created outside the facts, under
  unresolved names, or supplied externally are assumed shared; no visible allocation
  proves them private.
  """
  relation shared_table(act: instr_id, table: EtsTable)

  rule shared_table(act, {tk, t}), do: readable_elsewhere(act, tk, t)

  rule shared_table(act, {tk, t}) do
    ets_table(act, tk, t)
    table_made_out_of_view(tk, t)
  end

  @doc """
  An operation that deletes rows of the table: take, delete,
  delete_object, select_delete, match_delete, or deleting them all.
  """
  relation removes_rows(remover: instr_id, table: EtsTable)

  rule removes_rows(d, {tk, t}) do
    ets_operation(id: d, operation: op)
    ets_removal_operation(op)
    ets_table(d, tk, t)
  end

  @doc "The pairs the rule asks about, for the questions it asks of processes."
  relation found_row_act(func: func_id, table: EtsTable)

  rule found_row_act(func, table) do
    decides(func: func, use: act, row: row)
    row = {table, _, _}
    fails_if_row_missing(act, func)
    shared_table(act, table)
  end

  @doc "The keys of those pairs, the only keys a removal's key is compared with."
  relation found_key(key_kind: symbol, key: symbol)

  rule found_key(ks, k) do
    decides(func: func, use: act, row: row)
    row = {table, ks, k}
    fails_if_row_missing(act, func)
    shared_table(act, table)
  end

  relation remover_in(remover: instr_id, func: func_id)

  rule remover_in(d, h) do
    found_row_act(table: table)
    removes_rows(d, table)
    ets_operation(id: d, func: h)
  end

  rule runs.seed(f), do: found_row_act(func: f)
  rule runs.seed(h), do: remover_in(func: h)

  @doc "The remover's key can never be the pair's key (ks, k)."
  relation keyed_apart(remover: instr_id, key_kind: symbol, key: symbol)

  rule keyed_apart(d, "self", "") do
    remover_in(remover: d)
    ets_key(d, "self", "")
  end

  rule keyed_apart(d, "self", "") do
    remover_in(remover: d)
    ets_key(id: d, source: "literal")
  end

  rule keyed_apart(d, "literal", k) do
    remover_in(remover: d)
    ets_key(d, "self", "")
    found_key("literal", k)
  end

  rule keyed_apart(d, "literal", k) do
    remover_in(remover: d)
    ets_key(d, "literal", k2)
    found_key("literal", k)
    k != k2
  end

  rule keyed_apart(d, ks, k) do
    remover_in(remover: d)
    ets_key(id: d, source: "literal")
    found_key(ks, k)
    ks != "literal"
    ks != "self"
    ks != "any"
  end

  # A row is a table plus a key, represented using CheckThenAct's key kind and value.
  type EtsRow :: record(table: EtsTable, key_kind: symbol, key: symbol)

  @doc """
  In `func`, the check's result decides whether the use runs, on one row
  (CheckThenAct's meets, followed across calls).
  """
  relation decides(func: func_id, check: instr_id, use: instr_id, row: EtsRow)

  rule decides(func: func, check: check, use: use, row: {{tk, t}, ks, k}) do
    missing.meets(f: func, c: check, a: use, rs: source, r: t, ks: ks, k: k)
    table_source(tk, source)
  end

  @doc "The use's table is one other processes can reach."
  relation on_shared_table(use: instr_id)

  rule on_shared_table(use) do
    ets_table(use, tk, t)
    shared_table(use, table_id)
    table_id = {tk, t}
  end

  @doc "A removal on the row's table whose key can be the row's key."
  relation removes_row(remove: instr_id, row: EtsRow)

  rule removes_row(remove, row) do
    decided_row(row: row, table: table, key_kind: ks, key: k)
    removes_rows(remove, table)
    not keyed_apart(remove, ks, k)
  end

  @doc """
  A row some check decides, with its table and key as columns of their own, so a
  negation can read them.
  """
  relation decided_row(row: EtsRow, table: EtsTable, key_kind: symbol, key: symbol)

  rule decided_row(row: row, table: table, key_kind: ks, key: k) do
    decides(row: row)
    row = {table, ks, k}
  end

  @doc """
  The removal may run in another process: the pair is multi-process, or a separate
  process reaches the remover. Without ordering, it can occur between check and use.
  """
  relation runs_in_another_process(remove: instr_id, func: func_id)

  rule runs_in_another_process(d, f) do
    found_row_act(f, table)
    removes_rows(d, table)
    not runs.single_process(f)
  end

  rule runs_in_another_process(d, f) do
    found_row_act(f, table)
    removes_rows(d, table)
    remover_in(d, h)
    runs.beside_single_process(f, h)
  end

  @doc """
  A presence check guards an operation requiring the row, but another process can
  remove it between check and use.
  """
  relation missing_row_race(
             func: func_id,
             check: instr_id,
             use: instr_id,
             remove: instr_id,
             row: EtsRow
           )

  rule missing_row_race(func: func, check: check, use: use, remove: remove, row: row) do
    checks_row_exists(check)
    decides(func: func, check: check, use: use, row: row)
    fails_if_row_missing(use, func)
    on_shared_table(use)
    removes_row(remove, row)
    runs_in_another_process(remove, func)
  end

  relation ets_missing_row(
             mod: module_name,
             func: func_id,
             table_kind: symbol,
             table: symbol,
             check: instr_id,
             act: instr_id,
             remover: instr_id
           )

  output ets_missing_row

  rule ets_missing_row(
         mod: mod,
         func: func,
         table_kind: table_kind,
         table: table,
         check: check,
         act: use,
         remover: remove
       ) do
    missing_row_race(func: func, check: check, use: use, remove: remove, row: row)
    row = {table_id, _, _}
    table_id = {table_kind, table}
    in_module(func, mod)
  end

  # Mnesia dirty check-then-act
  #
  # Dirty operations bypass transaction serialization. Require a dependent read/write
  # pair and a competing writer; transactions or dirty_update_counter can provide
  # atomicity. A sole writer is exempt.
  # Known limit: sole-process classification is per node. Replicated tables may have one
  # such writer on each node, but runtime replica lists are unavailable, so this
  # exemption can miss distributed races.

  @doc """
  A dirty same-record pair with a concurrent writer, no shared cluster-lock proof, and
  a harm witness. func is the pair's meeting function.
  """
  relation dirty_read_then_write_race(
             func: func_id,
             read: instr_id,
             write: instr_id,
             record: MnesiaRecord,
             harm: symbol
           )

  rule dirty_read_then_write_race(
         func: func,
         read: read,
         write: write,
         record: {table, key},
         harm: harm
       ) do
    decides_dirty_write(func: func, read: read, write: write, record: row)
    row = {table, key}
    written_by_another_process(table, func)
    not serialized_by_lock(func, table)
    record_race_kind(func: func, read: read, write: write, kind: harm)
  end

  # A Mnesia record uses a cluster-wide table name and key. Mnesia and ETS identities
  # remain separate even when their table names match.
  type MnesiaRecord :: record(table: symbol, key: symbol)

  @doc """
  In `func`, the dirty read's result decides whether the dirty write
  runs, or feeds what it stores, on one record (reads_then_writes_record,
  below).
  """
  relation decides_dirty_write(
             func: func_id,
             read: instr_id,
             write: instr_id,
             record: MnesiaRecord
           )

  rule decides_dirty_write(func: f, read: r, write: w, record: {t, k}) do
    reads_then_writes_record(func: f, read: r, write: w, table: t, key: k)
  end

  instance records = CheckThenAct

  rule records.check(site: read, func: func, rs: table_kind, r: table, ks: key_kind, k: key) do
    mnesia_operation(
      id: read,
      func: func,
      kind: "read",
      table_source: table_kind,
      table: table,
      key_source: key_kind,
      key: key
    )
  end

  rule records.act(site: write, func: func, rs: table_kind, r: table, ks: key_kind, k: key) do
    mnesia_operation(
      id: write,
      func: func,
      operation: op,
      kind: "write",
      table_source: table_kind,
      table: table,
      key_source: key_kind,
      key: key
    )

    dirty_write_operation(op)
  end

  @doc """
  Dirty writes are candidate acts. Transactional writes and dirty_update_counter may
  compete or restore table contents, but are not candidate acts.
  """
  relation dirty_write_operation(operation: symbol)

  facts dirty_write_operation: [{"dirty_write"}, {"dirty_delete"}, {"dirty_delete_object"}]

  relation reads_then_writes_record(
             func: func_id,
             read: instr_id,
             write: instr_id,
             table: symbol,
             key: symbol
           )

  rule reads_then_writes_record(func: f, read: r, write: w, table: t, key: k) do
    records.meets(f: f, c: r, a: w, rs: "literal", r: t, k: k)
  end

  rule reads_then_writes_record(func: f, read: r, write: w, table: t, key: k) do
    records.meets(f: f, c: r, a: w, rs: "param", r: p, k: k)
    record_table_at_param(f, p, t)
  end

  rule reads_then_writes_record(func: f, read: r, write: w, table: t, key: k) do
    records.meets(f: f, c: r, a: w, rs: "element 0", r: p, k: k)
    table_at_record(f, p, t)
  end

  @doc "The table parameters a check/act meeting point or a write names its table by."
  relation record_table_needed(func: func_id, pos: symbol), inline: true

  rule record_table_needed(f, p), do: records.meets(f: f, rs: "param", r: p)

  @doc """
  The tables such a parameter may name: the literals its callers hand it through any
  chain of forwarding callers (the values stage's param_value).
  """
  relation record_table_at_param(func: func_id, pos: symbol, name: symbol),
    demand: record_table_needed(func, pos)

  rule record_table_at_param(f, p, name) do
    param_value(f, p, name)
  end

  @doc """
  A whole record's first tuple element names its Mnesia table. Resolve that element
  through forwarding callers.
  """
  relation record_param_needed(func: func_id, pos: symbol)

  rule record_param_needed(f, p), do: records.meets(f: f, rs: "element 0", r: p)

  rule record_param_needed(c, to_string(m)) do
    record_param_needed(f, p)
    call_arg_forward(caller: c, callee: f, arg_pos: n, forward_pos: m)
    p = to_string(n)
  end

  relation table_at_record(func: func_id, pos: symbol, name: symbol),
    demand: record_param_needed(func, pos)

  rule table_at_record(f, p, t) do
    call_arg_tuple(callee: f, arg_pos: n, index: 0, source: "literal", value: t)
    p = to_string(n)
  end

  rule table_at_record(f, p, t) do
    call_arg_forward(caller: c, callee: f, arg_pos: n, forward_pos: m)
    p = to_string(n)
    table_at_record(c, m_text, t)
    m_text = to_string(m)
  end

  rule runs.seed(f), do: reads_then_writes_record(func: f)
  rule runs.seed(f), do: mnesia_operation(func: f, kind: "write")

  @doc """
  Another process can write between the pair's read and write, either by running func
  concurrently or through a separate table writer.
  """
  relation written_by_another_process(table: symbol, func: func_id)

  rule written_by_another_process(t, f) do
    reads_then_writes_record(func: f, table: t)
    not runs.single_process(f)
  end

  rule written_by_another_process(t, f) do
    reads_then_writes_record(func: f, table: t)
    mnesia_write_table(func: g, table: t)
    runs.beside_single_process(f, g)
  end

  @doc """
  External cluster locks

  Treat dirty writes as serialized when every writer runs under a global.trans closure
  or an exclusively called private helper. Assumptions: any closure built by a function
  calling global.trans may be its body, and different lock identities are not
  distinguished. Both can suppress real races.
  """
  relation locked_closure(func: func_id)

  rule locked_closure(c) do
    global_operation(func: f, operation: "trans")
    closure_def(f, c)
  end

  relation called_unlocked(func: func_id)

  rule called_unlocked(g) do
    mnesia_write_table(func: g)
    call_edge(h, g)
    not locked_closure(h)
  end

  relation under_lock(func: func_id)

  rule under_lock(g), do: locked_closure(g)

  rule under_lock(g) do
    mnesia_write_table(func: g)
    function_def(func: g, exported: 0)
    call_edge(callee: g)
    not called_unlocked(g)
  end

  relation unlocked_writer(table: symbol)

  rule unlocked_writer(t) do
    mnesia_write_table(func: g, table: t)
    not under_lock(g)
  end

  relation serialized_by_lock(func: func_id, table: symbol)

  rule serialized_by_lock(f, t) do
    reads_then_writes_record(func: f, table: t)
    under_lock(f)
    not unlocked_writer(t)
  end

  @doc """
  Resolve Mnesia write tables from literals, caller parameters, or record element 0.
  Transactional writes and atomic counters are also rivals to unlocked dirty pairs.
  """
  relation mnesia_write_table(write: instr_id, func: func_id, table: symbol)

  rule mnesia_write_table(w, f, t) do
    mnesia_operation(id: w, func: f, kind: "write", table_source: "literal", table: t)
  end

  rule mnesia_write_table(w, f, t) do
    mnesia_operation(id: w, func: f, kind: "write", table_source: "param", table: p)
    record_table_at_param(f, p, t)
  end

  rule mnesia_write_table(w, f, t) do
    mnesia_operation(id: w, func: f, kind: "write", table_source: "element 0", table: p)
    table_at_record(f, p, t)
  end

  rule record_param_needed(f, p) do
    mnesia_operation(func: f, kind: "write", table_source: "element 0", table: p)
  end

  # A dirty write stores a value derived from a Mnesia read along some caller path. See
  # MadeOfRead.
  instance record_made = MadeOfRead

  rule record_made.read(r), do: mnesia_operation(id: r, kind: "read")

  rule record_made.write(w, h) do
    mnesia_write_table(write: w, func: h)
    mnesia_operation(id: w, operation: op)
    (op = "dirty_write") or (op = "write")
  end

  rule record_table_needed(f, p) do
    mnesia_operation(func: f, kind: "write", table_source: "param", table: p)
  end

  @doc """
  A pair another process can interleave: the race but for its harm,
  what the harms below are asked of.
  """
  relation racing_record_pair(func: func_id, read: instr_id, write: instr_id)

  rule racing_record_pair(f, r, w) do
    reads_then_writes_record(func: f, read: r, write: w, table: t)
    written_by_another_process(t, f)
    not serialized_by_lock(f, t)
  end

  @doc "Which dirty operation a Mnesia call is."
  relation dirty_operation(site: instr_id, operation: symbol)

  rule dirty_operation(site, op), do: mnesia_operation(id: site, operation: op)

  @doc """
  Mnesia rivals

  A dirty or transactional write can rival the pair after its process starts, if it
  runs in another process or the pair itself runs concurrently. Distinct literal keys
  and newly minted keys are disjoint; parameter keys may identify any record.
  """
  relation record_rival(
             func: func_id,
             read: instr_id,
             write: instr_id,
             rival_write: instr_id,
             rival_func: func_id
           )

  rule record_rival(func: f, read: r, write: w, rival_write: w2, rival_func: g) do
    racing_record_pair(f, r, w)
    reads_then_writes_record(func: f, read: r, write: w, table: t)
    not runs.single_process(f)
    mnesia_write_table(w2, g, t)
    w2 != w
    writes_after_start(g)
    not records_apart(w, w2)
  end

  rule record_rival(func: f, read: r, write: w, rival_write: w2, rival_func: g) do
    racing_record_pair(f, r, w)
    reads_then_writes_record(func: f, read: r, write: w, table: t)
    runs.single_process(f)
    runs.entry_reaches(m, f)
    mnesia_write_table(w2, g, t)
    # Another process runs g after startup while m runs f.
    (runs.up_reaches(m2, g) and m2 != m and not runs.handed_off(m2, m, f) and
       not runs.handed_off(m, m2, g)) or
      (runs.seed(g) and request_entry(func: e) and runs.walk.reaches(e, g)) or
      (runs.seed(g) and runs.outside_reaches(g))

    not records_apart(w, w2)
  end

  rule writer_walk.seed(g, g), do: mnesia_write_table(func: g)

  relation records_apart(write: instr_id, rival_write: instr_id)

  rule records_apart(w, w2) do
    racing_record_pair(write: w)
    mnesia_operation(id: w, key_source: "literal", key: k)
    mnesia_write_table(write: w2)
    mnesia_operation(id: w2, key_source: "literal", key: k2)
    k != k2
  end

  rule records_apart(w, w2) do
    racing_record_pair(write: w)
    mnesia_write_table(write: w2)
    mnesia_operation(id: w2, key_source: "local", key: made)
    minted_value(made)
  end

  @doc """
  A freshly generated reference, monitor, unique integer or random value, including one
  returned through a project wrapper.
  """
  relation minted_value(site: instr_id)

  rule minted_value(made) do
    remote_call(id: made, mod: m, func: n, arity: a)
    minting_call(m, n, a)
  end

  rule minted_value(made) do
    remote_call(id: made, mod: m, func: n, arity: a)
    mints(mfa)
    mfa = {:mfa, m, n, a}
  end

  rule minted_value(made) do
    local_call(id: made, target: g)
    mints(g)
  end

  @doc "A writer that writes the record back from a read, or counts in it."
  relation record_counts_in(write: instr_id), inline: true

  rule record_counts_in(w), do: record_made.stores(w)
  rule record_counts_in(w), do: mnesia_operation(id: w, operation: "dirty_update_counter")

  @doc "A writer that removes the record."
  relation record_removes(write: instr_id)

  rule record_removes(w) do
    mnesia_operation(id: w, operation: op, kind: "write")

    (op = "dirty_delete") or (op = "delete") or (op = "dirty_delete_object") or
      (op = "delete_object")
  end

  @doc """
  A writer creates independent record state rather than a cached refill computed from a
  call or another store after a miss.
  """
  relation record_makes_own(write: instr_id)

  rule record_makes_own(w) do
    mnesia_operation(id: w, operation: op, kind: "write")
    (op = "dirty_write") or (op = "write")
    not record_carried.fills(write: w)
  end

  # Mnesia harm and finding selection
  # - unique: concurrent non-key searches find nothing and insert duplicate logical
  # records under separate keys.
  # - lost_update: read-derived writes overwrite a rival's change.
  # - guarded: a value comparison permits writes that can land out of order.
  # - claim: both callers receive a success verdict; returning record data alone is not a
  # claim.
  # - delete: deletion removes a rival's replacement, returns the same removed value
  # twice, or repeats an external effect. delete_object only has the latter two hazards.
  # - decides_more: the read also controls another write, send, or external effect.
  # - fill: a fresh refill overwrites an intervening removal or change.
  # Require a harm witness. Choose one finding per write by strongest kind, then prefer a
  # read local to the write, then the least read. Combine branches decided by the same
  # read and attach other reads, writes, and external rivals as `mnesia_race_frame`
  # evidence.

  @doc "A read that finds records by something other than their key."
  relation searches(read: instr_id)

  rule searches(r), do: mnesia_operation(id: r, kind: "read", key_source: "any")

  # Made of this pair's read (PairCarries, clientlib/check_then_act.dl).
  instance record_carried = PairCarries, pair: racing_record_pair, fresh: fill_source

  rule record_carried.read_in(r, g), do: mnesia_operation(id: r, func: g, kind: "read")
  rule record_carried.write_in(w, h), do: records.act(site: w, func: h)

  @doc """
  The decision a pair makes leaves the function, as decision_escapes
  asks of ETS.
  """
  relation record_decision_returned(meet: func_id, func: func_id, check: instr_id)

  rule record_decision_returned(f, f, c) do
    reads_then_writes_record(func: f, read: c)
    records.carries(f: f, kind: kind, source: src, c: c)
    returns_depends(f, kind, src)
  end

  rule record_decision_returned(f, g, c) do
    record_decision_returned(f, h, c)
    func_text(h, called)
    records.carries(f: g, kind: "call", source: called, c: c)
    returns_depends(g, "call", called)
  end

  relation record_decision_escapes(meet: func_id, check: instr_id)

  rule record_decision_escapes(f, c) do
    record_decision_returned(f, g, c)
    func_text(g, called)
    call_decided(kind: "call", source: called)
  end

  rule record_decision_escapes(f, c) do
    record_decision_returned(f, g, c)
    api_export(g)
    not callee_returns(g, "constant")
  end

  @doc "The pair's own path, as pair_path is for ETS."
  relation record_path(meet: func_id, check: instr_id, func: func_id)

  rule record_path(f, c, f), do: reads_then_writes_record(func: f, read: c)

  rule record_path(f, c, g) do
    reads_then_writes_record(func: f, read: c)
    records.carried_through(f, c, through)
    function_of_text(through, g)
  end

  # The ETS rule's decision_sends, for records (DecisionSends).
  instance record_sends = DecisionSends

  rule record_sends.carried(meet: f, func: g, kind: kind, source: src, read: r) do
    record_path(f, r, g)
    records.carries(f: g, kind: kind, source: src, c: r)
  end

  relation record_decision_sends(meet: func_id, read: instr_id), inline: true

  rule record_decision_sends(f, r), do: record_sends.sends(f, r)

  @doc """
  A guard compares record data, starting at element 2 after the table and key, against
  a value stored by the write.
  """
  relation guards_record(meet: func_id, read: instr_id, write: instr_id)

  rule guards_record(f, r, w) do
    reads_then_writes_record(func: f, read: r, write: w)
    record_path(f, r, g)
    records.carries(f: g, kind: kind, source: src, c: r)
    field_compared(func: g, kind: kind, source: src, pos: pos, other_kind: ok, other_source: os)
    pos >= 2
    records.act(site: w, func: g)
    site_reads(site: w, func: g, kind: ok, source: os)
  end

  rule guards_record(f, r, w) do
    reads_then_writes_record(func: f, read: r, write: w)
    record_path(f, r, g)
    records.carries(f: g, kind: kind, source: src, c: r)
    field_compared(func: g, kind: kind, source: src, pos: pos, other_kind: ok, other_source: os)
    pos >= 2
    records.act(site: w, func: h)
    site_reads(site: w, func: h, kind: "param", source: q)
    call_arg_reads(caller: g, callee: h, arg_pos: n, kind: ok, source: os)
    q = to_string(n)
  end

  @doc """
  Mutually exclusive dirty writes are alternative branches, not additional effects.
  Another write on the same path, such as a charge after a marker, does count.
  """
  relation other_branch(site: instr_id, write: instr_id)

  rule other_branch(s, w) do
    reads_then_writes_record(write: w)
    exclusive_writes(s, w)
  end

  @doc """
  Two dirty writes of one function that no trip through the function
  makes both of (mnesia_write_order orders neither).
  """
  relation exclusive_writes(first: instr_id, second: instr_id)

  rule exclusive_writes(w1, w2) do
    mnesia_operation(id: w1, func: h, operation: "dirty_write")
    mnesia_operation(id: w2, func: h, operation: "dirty_write")
    w1 != w2
    not mnesia_write_order(h, w1, w2)
    not mnesia_write_order(h, w2, w1)
  end

  @doc """
  The pair's decision also sends, performs an external effect, or makes another
  same-path write. Evaluate at the meeting function to identify duplicated work.
  """
  relation decides_more_here(func: func_id, read: instr_id, write: instr_id)

  rule decides_more_here(f, r, w) do
    racing_record_pair(f, r, w)
    records.carries(f: f, kind: kind, source: src, c: r)
    effect_decided(f, kind, src)
  end

  rule decides_more_here(f, r, w) do
    racing_record_pair(f, r, w)
    records.carries(f: f, kind: kind, source: src, c: r)
    site_depends(site: s, func: f, kind: kind, source: src)
    s != w
    shared_write(s)
    not other_branch(s, w)
  end

  relation record_race_kind(func: func_id, read: instr_id, write: instr_id, kind: symbol)

  # A search whose write carries what it read is a lost update, not a
  # unique claim.
  rule record_race_kind(func: f, read: r, write: w, kind: "unique") do
    racing_record_pair(f, r, w)
    mnesia_operation(id: w, operation: "dirty_write")
    searches(r)
    not record_carried.carries(f, r, w)
  end

  rule record_race_kind(func: f, read: r, write: w, kind: "lost_update") do
    racing_record_pair(f, r, w)
    mnesia_operation(id: w, operation: "dirty_write")
    record_carried.carries(f, r, w)
  end

  rule record_race_kind(func: f, read: r, write: w, kind: "guarded") do
    racing_record_pair(f, r, w)
    mnesia_operation(id: w, operation: "dirty_write")
    guards_record(f, r, w)
  end

  rule record_race_kind(func: f, read: r, write: w, kind: "claim") do
    racing_record_pair(f, r, w)
    mnesia_operation(id: w, operation: "dirty_write")
    record_decision_escapes(f, r)
    not record_carried.answers(f, r)
    not overwrites_found_record(f, r, w)
  end

  @doc """
  A write reached only where the read found the record, decided by its presence alone,
  overwrites it: not a claim (overwrites_found_row).
  """
  relation overwrites_found_record(meet: func_id, read: instr_id, write: instr_id)

  rule overwrites_found_record(f, r, w) do
    racing_record_pair(f, r, w)
    mnesia_written_when_found(r, w)
    not tests_record_fields(f, r)
  end

  rule record_race_kind(func: f, read: r, write: w, kind: "decides_more") do
    racing_record_pair(f, r, w)
    mnesia_operation(id: w, operation: "dirty_write")
    decides_more_here(f, r, w)
  end

  rule record_race_kind(func: f, read: r, write: w, kind: "fill") do
    racing_record_pair(f, r, w)
    mnesia_operation(id: w, operation: "dirty_write")
    record_rival(func: f, read: r, write: w, rival_write: w2)
    record_counts_in(w2) or record_removes(w2) or record_makes_own(w2)
  end

  # A content-dependent keyed delete can remove a rival's replacement or updated record.
  # A presence-only delete has the same result as a serial write followed by deletion.
  rule record_race_kind(func: f, read: r, write: w, kind: "delete") do
    racing_record_pair(f, r, w)
    mnesia_operation(id: w, operation: "dirty_delete")
    tests_record_fields(f, r)
    record_rival(func: f, read: r, write: w, rival_write: w2)
    record_counts_in(w2) or record_makes_own(w2)
  end

  # Any delete whose decision also sends, or that hands out the record it
  # removes: both racers send, or both take the record.
  rule record_race_kind(func: f, read: r, write: w, kind: "delete") do
    racing_record_pair(f, r, w)
    mnesia_operation(id: w, operation: op)
    (op = "dirty_delete") or (op = "dirty_delete_object")
    record_decision_sends(f, r)
  end

  rule record_race_kind(func: f, read: r, write: w, kind: "delete") do
    racing_record_pair(f, r, w)
    mnesia_operation(id: w, operation: op)
    (op = "dirty_delete") or (op = "dirty_delete_object")
    record_decision_escapes(f, r)
    record_carried.answers(f, r)
  end

  @doc """
  The decision looks at what the record holds, past the table and the
  key (element 2 on).
  """
  relation tests_record_fields(meet: func_id, read: instr_id)

  rule tests_record_fields(f, r) do
    racing_record_pair(func: f, read: r)
    record_path(f, r, g)
    records.carries(f: g, kind: kind, source: src, c: r)
    field_decides(func: g, kind: kind, source: src, pos: pos)
    pos >= 2
  end

  rule tests_record_fields(f, r) do
    racing_record_pair(func: f, read: r)
    record_path(f, r, g)
    records.carries(f: g, kind: kind, source: src, c: r)
    call_arg_depends(caller: g, callee: h, arg_pos: n, kind: kind, source: src)
    field_decides(func: h, kind: "param", source: q, pos: pos)
    q = to_string(n)
    pos >= 2
  end

  relation kind_rank(kind: symbol, rank: number)

  facts kind_rank: [
          {"unique", 0},
          {"lost_update", 1},
          {"guarded", 2},
          {"claim", 3},
          {"delete", 3},
          {"decides_more", 4},
          {"fill", 5}
        ]

  @doc """
  Group weaker branches under the strongest race for each read and meeting function.
  Shared reads used by different meeting functions remain separate races.
  """
  relation read_rank(func: func_id, read: instr_id, rank: min(number))

  rule read_rank(f, r, m) do
    dirty_read_then_write_race(func: f, read: r, harm: k)
    kind_rank(k, m)
  end

  @doc """
  Prefer the read local to the write over a farther caller's read. Retain the outer
  read as evidence if its data is also written back.
  """
  relation read_in_own_function(write: instr_id)

  rule read_in_own_function(w) do
    reads_then_writes_record(func: h, write: w)
    records.act(site: w, func: h)
  end

  relation ranked_race(func: func_id, read: instr_id, write: instr_id, kind: symbol, rank: number)

  rule ranked_race(func: f, read: r, write: w, kind: k, rank: n) do
    dirty_read_then_write_race(func: f, read: r, write: w, harm: k)
    kind_rank(k, n)
    read_rank(f, r, n)
    records.act(site: w, func: f)
  end

  rule ranked_race(func: f, read: r, write: w, kind: k, rank: n) do
    dirty_read_then_write_race(func: f, read: r, write: w, harm: k)
    kind_rank(k, n)
    read_rank(f, r, n)
    records.act(site: w, func: h)
    h != f
    not read_in_own_function(w)
  end

  # One finding per write (OnePerWrite): at its strongest kind, then the
  # least read, then the least function.
  instance record_writes = OnePerWrite, race: ranked_race

  rule record_writes.write_in(w, h) do
    ranked_race(write: w)
    records.act(site: w, func: h)
  end

  relation mnesia_check_then_act(
             mod: module_name,
             func: func_id,
             table: symbol,
             key: symbol,
             read: instr_id,
             write: instr_id,
             operation: symbol,
             kind: symbol
           )

  output mnesia_check_then_act

  rule mnesia_check_then_act(
         mod: mod,
         func: func,
         table: table,
         key: key,
         read: read,
         write: write,
         operation: op,
         kind: harm
       ) do
    record_writes.reported(func: func, read: read, write: write, kind: harm)
    dirty_read_then_write_race(func: func, read: read, write: write, record: row, harm: harm)
    row = {table, key}
    dirty_operation(write, op)
    in_module(func, mod)
  end

  @doc """
  Related Mnesia evidence: later writes (`also_writes`), external rivals to
  single-process pairs (`other_writer`), and other deciding or feeding reads (`read`).
  """
  relation mnesia_race_frame(write: instr_id, role: symbol, site: instr_id, func: func_id)
  output mnesia_race_frame

  rule mnesia_race_frame(write: w1, role: "also_writes", site: w2, func: f) do
    record_writes.also_writes(w1, w2, f)
  end

  rule mnesia_race_frame(write: w, role: "other_writer", site: o, func: g) do
    mnesia_check_then_act(func: f, table: t, write: w)
    mnesia_write_table(o, g, t)
    runs.beside_single_process(f, g)
  end

  rule mnesia_race_frame(write: w, role: "read", site: r2, func: f2) do
    mnesia_check_then_act(read: r, write: w)
    racing_record_pair(f2, r2, w)
    r2 != r
  end

  # One-use verdicts built from shared-cache reads and separate marks.
  include Argus.Rules.Clientlib.SharedStoreClaim
end
