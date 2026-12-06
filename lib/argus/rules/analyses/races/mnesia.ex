defmodule Argus.Rules.Analyses.Races.Mnesia do
  @moduledoc """
  Mnesia dirty check-then-act

  Dirty operations bypass transaction serialization. Require a dependent read/write
  pair and a competing writer; transactions or dirty_update_counter can provide
  atomicity. A sole writer is exempt.
  Known limit: sole-process classification is per node. Replicated tables may have one
  such writer on each node, but runtime replica lists are unavailable, so this
  exemption can miss distributed races.
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Races.Shared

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
           ),
           private: true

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
           ),
           private: true

  rule decides_dirty_write(func: f, read: r, write: w, record: {t, k}) do
    reads_then_writes_record(func: f, read: r, write: w, table: t, key: k)
  end

  instance records = CheckThenAct

  rule records.check(site: read, func: func, resource: table, key: key) do
    mnesia_operation(
      id: read,
      func: func,
      kind: "read",
      table: table,
      key: key
    )
  end

  rule records.act(site: write, func: func, resource: table, key: key) do
    mnesia_operation(
      id: write,
      func: func,
      operation: op,
      kind: "write",
      table: table,
      key: key
    )

    dirty_write_operation(op)
  end

  @doc """
  Dirty writes are candidate acts. Transactional writes and dirty_update_counter may
  compete or restore table contents, but are not candidate acts.
  """
  relation dirty_write_operation(operation: mnesia_op), private: true

  facts dirty_write_operation: [{"dirty_write"}, {"dirty_delete"}, {"dirty_delete_object"}]

  relation reads_then_writes_record(
             func: func_id,
             read: instr_id,
             write: instr_id,
             table: symbol,
             key: symbol
           ),
           private: true

  # The record's key is the half of its identity a row shows (`key_text`), as the
  # table is its name: two keys that are shown alike are one record here.
  rule reads_then_writes_record(func: f, read: r, write: w, table: t, key: key) do
    records.meets(func: f, check: r, act: w, resource: {:literal, t}, key: k)
    key_text(k, key)
  end

  rule reads_then_writes_record(func: f, read: r, write: w, table: t, key: key) do
    records.meets(func: f, check: r, act: w, resource: {:param, p}, key: k)
    key_text(k, key)
    record_table_at_param(f, p, t)
  end

  rule reads_then_writes_record(func: f, read: r, write: w, table: t, key: key) do
    records.meets(func: f, check: r, act: w, resource: {:element, 0, p}, key: k)
    key_text(k, key)
    table_at_record(f, p, t)
  end

  rule shown_key(k), do: records.meets(key: k)

  @doc "The table parameters a check/act meeting point or a write names its table by."
  relation record_table_needed(func: func_id, pos: number), private: true

  rule record_table_needed(f, p), do: records.meets(func: f, resource: {:param, p})

  @doc """
  The tables such a parameter may name: the literals its callers hand it through any
  chain of forwarding callers (the values stage's param_value).
  """
  relation record_table_at_param(func: func_id, pos: number, name: symbol), private: true

  rule record_table_at_param(f, p, name) do
    record_table_needed(f, p)
    param_value(f, p, name)
  end

  # A whole record's first tuple element names its Mnesia table. Resolve that element
  # through forwarding callers.
  #

  rule table_at_record_asked(f, p), do: records.meets(func: f, resource: {:element, 0, p})

  rule table_at_record_asked(c, m) do
    table_at_record_asked(f, n)
    call_arg_forward(caller: c, callee: f, arg_pos: n, forward_pos: m)
  end

  relation table_at_record(func: func_id, pos: number, name: symbol),
    demand: [:func, :pos],
    private: true

  rule table_at_record(f, n, t) do
    call_arg_tuple(callee: f, arg_pos: n, index: 0, value: {:literal, t})
  end

  rule table_at_record(f, n, t) do
    call_arg_forward(caller: c, callee: f, arg_pos: n, forward_pos: m)
    table_at_record(c, m, t)
  end

  rule runs.seed(f), do: reads_then_writes_record(func: f)
  rule runs.seed(f), do: mnesia_operation(func: f, kind: "write")

  @doc """
  Another process can write between the pair's read and write, either by running func
  concurrently or through a separate table writer.
  """
  relation written_by_another_process(table: symbol, func: func_id), private: true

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
  relation locked_closure(func: func_id), private: true

  rule locked_closure(c) do
    global_operation(func: f, operation: "trans")
    closure_def(f, c)
  end

  relation called_unlocked(func: func_id), private: true

  rule called_unlocked(g) do
    mnesia_write_table(func: g)
    call_edge(h, g)
    not locked_closure(h)
  end

  relation under_lock(func: func_id), private: true

  rule under_lock(g), do: locked_closure(g)

  rule under_lock(g) do
    mnesia_write_table(func: g)
    function_def(func: g, exported: 0)
    call_edge(callee: g)
    not called_unlocked(g)
  end

  relation unlocked_writer(table: symbol), private: true

  rule unlocked_writer(t) do
    mnesia_write_table(func: g, table: t)
    not under_lock(g)
  end

  relation serialized_by_lock(func: func_id, table: symbol), private: true

  rule serialized_by_lock(f, t) do
    reads_then_writes_record(func: f, table: t)
    under_lock(f)
    not unlocked_writer(t)
  end

  @doc """
  Resolve Mnesia write tables from literals, caller parameters, or record element 0.
  Transactional writes and atomic counters are also rivals to unlocked dirty pairs.
  """
  relation mnesia_write_table(write: instr_id, func: func_id, table: symbol), private: true

  rule mnesia_write_table(w, f, t) do
    mnesia_operation(id: w, func: f, kind: "write", table: {:literal, t})
  end

  rule mnesia_write_table(w, f, t) do
    mnesia_operation(id: w, func: f, kind: "write", table: {:param, p})
    record_table_at_param(f, p, t)
  end

  rule mnesia_write_table(w, f, t) do
    mnesia_operation(id: w, func: f, kind: "write", table: {:element, 0, p})
    table_at_record(f, p, t)
  end

  rule table_at_record_asked(f, p) do
    mnesia_operation(func: f, kind: "write", table: {:element, 0, p})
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
    mnesia_operation(func: f, kind: "write", table: {:param, p})
  end

  @doc """
  A pair another process can interleave: the race but for its harm,
  what the harms below are asked of.
  """
  relation racing_record_pair(func: func_id, read: instr_id, write: instr_id), private: true

  rule racing_record_pair(f, r, w) do
    reads_then_writes_record(func: f, read: r, write: w, table: t)
    written_by_another_process(t, f)
    not serialized_by_lock(f, t)
  end

  @doc "Which dirty operation a Mnesia call is."
  relation dirty_operation(site: instr_id, operation: mnesia_op), private: true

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
           ),
           private: true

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
      (request_entry(func: e) and runs.walk.reaches(e, g)) or
      runs.outside_reaches(g)

    not records_apart(w, w2)
  end

  rule writer_walk.seed(g, g), do: mnesia_write_table(func: g)

  relation records_apart(write: instr_id, rival_write: instr_id), private: true

  rule records_apart(w, w2) do
    racing_record_pair(write: w)
    mnesia_operation(id: w, key: {:literal, k})
    mnesia_write_table(write: w2)
    mnesia_operation(id: w2, key: {:literal, k2})
    k != k2
  end

  rule records_apart(w, w2) do
    racing_record_pair(write: w)
    mnesia_write_table(write: w2)
    mnesia_operation(id: w2, key: {:local, made})
    minted_value(made)
  end

  @doc """
  A freshly generated reference, monitor, unique integer or random value, including one
  returned through a project wrapper.
  """
  relation minted_value(site: instr_id), private: true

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
  relation record_counts_in(write: instr_id), inline: true, private: true

  rule record_counts_in(w), do: record_made.stores(w)
  rule record_counts_in(w), do: mnesia_operation(id: w, operation: "dirty_update_counter")

  @doc "A writer that removes the record."
  relation record_removes(write: instr_id), private: true

  rule record_removes(w) do
    mnesia_operation(id: w, operation: op, kind: "write")

    (op = "dirty_delete") or (op = "delete") or (op = "dirty_delete_object") or
      (op = "delete_object")
  end

  @doc """
  A writer creates independent record state rather than a cached refill computed from a
  call or another store after a miss.
  """
  relation record_makes_own(write: instr_id), private: true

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
  # - fill: a write made after the read overwrites an intervening removal or change:
  # a fresh refill, or the default a get-or-create writes on a miss. Unlike the ETS
  # kind of that name (fills_from_source), the write need not be computed from a
  # source: a default written over a rival's newer record does the same harm, and
  # the rival must count, remove or make a record of its own.
  # Require a harm witness. Choose one finding per write by strongest kind, then prefer a
  # read local to the write, then the least read. Combine branches decided by the same
  # read and attach other reads, writes, and external rivals as `mnesia_race_frame`
  # evidence.

  @doc "A read that finds records by something other than their key."
  relation searches(read: instr_id), private: true

  rule searches(r), do: mnesia_operation(id: r, kind: "read", key: {:any})

  # Made of this pair's read (PairCarries, Argus.Rules.Clientlib.CheckThenAct).
  instance record_carried = PairCarries, pair: racing_record_pair, fresh: fill_source

  rule record_carried.read_in(r, g), do: mnesia_operation(id: r, func: g, kind: "read")
  rule record_carried.write_in(w, h), do: records.act(site: w, func: h)

  @doc """
  The decision a pair makes leaves the function, as decision_escapes
  asks of ETS.
  """
  relation record_decision_returned(meet: func_id, func: func_id, check: instr_id), private: true

  rule record_decision_returned(f, f, c) do
    reads_then_writes_record(func: f, read: c)
    records.carries(func: f, origin: src, check: c)
    returns_depends(f, src)
  end

  rule record_decision_returned(f, g, c) do
    record_decision_returned(f, h, c)
    records.carries(func: g, origin: {:call, h}, check: c)
    returns_depends(g, {:call, h})
  end

  @doc """
  The decision of a pair in a fun handed to a Mnesia activity leaves by
  the activity, which answers what its fun does: to the function that
  made the fun, and to a caller that answers with that function's
  result. The fun is no callee of either, so nothing carries the check
  there (`records.carries`), and the answer is followed by itself.
  """
  relation activity_answers(meet: func_id, func: func_id, check: instr_id), private: true

  rule activity_answers(f, g, c) do
    record_decision_returned(f, h, c)
    fun_handed_to(caller: g, fun: h, callee: {:mfa, ":mnesia", _, _})
  end

  rule activity_answers(f, g, c) do
    activity_answers(f, h, c)
    returns_depends(g, {:call, h})
  end

  rule record_decision_returned(f, g, c), do: activity_answers(f, g, c)

  relation record_decision_escapes(meet: func_id, check: instr_id), private: true

  rule record_decision_escapes(f, c) do
    record_decision_returned(f, g, c)
    call_decided(origin: {:call, g})
  end

  rule record_decision_escapes(f, c) do
    record_decision_returned(f, g, c)
    api_export(g)
    not callee_returns(g, "constant")
  end

  @doc "The pair's own path, as pair_path is for ETS."
  relation record_path(meet: func_id, check: instr_id, func: func_id), private: true

  rule record_path(f, c, f), do: reads_then_writes_record(func: f, read: c)

  rule record_path(f, c, g) do
    reads_then_writes_record(func: f, read: c)
    records.carried_through(f, c, g)
  end

  # The ETS rule's decision_sends, for records (DecisionSends).
  instance record_sends = DecisionSends

  rule record_sends.carried(meet: f, func: g, origin: src, read: r) do
    record_path(f, r, g)
    records.carries(func: g, origin: src, check: r)
  end

  relation record_decision_sends(meet: func_id, read: instr_id), inline: true, private: true

  rule record_decision_sends(f, r), do: record_sends.sends(f, r)

  @doc """
  A guard compares record data, starting at element 2 after the table and key, against
  a value stored by the write.
  """
  relation guards_record(meet: func_id, read: instr_id, write: instr_id), private: true

  rule guards_record(f, r, w) do
    reads_then_writes_record(func: f, read: r, write: w)
    record_path(f, r, g)
    records.carries(func: g, origin: src, check: r)
    field_compared(func: g, origin: src, pos: pos, other: os)
    pos >= 2
    records.act(site: w, func: g)
    site_reads(site: w, func: g, origin: os)
  end

  rule guards_record(f, r, w) do
    reads_then_writes_record(func: f, read: r, write: w)
    record_path(f, r, g)
    records.carries(func: g, origin: src, check: r)
    field_compared(func: g, origin: src, pos: pos, other: os)
    pos >= 2
    records.act(site: w, func: h)
    site_reads(site: w, func: h, origin: {:param, n})
    call_arg_reads(caller: g, callee: h, arg_pos: n, origin: os)
  end

  @doc """
  Two dirty writes of one function that no trip through the function
  makes both of (mnesia_write_order orders neither). Mutually exclusive
  dirty writes are alternative branches, not additional effects. Another
  write on the same path, such as a charge after a marker, does count.
  """
  relation exclusive_writes(first: instr_id, second: instr_id), private: true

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
  relation decides_more_here(func: func_id, read: instr_id, write: instr_id), private: true

  rule decides_more_here(f, r, w) do
    racing_record_pair(f, r, w)
    records.carries(func: f, origin: src, check: r)
    effect_decided(f, src)
  end

  rule decides_more_here(f, r, w) do
    racing_record_pair(f, r, w)
    records.carries(func: f, origin: src, check: r)
    site_depends(site: s, func: f, origin: src)
    s != w
    shared_write(s)
    not exclusive_writes(s, w)
  end

  relation record_race_kind(func: func_id, read: instr_id, write: instr_id, kind: symbol),
    private: true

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
  relation overwrites_found_record(meet: func_id, read: instr_id, write: instr_id), private: true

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

  # No `record_carried.fills` here, on purpose (above): the default of a
  # get-or-create is a fill by this kind, and is no refill from a source.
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
  relation tests_record_fields(meet: func_id, read: instr_id), private: true

  rule tests_record_fields(f, r) do
    record_path(f, r, g)
    records.carries(func: g, origin: src, check: r)
    field_decides(func: g, origin: src, pos: pos)
    pos >= 2
  end

  rule tests_record_fields(f, r) do
    record_path(f, r, g)
    records.carries(func: g, origin: src, check: r)
    call_arg_depends(caller: g, callee: h, arg_pos: n, origin: src)
    field_decides(func: h, origin: {:param, n}, pos: pos)
    pos >= 2
  end

  relation kind_rank(kind: symbol, rank: number), private: true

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
  relation read_rank(func: func_id, read: instr_id, rank: min(number)), private: true

  rule read_rank(f, r, m) do
    dirty_read_then_write_race(func: f, read: r, harm: k)
    kind_rank(k, m)
  end

  @doc """
  Prefer the read local to the write over a farther caller's read. Retain the outer
  read as evidence if its data is also written back.
  """
  relation read_in_own_function(write: instr_id), private: true

  rule read_in_own_function(w) do
    reads_then_writes_record(func: h, write: w)
    records.act(site: w, func: h)
  end

  relation ranked_race(
             func: func_id,
             read: instr_id,
             write: instr_id,
             kind: symbol,
             rank: number
           ),
           private: true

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
             operation: mnesia_op,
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
