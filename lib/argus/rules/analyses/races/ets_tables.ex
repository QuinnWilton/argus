defmodule Argus.Rules.Analyses.Races.EtsTables do
  @moduledoc """
  The table and the key of each ETS operation, and the reads that decide a write: the
  vocabulary the ETS row, broad delete and missing row families share. Tables one site
  makes per element are told apart by the field that holds them.
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Races.Shared

  instance rows = CheckThenActOnNamed

  relation deciding_read_operation(operation: symbol), private: true

  facts deciding_read_operation: [{"lookup"}, {"lookup_element"}, {"member"}]

  # Key matches act as lookups. Exclude select match specifications and dynamic keys
  # because their keys are not extracted.
  facts deciding_read_operation: [{"match"}, {"match_object"}]

  relation plain_write_operation(operation: symbol), private: true

  facts plain_write_operation: [{"insert"}, {"delete"}, {"delete_object"}, {"update_element"}]

  @doc """
  Represent the operation's table as its local parameter or as the resource its
  possible table identities are (`table_resource`). Translate parameters at each call
  to preserve caller-specific tables.
  """
  relation ets_table_ident(id: instr_id, resource: ident), private: true

  rule ets_table_ident(id, {:param, p}) do
    ets_operation(id: id, table_ref: "dynamic")
    ets_operation_param(id, p)
  end

  rule ets_table_ident(id, r) do
    ets_operation(id: id)
    not handed_table(id)
    race_table(id, t)
    table_resource(t, r)
  end

  # What a field holds where a function hands it to a helper (`put(state.table, key)`):
  # the table the function's own operations read from that field. A helper handed a
  # field no operation of its caller reads is left with its parameter.
  rule rows.under_field(f, key, r) do
    ets_operation(id: id, func: f)
    ets_table_field(id, key)
    ets_table_ident(id, r)
  end

  relation handed_table(id: instr_id), private: true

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
  # names may touch any of them, and one Argus.Rules.Clientlib.Tables knows only by its field (the
  # `read_from` fallback, where points-to found no table) may touch the site's table under that field
  # where its module makes the site's tables or reads one from that field (`slice_kept_in`).

  @doc """
  The table an operation touches, as the ETS races compare tables: its identity
  (`ets_table`), a sliced site's tables told apart by their fields (`slice`).
  """
  relation race_table(id: instr_id, table: table_ident)

  rule race_table(id, t) do
    ets_table(id, t)
    (t = {:named, _}) or (t = {:read_from, _, _}) or (t = {:handed_in, _, _})
  end

  rule race_table(id, {:new, n}) do
    ets_table(id, {:new, n})
    not sliced_site(n)
  end

  rule race_table(id, {:slice, n, s}) do
    ets_table(id, {:new, n})
    operation_field(id, s)
    sliced_table(n, s)
  end

  rule race_table(id, {:slice, n, s}) do
    ets_table(id, {:new, n})
    open_field(id)
    sliced_table(n, s)
  end

  rule race_table(id, {:slice, n, s}) do
    ets_table(id, {:read_from, mod, _})
    operation_field(id, s)
    slice_kept_in(n, s, mod)
  end

  @doc """
  The modules a sliced site's table under a field belongs to: the one that makes it,
  and those with an operation that reads it from that field. A table known only by its
  field is the site's where its module is one of them. Elsewhere the two share a
  field's name and nothing else, and the table stays the field it was read from.
  """
  relation slice_kept_in(site: instr_id, field: symbol, mod: module_name), private: true

  rule slice_kept_in(n, s, mod) do
    sliced_table(n, s)
    ets_new(id: n, func: f)
    function_def(func: f, mod: mod)
  end

  rule slice_kept_in(n, s, mod) do
    sliced_table(n, s)
    ets_table(id, {:new, n})
    ets_table_field(id, s)
    ets_operation(id: id, func: f)
    function_def(func: f, mod: mod)
  end

  relation table_per_element(site: instr_id), private: true

  rule table_per_element(n) do
    ets_new(id: n, func: f)
    function_def(func: f, name: name)
    matches?(name, "-.*")
  end

  rule table_per_element(n) do
    ets_new(id: n, func: f)
    local_call(caller: f, target: f)
  end

  @doc "The fields operations read a per-element site's tables from."
  relation site_field(site: instr_id, field: symbol), private: true

  rule site_field(n, s) do
    ets_table(id, {:new, n})
    table_per_element(n)
    ets_table_field(id, s)
  end

  relation sliced_site(site: instr_id), private: true

  rule sliced_site(n) do
    site_field(n, s)
    site_field(n, s2)
    s != s2
  end

  @doc "A sliced site and a field it keeps a table under: the table `slice(site, field)`."
  relation sliced_table(site: instr_id, field: symbol), private: true

  rule sliced_table(n, s) do
    sliced_site(n)
    site_field(n, s)
  end

  @doc """
  The fields an operation's table is read from: its own path's, or, for a table that is
  a parameter itself, the fields its callers read it from.
  """
  relation operation_field(id: instr_id, field: symbol), private: true

  rule operation_field(id, s), do: ets_table_field(id, s)

  rule operation_field(id, s) do
    ets_operation(id: id, func: g)
    ets_table_path(id: id, root: {:param, p}, path: "")
    param_field(g, p_text, s)
    p_text = to_string(p)
  end

  @doc "An operation one of whose tables no field names."
  relation open_field(id: instr_id), private: true

  rule open_field(id) do
    ets_operation(id: id)
    not has_table_path(id)
  end

  rule open_field(id) do
    ets_operation(id: id)
    ets_table_path(id: id, root: root, path: "")
    root != {:param, _}
  end

  rule open_field(id) do
    ets_operation(id: id, func: g)
    ets_table_path(id: id, root: {:param, p}, path: "")
    param_open(g, p)
  end

  relation has_table_path(id: instr_id), private: true

  rule has_table_path(id), do: ets_table_path(id: id)

  # Table parameters of sliced sites' operations, and the parameters forwarding them:
  # those param_open asks about. A field a caller reads the table from is param_field's
  # (Argus.Rules.Clientlib.Imports).
  #

  rule param_open_asked(g, p) do
    ets_operation(id: id, func: g)
    ets_table_path(id: id, root: {:param, p}, path: "")
    ets_table(id, {:new, n})
    sliced_site(n)
  end

  rule param_open_asked(c, m) do
    param_open_asked(g, n)
    call_arg_forward(caller: c, callee: g, arg_pos: n, forward_pos: m)
  end

  @doc """
  A caller hands the parameter something no field names, or the parameter has callers
  out of view.
  """
  relation param_open(func: func_id, pos: number), demand: [:func, :pos], private: true

  rule param_open(g, n) do
    call_arg(caller: c, callee: g, arg_pos: n)
    not call_arg_field(caller: c, callee: g, arg_pos: n)
    not call_arg_forward(caller: c, callee: g, arg_pos: n)
  end

  rule param_open(g, n) do
    call_arg_forward(caller: c, callee: g, arg_pos: n, forward_pos: m)
    param_open(c, m)
  end

  rule param_open(g, p) do
    runs.outside_caller(g)
  end

  rule param_open(g, p) do
    not field_param_filled(g, p)
  end

  relation field_param_filled(func: func_id, pos: number), demand: [:func, :pos], private: true

  # `field_param_filled` is asked for wherever `param_open` is.
  rule field_param_filled_asked(func, pos), do: param_open_asked(func, pos)

  rule field_param_filled(g, n), do: call_arg(callee: g, arg_pos: n)
  rule field_param_filled(g, n), do: call_arg_field(callee: g, arg_pos: n)
  rule field_param_filled(g, n), do: call_arg_forward(callee: g, arg_pos: n)

  @doc "A race table some site makes :public: a sliced table by its site's options."
  relation race_table_public(table: table_ident)

  rule race_table_public(t), do: table_public(t)

  rule race_table_public({:slice, n, s}) do
    sliced_table(n, s)
    table_public({:new, n})
  end

  rule rows.check(site: read, func: func, resource: table, key: key) do
    deciding_read(read, func)
    local_table_and_key(read, table, key)
  end

  rule rows.act(site: write, func: func, resource: table, key: key) do
    plain_write(write, func)
    local_table_and_key(write, table, key)
  end

  @doc """
  A read whose answer a caller can decide on, and a write that is not
  one of the atomic forms.
  """
  relation deciding_read(read: instr_id, func: func_id)
  relation plain_write(write: instr_id, func: func_id), private: true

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
  (ets_table_ident) or as `Argus.Rules.Clientlib.Tables` knows it (ets_table).
  """
  relation local_table_and_key(operation: instr_id, table: ident, key: ident), private: true
  relation table_and_key(operation: instr_id, table: table_ident, key: ident)

  rule local_table_and_key(op, r, k) do
    ets_table_ident(op, r)
    operation_key(op, k)
  end

  rule table_and_key(op, t, k) do
    ets_table(op, t)
    operation_key(op, k)
  end

  @doc """
  Use the inserted object's first element as key unless a known custom keypos selects
  element N - 1, supplied by ets_value.
  """
  relation operation_key(operation: instr_id, key: ident)

  rule operation_key(op, k) do
    ets_key(op, k)
    not keyed_past_zero(operation: op)
  end

  rule operation_key(op, k) do
    keyed_past_zero(op, v)
    ets_value(id: op, pos: pos, value: k)
    to_string(pos + 1) == v
  end

  relation keyed_past_zero(operation: instr_id, keypos: symbol), private: true

  rule keyed_past_zero(op, v) do
    ets_operation(id: op, operation: o, kind: "write")
    ets_insert_operation(o)
    ets_table(op, t)
    site_table(n, t)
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
  relation ets_accessor(func: func_id, operation: instr_id, key_kind: symbol), private: true

  rule ets_accessor(g, w, "param") do
    lone_ets_operation(g, w)
    operation_key(w, k)
    k != {:literal, _}
    k != {:dynamic}
  end

  rule ets_accessor(g, w, "fixed") do
    lone_ets_operation(g, w)
    operation_key(w, {:literal, _})
  end

  relation lone_ets_operation(func: func_id, operation: instr_id), private: true

  rule lone_ets_operation(g, w) do
    ets_operation(id: w, func: g, table_ref: name)
    name != "dynamic"
    count(ets_operation(id: w2, func: g, table_ref: name2, operation: a, kind: b)) == 1
    not other_shared_operation(g)
  end

  relation other_shared_operation(func: func_id), private: true

  rule other_shared_operation(g), do: mnesia_operation(func: g)
  rule other_shared_operation(g), do: name_lookup(func: g)
  rule other_shared_operation(g), do: creating_operation(func: g)
  rule other_shared_operation(g), do: name_release(func: g)

  @doc """
  Where `func` calls the accessor holding `op`: the site a lifted
  operation is reported at.
  """
  relation accessor_call(func: func_id, operation: instr_id, site: instr_id), private: true

  rule accessor_call(f, w, c) do
    rows.meets(func: f, act: w)
    ets_accessor(func: g, operation: w)
    g != f
    function_def(func: g, mod: m, name: n, arity: a)
    call_site(id: c, caller: f, callee_mod: m, callee_func: n, arity: a)
  end

  rule accessor_call(f, r, c) do
    rows.meets(func: f, check: r)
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
  rule reported_at(f, op, op), tier: 1, do: rows.meets(func: f, check: op)
  rule reported_at(f, op, op), tier: 1, do: rows.meets(func: f, act: op)

  @doc """
  The read controls or supplies the write on one row in `func`. Use the shared table
  identity or the table supplied through func's parameter. Exclude dictionary fallback
  tables when func has already set the dictionary key (`skips_default`).
  """
  relation decides_write(func: func_id, read: instr_id, write: instr_id, row: EtsRow)

  rule decides_write(func: f, read: r, write: w, row: {table, k}) do
    rows.meets(func: f, check: r, act: w, resource: resource, key: k)
    table_in(f, resource, table)
    not skips_default(f, r, table)
    not skips_default(f, w, table)
  end

  @doc "The table a pair meets on in `func`, from how func's terms name it."
  relation table_in(func: func_id, resource: ident, table: table_ident), private: true

  rule table_in(f, resource, table) do
    rows.meets(func: f, resource: resource)
    table_resource(table, resource)
  end

  rule table_in(f, {:param, p}, table) do
    rows.meets(func: f, resource: {:param, p})
    param_table(f, p, table)
    not sliced_whole(table)
  end

  # A pair whose two helpers were each handed the one field (`get(state.table, key)`
  # deciding `put(state.table, key)`) meets on the field, where no operation of the
  # function's own names the table: it is a table both operations may touch, and of a
  # sliced site's the one under that field.
  rule table_in(f, {:field, key}, table) do
    rows.meets(func: f, check: c, act: a, resource: {:field, key})
    race_table(c, table)
    race_table(a, table)

    (table = {:named, _}) or (table = {:new, _}) or (table = {:read_from, _, _}) or
      (table = {:handed_in, _, _})
  end

  rule table_in(f, {:field, key}, {:slice, n, key}) do
    rows.meets(func: f, check: c, act: a, resource: {:field, key})
    race_table(c, {:slice, n, key})
    race_table(a, {:slice, n, key})
  end

  # A sliced site's table handed in as a parameter: any of its fields' tables.
  rule table_in(f, {:param, p}, {:slice, n, s}) do
    rows.meets(func: f, resource: {:param, p})
    param_table(f, p, {:new, n})
    sliced_table(n, s)
  end

  @doc "A sliced site's table as points-to knows it: the one site, whatever the field."
  relation sliced_whole(table: table_ident), private: true

  rule sliced_whole({:new, n}), do: sliced_site(n)

  @doc """
  The same pairs, by the table and the key alone: what the rivals and
  the harms of `Argus.Rules.Analyses.Races.EtsRows` are asked of.
  """
  relation reads_then_writes(
             func: func_id,
             read: instr_id,
             write: instr_id,
             table: table_ident,
             key: ident
           )

  rule reads_then_writes(func: f, read: r, write: w, table: table, key: k) do
    decides_write(func: f, read: r, write: w, row: {table, k})
  end
end
