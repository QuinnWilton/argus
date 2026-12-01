defmodule Argus.Rules.Analyses.Races.BroadDeletes do
  @moduledoc """
  Deletes by key that take rows other processes made

  :ets.delete/2 removes every row under a key. Where other processes make rows of their
  own under it (an insert of a row holding the inserter's self()), a delete by key can
  take a row its function never meant: one inserted after the function read the key's
  rows (`after_read`), or one another process made after the function killed the
  process the rows were for (`after_kill`). The read or the kill and the delete are in
  one function. After a read, only plain inserts count: an insert_new cannot add a row
  while the rows read are there.

  The rival writes, their keys and the tables they contend for are the ETS row
  family's (`Argus.Rules.Analyses.Races.EtsRows`).
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Races.EtsTables
  include Argus.Rules.Analyses.Races.EtsRows

  @doc "A delete by key, as opposed to deleting the table or one object."
  relation key_delete(delete: instr_id, func: func_id), private: true

  rule key_delete(d, f) do
    ets_operation(id: d, func: f, operation: "delete", kind: "write")
    operation_key(operation: d)
  end

  @doc "An exit signal that may stop another process (stopping_exit: not `:normal`)."
  relation kills(site: instr_id, func: func_id), private: true

  rule kills(e, f) do
    stopping_exit(id: e, func: f)
    remote_call(id: e, caller: f, mod: ":erlang", func: "exit", arity: 2)
  end

  @doc "Reads answering a key's rows."
  relation row_read_operation(operation: symbol), private: true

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
             table: table_ident,
             key: ident,
             kind: symbol
           )

  rule broad_delete(func: f, before: r, delete: d, table: table, key: k, kind: "after_read") do
    key_delete(d, f)
    ets_operation(id: r, func: f, operation: op, kind: "read")
    row_read_operation(op)
    delete_order.runs_after(r, d)
    operation_key(r, k)
    k != {:dynamic}
    operation_key(d, k)
    ets_operation_table(r, table)
    ets_operation_table(d, table)
  end

  rule broad_delete(func: f, before: e, delete: d, table: table, key: k, kind: "after_kill") do
    kills(e, f)
    key_delete(d, f)
    delete_order.runs_after(e, d)
    operation_key(d, k)
    ets_operation_table(d, table)
  end

  @doc "An insert of a row holding the process making it: its own entry under the key."
  relation own_row_write(write: instr_id, operation: ets_insert), private: true

  rule own_row_write(w, op) do
    ets_operation(id: w, operation: op, kind: "write")
    ets_insert_operation(op)
    ets_value(id: w, value: {:self})
  end

  @doc "Another process can make its own row under the deleted key, through `rival_func`."
  relation takes_own_row(
             func: func_id,
             before: instr_id,
             delete: instr_id,
             rival_write: instr_id,
             rival_func: func_id
           ),
           private: true

  rule takes_own_row(func: f, before: b, delete: d, rival_write: w2, rival_func: h) do
    broad_delete(func: f, before: b, delete: d, table: table, key: k, kind: kind)
    rival_write(write: w2, func: h, table: table, key: k2)
    own_row_write(w2, op)
    (kind = "after_kill") or (op = "insert")
    not keys_apart(k, k2)
    concurrent(f, h, w2)
  end

  @doc "A table another process can write: public, or handed in by the program's users."
  relation writable_elsewhere(table: table_ident), private: true

  rule writable_elsewhere(table) do
    contended(table: table)
    race_table_public(table)
  end

  rule writable_elsewhere(table) do
    contended(table: table)
    table = {:handed_in, _, _}
  end

  @doc """
  A delete by key on a shared table takes a row another process made for itself, which
  the function never read or which came after the kill. A delete ets_check_then_act reports
  is left to it.
  """
  relation broad_delete_race(func: func_id, before: instr_id, delete: instr_id, kind: symbol),
    private: true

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
             name: table_shown,
             key: symbol,
             before: instr_id,
             delete: instr_id,
             kind: symbol
           )

  output ets_broad_delete

  rule ets_broad_delete(mod: mod, func: f, name: name, key: key, before: b, delete: d, kind: kind) do
    broad_deletes.reported(func: f, read: b, write: d, kind: kind)
    broad_delete(func: f, before: b, delete: d, table: table, key: k, kind: kind)
    key_text(k, key)
    writable_elsewhere(table)
    deleted_table_shown_as(table, name)
    in_module(f, mod)
  end

  relation deleted_table_shown_as(table: table_ident, name: table_shown), private: true

  rule deleted_table_shown_as({:named, t}, {:by_name, t}) do
    contended(table: {:named, t})
  end

  rule deleted_table_shown_as({:slice, n, s}, {:under_field, s}) do
    contended(table: {:slice, n, s})
  end

  rule deleted_table_shown_as({:new, n}, {:by_name, name}) do
    contended(table: {:new, n})
    table_made_at({:new, n}, made)
    ets_new(id: made, name: name)
  end

  rule deleted_table_shown_as(table, {:an_argument}) do
    contended(table: table)
    table = {:handed_in, _, _}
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
end
