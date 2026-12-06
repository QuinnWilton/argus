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
  A :global lock with unbounded retries. Treat :infinity and unknown retry counts as
  unbounded, matching the default commonly forwarded by wrappers. Treat an unknown node
  list as the cluster.
  """
  relation lock_until_granted(
             site: instr_id,
             func: func_id,
             operation: symbol,
             retries: lock_retries,
             nodes: lock_nodes
           ),
           private: true

  rule lock_until_granted(site: site, func: f, operation: op, retries: retries, nodes: nodes) do
    global_operation(id: site, func: f, operation: op, retries: retries, nodes: nodes)
    (retries = {:until_granted}) or (retries = {:unread})
  end

  @doc """
  A :global lock with a number of retries. Failed attempts back off up to eight
  seconds; exhaustion returns false. Node scope is cluster for connected/default node
  lists, local for `[node()]`, or unknown.
  """
  relation bounded_lock(
             site: instr_id,
             func: func_id,
             operation: symbol,
             retries: lock_retries,
             nodes: lock_nodes
           )

  rule bounded_lock(site: site, func: f, operation: op, retries: retries, nodes: nodes) do
    global_operation(id: site, func: f, operation: op, retries: retries, nodes: nodes)
    retries = {:times, _}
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
  A :global call whose node list holds other nodes, or may: each try
  waits on them. An operation that takes no node list waits on none.
  """
  relation waits_on_other_nodes(lock: instr_id)

  rule waits_on_other_nodes(lock) do
    global_operation(id: lock, nodes: nodes)
    (nodes = {:cluster}) or (nodes = {:unknown})
  end

  @doc "A lock's retries as a finding spells them: a count, `infinity`, or `dynamic`."
  relation retries_text(retries: lock_retries, text: symbol)

  rule retries_text(r, "0"), do: global_operation(retries: r) and (r = {:once})
  rule retries_text(r, n), do: global_operation(retries: r) and (r = {:times, n})
  rule retries_text(r, "infinity"), do: global_operation(retries: r) and (r = {:until_granted})
  rule retries_text(r, "dynamic"), do: global_operation(retries: r) and (r = {:unread})

  @doc "The nodes a lock is taken on as a finding spells them."
  relation nodes_text(nodes: lock_nodes, text: symbol)

  facts nodes_text: [
          {{:local}, "local"},
          {{:cluster}, "cluster"},
          {{:unknown}, "unknown"},
          {{:none}, ""}
        ]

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
