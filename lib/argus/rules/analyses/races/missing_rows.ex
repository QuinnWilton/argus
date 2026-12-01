defmodule Argus.Rules.Analyses.Races.MissingRows do
  @moduledoc """
  Rows removed between check and use

  A read establishes row presence, then an operation such as update_counter/3 or
  lookup_element/3 raises if the row disappears. Follow the pair across functions with
  `CheckThenAct`. A concurrent take, row deletion, bulk deletion, or table deletion can
  be the remover.
  Unknown remover keys may match; exclude only keys considered disjoint, including
  another process's self() row and distinct literal/computed-key classes.
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Races.Shared
  include Argus.Rules.Analyses.Races.EtsTables

  instance missing = CheckThenAct

  # Use each table as a resource (`table_resource`) on both sides. Names, allocation
  # sites and handed-in tables retain identity across functions; fields retain it
  # within their module.
  rule missing.check(site: read, func: func, resource: resource, key: key) do
    deciding_read(read, func)
    table_and_key(read, table, key)
    table_resource(table, resource)
  end

  rule missing.act(site: act, func: func, resource: resource, key: key) do
    raises_if_row_missing(act, func)
    table_and_key(act, table, key)
    table_resource(table, resource)
  end

  # Express the rule through whole-table helper relations. Each carries the table's
  # identity as one value, keeping what kind of table it is inside the helpers.

  @doc "A read that decides whether a row is there."
  relation checks_row_exists(check: instr_id), private: true

  rule checks_row_exists(check), do: deciding_read(read: check)

  @doc """
  A missing-row exception can escape through the act and its call path (`Escape`).
  Check from the pair's meeting function, or the publication reader itself.
  """
  relation fails_if_row_missing(act: instr_id, func: func_id)

  rule fails_if_row_missing(act, func) do
    missing.meets(func: func, act: act)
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
    missing.meets(func: f, act: act)
    raises_if_row_missing(act, g)
  end

  rule row_miss.asked(site: reader, site_func: g, func: g, raise: "badarg") do
    reads_completed_row(reader, g)
  end

  @doc """
  A publication-order race reader: a read that raises on a missing row in a table
  completed after early publication.
  """
  relation reads_completed_row(reader: instr_id, reader_func: func_id), private: true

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
  relation shared_table(act: instr_id, table: table_ident), private: true

  rule shared_table(act, t), do: readable_elsewhere(act, t)

  rule shared_table(act, t) do
    ets_table(act, t)
    table_made_out_of_view(t)
  end

  @doc """
  An operation that deletes rows of the table: take, delete,
  delete_object, select_delete, match_delete, or deleting them all.
  """
  relation removes_rows(remover: instr_id, table: table_ident), private: true

  rule removes_rows(d, t) do
    ets_operation(id: d, operation: op)
    ets_removal_operation(op)
    ets_table(d, t)
  end

  @doc "The pairs the rule asks about, for the questions it asks of processes."
  relation found_row_act(func: func_id, table: table_ident), private: true

  rule found_row_act(func, table) do
    decides(func: func, use: act, row: row)
    row = {table, _}
    fails_if_row_missing(act, func)
    shared_table(act, table)
  end

  @doc "The keys of those pairs, the only keys a removal's key is compared with."
  relation found_key(key: ident), private: true

  rule found_key(k) do
    decides(func: func, use: act, row: row)
    row = {table, k}
    fails_if_row_missing(act, func)
    shared_table(act, table)
  end

  relation remover_in(remover: instr_id, func: func_id), private: true

  rule remover_in(d, h) do
    found_row_act(table: table)
    removes_rows(d, table)
    ets_operation(id: d, func: h)
  end

  rule runs.seed(f), do: found_row_act(func: f)
  rule runs.seed(h), do: remover_in(func: h)

  @doc "The remover's key can never be the pair's key."
  relation keyed_apart(remover: instr_id, key: ident), private: true

  rule keyed_apart(d, {:self}) do
    remover_in(remover: d)
    ets_key(d, {:self})
  end

  rule keyed_apart(d, {:self}) do
    remover_in(remover: d)
    ets_key(id: d, key: {:literal, _})
  end

  rule keyed_apart(d, {:literal, k}) do
    remover_in(remover: d)
    ets_key(d, {:self})
    found_key({:literal, k})
  end

  rule keyed_apart(d, {:literal, k}) do
    remover_in(remover: d)
    ets_key(d, {:literal, k2})
    found_key({:literal, k})
    k != k2
  end

  rule keyed_apart(d, key) do
    remover_in(remover: d)
    ets_key(id: d, key: {:literal, _})
    found_key(key)
    key != {:literal, _}
    key != {:self}
    key != {:any}
  end

  type EtsRow :: record(table: table_ident, key: ident)

  @doc """
  In `func`, the check's result decides whether the use runs, on one row
  (CheckThenAct's meets, followed across calls).
  """
  relation decides(func: func_id, check: instr_id, use: instr_id, row: EtsRow), private: true

  rule decides(func: func, check: check, use: use, row: {table, k}) do
    missing.meets(func: func, check: check, act: use, resource: resource, key: k)
    table_resource(table, resource)
  end

  @doc "The use's table is one other processes can reach."
  relation on_shared_table(use: instr_id), private: true

  rule on_shared_table(use) do
    ets_table(use, t)
    shared_table(use, t)
  end

  @doc "A removal on the row's table whose key can be the row's key."
  relation removes_row(remove: instr_id, row: EtsRow), private: true

  rule removes_row(remove, row) do
    decided_row(row: row, table: table, key: k)
    removes_rows(remove, table)
    not keyed_apart(remove, k)
  end

  @doc """
  A row some check decides, with its table and key as columns of their own, so a
  negation can read them.
  """
  relation decided_row(row: EtsRow, table: table_ident, key: ident), private: true

  rule decided_row(row: row, table: table, key: k) do
    decides(row: row)
    row = {table, k}
  end

  @doc """
  The removal may run in another process: the pair is multi-process, or a separate
  process reaches the remover. Without ordering, it can occur between check and use.
  """
  relation runs_in_another_process(remove: instr_id, func: func_id), private: true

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
           ),
           private: true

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
             table: table_ident,
             check: instr_id,
             act: instr_id,
             remover: instr_id
           )

  output ets_missing_row

  rule ets_missing_row(
         mod: mod,
         func: func,
         table: table,
         check: check,
         act: use,
         remover: remove
       ) do
    missing_row_race(func: func, check: check, use: use, remove: remove, row: row)
    row = {table, _}
    in_module(func, mod)
  end
end
