defmodule Argus.Rules.Clientlib.Vocabulary do
  @moduledoc """
  Shared predicates for finding rules: callback phases, retrying locks, public tables,
  and similar concepts. Keep detection conditions separate from output-row formatting.
  Predicates are inlined; analysis-specific concepts stay beside their rules. Include
  after `Argus.Rules.Clientlib.Otp`.
  """

  use Herbrand.Rules

  # The :ets operations that write a whole row under its key.
  type ets_insert :: one_of("insert", "insert_new")

  @doc "The :ets operations that write a whole row under its key."
  relation ets_insert_operation(operation: ets_insert)

  facts ets_insert_operation: [{"insert"}, {"insert_new"}]

  @doc "init/1 of a behaviour module: the callback its supervisor waits on."
  relation is_init(func: func_id)

  rule is_init(f), do: init_function(func: f)

  @doc "terminate/2 of a module whose behaviour runs one."
  relation is_terminate(func: func_id, mod: module_name), inline: true

  rule is_terminate(f, m), do: terminate_callback(func: f, mod: m)

  @doc """
  A global lock with infinity or positive retries; zero tries once, and dynamic is
  unknown. Node scope is cluster for connected/default node lists, local for
  `[node()]`, or unknown. Positive retries back off before returning false.
  """
  relation retrying_lock(
             site: instr_id,
             func: func_id,
             operation: symbol,
             retries: symbol,
             nodes: symbol
           ),
           private: true

  rule retrying_lock(site: site, func: f, operation: op, retries: retries, nodes: nodes) do
    global_operation(id: site, func: f, operation: op, retries: retries, nodes: nodes)
    retries != "0"
    retries != "dynamic"
  end

  @doc """
  A :global lock with unbounded retries. Treat :infinity and unknown retry counts as
  unbounded, matching the default commonly forwarded by wrappers. Treat an unknown node
  list as the cluster.
  """
  relation lock_until_granted(
             site: instr_id,
             func: func_id,
             operation: symbol,
             retries: symbol,
             nodes: symbol
           ),
           private: true

  rule lock_until_granted(site: site, func: f, operation: op, retries: retries, nodes: nodes) do
    global_operation(id: site, func: f, operation: op, retries: retries, nodes: nodes)
    (retries = "infinity") or (retries = "dynamic")
  end

  @doc """
  A :global lock with finite positive retries. Failed attempts back off up to eight
  seconds; exhaustion returns false.
  """
  relation bounded_lock(
             site: instr_id,
             func: func_id,
             operation: symbol,
             retries: symbol,
             nodes: symbol
           )

  rule bounded_lock(site: site, func: f, operation: op, retries: retries, nodes: nodes) do
    retrying_lock(site: site, func: f, operation: op, retries: retries, nodes: nodes)
    retries != "infinity"
  end

  @doc """
  A :global call with infinite or unknown retries, treated as waiting until the lock is
  granted. See lock_until_granted.
  """
  relation retries_until_locked(lock: instr_id), inline: true

  rule retries_until_locked(lock), do: lock_until_granted(site: lock)

  @doc """
  A :global call that retries a bounded number of times, then gives up
  (bounded_lock).
  """
  relation gives_up_after_retries(lock: instr_id), inline: true

  rule gives_up_after_retries(lock), do: bounded_lock(site: lock)

  @doc """
  A :global call whose node list holds other nodes, or may (not
  "local"): each try waits on them.
  """
  relation waits_on_other_nodes(lock: instr_id)

  rule waits_on_other_nodes(lock) do
    global_operation(id: lock, nodes: nodes)
    nodes != "local"
  end

  @doc """
  An :ets.new/2 site whose options include named_table. Its name, rather than the
  returned reference, identifies the table.
  """
  relation named_site(site: instr_id)

  rule named_site(site), do: ets_option(site, "named_table", "true")

  @doc """
  The table made at `site` names a heir, which takes it over when its
  owner exits.
  """
  relation has_heir(site: instr_id)

  rule has_heir(site), do: ets_option(site, "heir", "true")

  @doc """
  A callback return resetting field `key` to nil, undefined, or false in clause `tag`
  (`any()`: a return every clause shares).
  Used to detect forgotten monitor records and drain logic re-enabling a fetch guard.
  """
  relation field_reset(func: func_id, key: symbol, value: symbol, tag: clause_tag)

  rule field_reset(func: f, key: k, value: v, tag: tag) do
    returned_update(func: f, key: k, value: v, tag: tag)
    (v = "nil") or (v = ":undefined") or (v = "false")
  end
end
