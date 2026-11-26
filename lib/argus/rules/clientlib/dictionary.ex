defmodule Argus.Rules.Clientlib.Dictionary do
  @moduledoc """
  Process-dictionary ordering.
  `key_set_before(func, key, site)`: func or an earlier helper sets the key, with no
  intervening erase.
  `skips_default(func, operation, table)`: every call path to an ETS operation has a preceding
  set of the key whose fallback is this table. The operation then uses the stored table
  instead.
  Both use may-analysis: a put on one path can suppress a finding. They do not see
  caller-provided dictionary state, closure/apply puts, or computed keys. Only the
  default arm is excluded; other ways of naming the table remain.
  Requires `Argus.Rules.Clientlib.Imports`, `Argus.Rules.Clientlib.Otp`,
  `Argus.Rules.Clientlib.Order`, and `Argus.Rules.Clientlib.Tables`.
  """

  use Herbrand.Rules

  # ── Where a key is set, and erased ──────────────────────────────────

  # Functions whose own stack puts, or erases, a key (own_stack_edge):
  # the calls into them are where a caller does.
  instance key_put_below = Backward[target: symbol], edge: own_stack_edge

  rule key_put_below.seed(f, k) do
    dictionary_operation(func: f, operation: "put", key: k)
    k != "dynamic"
  end

  instance key_erase_below = Backward[target: symbol], edge: own_stack_edge

  rule key_erase_below.seed(f, k), do: dictionary_operation(func: f, operation: "erase", key: k)

  # The order of every put and erase, and of every call into a function
  # that may make one.
  instance key_order = RunsAfter

  rule key_order.asked(id), do: dictionary_operation(id: id, operation: "put")
  rule key_order.asked(id), do: dictionary_operation(id: id, operation: "erase")

  rule key_order.asked(id) do
    call_instr(f, g, id)
    not runs_elsewhere(f, g)
    key_put_below.reaches(func: g)
  end

  rule key_order.asked(id) do
    call_instr(f, g, id)
    not runs_elsewhere(f, g)
    key_erase_below.reaches(func: g)
  end

  @doc """
  `func` sets `key` at `site`: a put there, or a call to a function that
  returns with the key set.
  """
  relation sets_key_at(func: func_id, site: instr_id, key: symbol), private: true

  rule sets_key_at(f, id, k) do
    dictionary_operation(id: id, func: f, operation: "put", key: k)
    k != "dynamic"
  end

  rule sets_key_at(f, id, k) do
    call_instr(f, g, id)
    not runs_elsewhere(f, g)
    leaves_key_set(g, k)
  end

  @doc "`func` returns with `key` set: it sets it, and nothing erases it after."
  relation leaves_key_set(func: func_id, key: symbol), private: true

  rule leaves_key_set(f, k) do
    sets_key_at(f, s, k)
    not erased_after(s, k)
  end

  @doc """
  `func` may erase key at site, explicitly, through an unknown key, or through a
  same-process helper.
  """
  relation erases_key_at(func: func_id, site: instr_id, key: symbol), private: true

  rule erases_key_at(f, id, k) do
    dictionary_operation(id: id, func: f, operation: "erase", key: e)
    erases_key(e, k)
  end

  rule erases_key_at(f, id, k) do
    call_instr(f, g, id)
    not runs_elsewhere(f, g)
    key_erase_below.reaches(g, e)
    erases_key(e, k)
  end

  @doc """
  An erase of `erased` may erase `key`: the key itself, or a key not
  known (`erase/0`, an erase of a computed key).
  """
  relation erases_key(erased: symbol, key: symbol), private: true

  rule erases_key(k, k) do
    dictionary_operation(operation: "put", key: k)
    k != "dynamic"
  end

  rule erases_key("dynamic", k) do
    dictionary_operation(operation: "put", key: k)
    k != "dynamic"
  end

  @doc "An erase of `key` runs after `site` in its function."
  relation erased_after(site: instr_id, key: symbol), private: true

  rule erased_after(s, k) do
    erases_key_at(site: e, key: k)
    key_order.runs_after(s, e)
  end

  # ── Is the key set at this point ────────────────────────────────────

  @doc "`func` sets `key` before `site`, and nothing erases it between."
  relation key_set_before(func: func_id, key: symbol, site: instr_id), private: true

  rule key_set_before(f, k, s) do
    sets_key_at(f, t, k)
    key_order.runs_after(t, s)
    not erased_between(func: f, set: t, site: s, key: k)
  end

  relation erased_between(func: func_id, set: instr_id, site: instr_id, key: symbol),
    private: true

  rule erased_between(func: f, set: t, site: s, key: k) do
    sets_key_at(f, t, k)
    erases_key_at(site: e, key: k)
    key_order.runs_after(t, e)
    key_order.runs_after(e, s)
  end

  # ── A table named only while a key is unset ─────────────────────────

  @doc """
  `op` uses literal table name only as the fallback when dictionary key is unset,
  directly or through a helper result.
  """
  relation default_of_key(operation: instr_id, name: symbol, key: symbol), private: true

  rule default_of_key(op, name, k) do
    ets_table_default(op, name, site)
    dictionary_operation(id: site, operation: "get", key: k)
    k != "dynamic"
  end

  rule default_of_key(op, name, k) do
    ets_table_default(op, name, site)
    call_instr(callee: g, id: site)
    answers_with_key(g, k)
  end

  @doc """
  `func` returns what the dictionary holds under `key`: a read of it, or
  a callee's answer that is one.
  """
  relation answers_with_key(func: func_id, key: symbol), private: true

  rule answers_with_key(g, k), do: return_var(g, {:dictionary, k})

  rule answers_with_key(g, k) do
    return_var(g, {:result, c})
    call_instr(g, h, c)
    answers_with_key(h, k)
  end

  # The functions whose stack reaches such an operation.
  instance default_reach = Backward[target: symbol], edge: own_stack_edge

  rule default_reach.seed(f, op) do
    default_of_key(operation: op)
    ets_operation(id: op, func: f)
  end

  @doc """
  `func` reaches `op` through the call at `site`, or holds it (`site` is
  op itself).
  """
  relation reaches_default_at(func: func_id, operation: symbol, site: instr_id), private: true

  rule reaches_default_at(f, op, c) do
    call_instr(f, g, c)
    not runs_elsewhere(f, g)
    default_reach.reaches(g, op)
  end

  rule reaches_default_at(f, op, op) do
    default_of_key(operation: op)
    ets_operation(id: op, func: f)
  end

  @doc """
  `op` is reachable with key unset: no preceding put is established, or the call has no
  known instruction position.
  """
  relation unset_on_the_way(func: func_id, operation: instr_id, key: symbol), private: true

  rule unset_on_the_way(f, op, k) do
    default_of_key(operation: op, key: k)
    reaches_default_at(f, op, c)
    not key_set_before(f, k, c)
  end

  rule unset_on_the_way(f, op, k) do
    default_of_key(operation: op, key: k)
    call_edge(f, g)
    not call_instr(func: f, callee: g)
    not runs_elsewhere(f, g)
    default_reach.reaches(g, op)
  end

  @doc """
  `func` sets key on every path to op, so op cannot use table as the dictionary-read
  fallback.
  """
  relation skips_default(func: func_id, operation: instr_id, table: table_ident)

  rule skips_default(f, op, {:named, name}) do
    default_of_key(op, name, k)
    reaches_default_at(func: f, operation: op)
    not unset_on_the_way(f, op, k)
  end
end
