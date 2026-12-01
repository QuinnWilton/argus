defmodule Argus.Rules.Analyses.Races.EtsRows do
  @moduledoc """
  ETS read followed by a write

  Require one public-table key, a concurrent rival write, and a harm witness. Protected
  tables have one writer. Follow checks, writes, and table parameters across functions,
  including unnamed allocations and externally supplied tables. Atomic alternatives
  include insert_new, update_counter, and select_replace.
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Races.Shared
  include Argus.Rules.Analyses.Races.EtsTables

  # Externally supplied tables
  #
  # A table parameter forwarded from an external library entry has unknown allocation
  # options. Treat it like a public table when multiple processes run the writer:
  # protected/private tables would reject non-owner writes. A single-process pair has no
  # assumed external rival; only visible forwarded uses can name this table.

  rule runs.seed(f), do: reads_then_writes(func: f)

  rule shown_key(k), do: decides_write(row: {_, k})
  rule shown_key(k), do: broad_delete(key: k)

  @doc """
  Rival writes

  A rival is another execution of the pair or a same-row write in a different running
  process. Resolve parameter keys at callers; only external entries retain
  arbitrary-key writes. Newly minted keys cannot collide with previously read rows and
  are excluded. A rival alone is insufficient; the next section requires a harm
  witness.
  """
  relation rival_table(table: table_ident), inline: true, private: true

  rule rival_table(table), do: contended(table: table)

  @doc """
  The tables a pair, or a delete by key after a read or a kill
  (`Argus.Rules.Analyses.Races.BroadDeletes`), is on in `func`.
  """
  relation contended(func: func_id, table: table_ident), inline: true

  rule contended(f, table), do: reads_then_writes(func: f, table: table)
  rule contended(f, table), do: broad_delete(func: f, table: table)

  rule runs.seed(f), do: contended(func: f)

  @doc "The tables a write or a counter bump may touch (`Argus.Rules.Clientlib.Tables`)."
  relation ets_operation_table(id: instr_id, table: table_ident)

  rule ets_operation_table(id, t) do
    race_table(id, t)
    ets_operation(id: id)
  end

  @doc "A write of a table some pair touches, in the function holding it."
  relation table_write(write: instr_id, func: func_id, table: table_ident), private: true

  rule table_write(w, g, table) do
    ets_operation(id: w, func: g, operation: op, kind: "write")
    row_write_operation(op)
    ets_operation_table(w, table)
    rival_table(table)
  end

  @doc "Writes of rows. setopts and give_away change a table's options and its owner."
  relation row_write_operation(operation: symbol), private: true

  rule row_write_operation(op) do
    ets_operation(operation: op, kind: "write")
    op != "setopts"
    op != "give_away"
  end

  # The row a rival write is of, as the function that may make it names it: by the key's
  # identity; freshly minted at the write, which no independently generated key equals; or
  # as a tuple or an element of a parameter a caller of the write's function builds and
  # hands in, which the facts do not name further.
  type rival_key ::
         keyed(key: ident) | minted(write: instr_id) | caller_tuple() | caller_element()

  @doc "The write's locally constructed key."
  relation write_key(write: instr_id, key: rival_key), private: true

  rule write_key(w, {:minted, w}) do
    table_write(write: w)
    minted_key(w)
  end

  rule write_key(w, {:keyed, k}) do
    table_write(write: w)
    operation_key(w, k)
    not minted_key(w)
  end

  # A write with no key the extractor names (select_delete, delete_all_
  # objects, deleting the table) touches any row.
  rule write_key(w, {:keyed, {:any}}) do
    table_write(write: w)
    not operation_key(operation: w)
  end

  @doc """
  rival_write(w, h, table, key): calling `h` may make write `w` of
  `table`, at the row h names `key`.
  """
  relation rival_write(write: instr_id, func: func_id, table: table_ident, key: rival_key)

  rule rival_write(write: w, func: g, table: table, key: key) do
    table_write(w, g, table)
    write_key(w, key)
    key != {:keyed, {:param, _}}
  end

  @doc "A parameter key, carried up to every caller that fills it."
  relation param_write(write: instr_id, func: func_id, table: table_ident, pos: number),
    private: true

  rule param_write(write: w, func: g, table: table, pos: q) do
    table_write(w, g, table)
    write_key(w, {:keyed, {:param, q}})
  end

  rule param_write(write: w, func: h, table: table, pos: p) do
    param_write(write: w, func: g, table: table, pos: n)
    call_arg_forward(caller: h, callee: g, arg_pos: n, forward_pos: p)
  end

  rule rival_write(write: w, func: h, table: table, key: {:keyed, {:literal, v}}) do
    param_write(write: w, func: g, table: table, pos: n)
    call_arg(caller: h, callee: g, arg_pos: n, value: v)
    v != "dynamic"
  end

  # A tuple the caller builds: `add({tab, :where_to_write}, v)`.
  rule rival_write(write: w, func: h, table: table, key: {:caller_tuple}) do
    param_write(write: w, func: g, table: table, pos: n)
    call_arg_tuple(caller: h, callee: g, arg_pos: n)
  end

  # Anything else a caller computes is a key the facts cannot name.
  rule rival_write(write: w, func: h, table: table, key: {:keyed, {:dynamic}}) do
    param_write(write: w, func: g, table: table, pos: n)
    call_arg(caller: h, callee: g, arg_pos: n, value: "dynamic")
  end

  rule rival_write(write: w, func: h, table: table, key: {:caller_element}) do
    param_write(write: w, func: g, table: table, pos: n)
    call_arg_element(caller: h, callee: g, arg_pos: n)
  end

  # External callers may supply any key. The same applies to parameters with no visible
  # caller, including passed closures and dynamically applied functions.
  rule rival_write(write: w, func: g, table: table, key: {:keyed, {:param, q}}) do
    param_write(write: w, func: g, table: table, pos: q)
    runs.outside_caller(g)
  end

  rule rival_write(write: w, func: g, table: table, key: {:keyed, {:param, q}}) do
    param_write(write: w, func: g, table: table, pos: q)
    not param_filled(g, q)
  end

  relation param_filled(func: func_id, pos: number), private: true

  rule param_filled(g, n) do
    param_write(func: g)
    call_arg(callee: g, arg_pos: n)
  end

  rule param_filled(g, n) do
    param_write(func: g)
    call_arg_forward(callee: g, arg_pos: n)
  end

  @doc """
  Keys treated as disjoint: distinct literals, incompatible tuple shapes, process-owned
  self() rows, and minted keys. Literal keys are also assumed distinct from computed
  keys; collisions where computation reproduces a literal are a known blind spot.
  """
  relation keys_apart(key: ident, rival: rival_key), demand: [:key]

  rule keys_apart(key, {:keyed, {:literal, k2}}) do
    key = {:literal, k}
    rival_write(key: {:keyed, {:literal, k2}})
    k != k2
  end

  # A literal that is no tuple, and a tuple: one a write spells, or one its caller builds.
  rule keys_apart(key, rival) do
    key = {:literal, k}
    not matches?(k, "[{].*")
    rival_write(key: rival)
    (rival = {:keyed, {:tuple, _}}) or (rival = {:caller_tuple})
  end

  rule keys_apart(key, {:keyed, {:literal, k2}}) do
    key = {:tuple, _}
    rival_write(key: {:keyed, {:literal, k2}})
    not matches?(k2, "[{].*")
  end

  rule keys_apart(key, {:keyed, {:self}}) do
    key = {:literal, _}
    rival_write(key: {:keyed, {:self}})
  end

  rule keys_apart(key, rival) do
    key = {:self}
    rival_write(key: rival)
    (rival = {:keyed, {:literal, _}}) or (rival = {:keyed, {:self}})
  end

  rule keys_apart(key, {:minted, w}) do
    rival_write(key: {:minted, w})
  end

  rule keys_apart(key, {:keyed, {:literal, k2}}) do
    key != {:literal, _}
    key != {:any}
    key != {:tuple, _}
    rival_write(key: {:keyed, {:literal, k2}})
  end

  rule keys_apart(key, rival) do
    key = {:literal, _}
    computed_in_view(rival)
  end

  # Two tuple keys of different arity, or with different literals at one position, are
  # different rows: `{id, :meta}` is not `{id, :seq}`, nor `{:collected, id, name}`. A
  # literal element is assumed apart from a computed one, as a literal key is from a
  # computed key. A parameter element may be any value, so it is apart from nothing;
  # elements compare by position and literal alone, which mean the same in every
  # function.
  rule keys_apart(key, {:keyed, {:tuple, k2}}) do
    key = {:tuple, k}
    rival_write(key: {:keyed, {:tuple, k2}})
    tuple_elements_apart(k, k2)
  end

  relation tuple_elements_apart(k: symbol, k2: symbol), private: true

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
    tuple_key_element(key: k, pos: p, element: {:literal, v})
    tuple_key_element(key: k2, pos: p, element: {:literal, v2})
    v != v2
  end

  rule tuple_elements_apart(k, k2) do
    tuple_key_pair(k, k2)
    tuple_key_element(key: k, pos: p, element: {:literal, _})
    tuple_key_element(key: k2, pos: p, element: e2)
    computed_element(e2)
  end

  rule tuple_elements_apart(k, k2) do
    tuple_key_pair(k, k2)
    tuple_key_element(key: k, pos: p, element: e)
    computed_element(e)
    tuple_key_element(key: k2, pos: p, element: {:literal, _})
  end

  @doc "A pair's tuple key and a rival's, both with known elements."
  relation tuple_key_pair(k: symbol, k2: symbol), private: true

  rule tuple_key_pair(k, k2) do
    keys_apart_asked({:tuple, k})
    rival_write(key: {:keyed, {:tuple, k2}})
    tuple_key_position(key: k)
    tuple_key_position(key: k2)
  end

  @doc """
  A tuple key's elements, by the key's spelling: one spelling, one shape. A spelling a
  match pattern also has is left out, since there `:_` is a wildcard and not a literal.
  """
  relation tuple_key_element(key: symbol, pos: number, element: ident), private: true

  rule tuple_key_element(key: k, pos: p, element: e) do
    ets_key(op, {:tuple, k})
    ets_key_element(id: op, pos: p, element: e)
    not pattern_tuple_key(k)
  end

  relation tuple_key_position(key: symbol, pos: number), private: true

  rule tuple_key_position(k, p), do: tuple_key_element(key: k, pos: p)

  relation pattern_tuple_key(key: symbol), private: true

  rule pattern_tuple_key(k) do
    ets_key(op, {:tuple, k})
    ets_operation(id: op, operation: "match")
  end

  rule pattern_tuple_key(k) do
    ets_key(op, {:tuple, k})
    ets_operation(id: op, operation: "match_object")
  end

  @doc """
  Elements a function computes, as computed_in_view's keys are computed, and the
  calling process, which no literal is.
  """
  relation computed_element(element: ident), private: true

  rule computed_element(e) do
    tuple_key_element(element: e)
    (e = {:local, _}) or (e = {:field, _}) or (e = {:self}) or (e = {:element, _, _})
  end

  @doc """
  Computed keys include local/dynamic values, map fields, and parameter elements.
  External or unfilled parameters may name any key.
  """
  relation computed_in_view(rival: rival_key), private: true

  rule computed_in_view(rival) do
    rival_write(key: rival)

    (rival = {:keyed, {:dynamic}}) or (rival = {:keyed, {:local, _}}) or
      (rival = {:keyed, {:field, _}}) or (rival = {:keyed, {:element, _, _}}) or
      (rival = {:caller_element})
  end

  # The keys keys_apart is asked about: a broad delete's, and a pair's
  # as `pair_key_of` holds it, in the meeting function's terms. Those are
  # the keys the rules of `rival` and of the broad delete negate
  # keys_apart at: at a key nothing asked, the negation would hold
  # because nothing asked.
  rule keys_apart_asked(k), do: broad_delete(key: k)
  rule keys_apart_asked(k), do: pair_key_of(key: k)

  relation pair_key_of(func: func_id, read: instr_id, write: instr_id, key: ident), private: true

  rule pair_key_of(func: f, read: r, write: w, key: k) do
    reads_then_writes(func: f, read: r, write: w)
    rows.meets(func: f, check: r, act: w, key: k)
  end

  rule runs.seed(h), do: rival_write(func: h)

  rule writer_walk.seed(h, h), do: rival_write(func: h)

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
           ),
           private: true

  rule rival(func: f, read: r, write: w, rival_write: w, rival_func: f) do
    reads_then_writes(func: f, read: r, write: w)
    not runs.single_process(f)
    pair_key_of(func: f, read: r, write: w, key: k)
    k != {:self}
    not held_row(w)
  end

  rule rival(func: f, read: r, write: w, rival_write: w2, rival_func: h) do
    reads_then_writes(func: f, read: r, write: w, table: table)
    pair_key_of(func: f, read: r, write: w, key: k)
    rival_write(write: w2, func: h, table: table, key: k2)
    w2 != w
    not keys_apart(k, k2)
    concurrent(f, h, w2)
  end

  # The pair's write may also be called independently, such as an accessor used by both
  # an incrementer and a resetter. Calls merely executing the pair are not separate
  # rivals. A helper used by a single-process pair counts if another process also runs
  # it.
  rule rival(func: f, read: r, write: w, rival_write: w, rival_func: h) do
    reads_then_writes(func: f, read: r, write: w, table: table)
    runs.single_process(f)
    pair_key_of(func: f, read: r, write: w, key: k)
    rival_write(write: w, func: h, table: table, key: k2)
    h != f
    not keys_apart(k, k2)
    concurrent(f, h, w)
  end

  rule rival(func: f, read: r, write: w, rival_write: w, rival_func: h) do
    reads_then_writes(func: f, read: r, write: w, table: table)
    not runs.single_process(f)
    pair_key_of(func: f, read: r, write: w, key: k)
    rival_write(write: w, func: h, table: table, key: k2)
    not writer_walk.reaches(f, h)
    not writer_walk.reaches(h, f)
    not keys_apart(k, k2)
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
  relation value_write(w: instr_id), private: true

  rule value_write(w) do
    ets_operation(id: w, operation: op, kind: "write")
    (op = "insert") or (op = "update_element")
  end

  relation makes_row(write: instr_id), private: true

  rule makes_row(w), do: ets_operation(id: w, operation: "insert", kind: "write")
  rule makes_row(w), do: ets_operation(id: w, operation: "insert_new", kind: "write")

  rule makes_row(w) do
    ets_operation(id: w, operation: "update_counter", kind: "write")
    remote_call(id: w, mod: ":ets", func: "update_counter", arity: 4)
  end

  relation removal(write: instr_id), private: true

  rule removal(w) do
    ets_operation(id: w, operation: op, kind: "write")
    ets_removal_operation(op)
  end

  @doc """
  A write that changes what the row holds: stores a value, counts in it,
  or removes it.
  """
  relation changes_row(write: instr_id), private: true

  rule changes_row(w) do
    ets_operation(id: w, operation: op, kind: "write")
    op != "insert_new"
  end

  @doc """
  Counting writes include update_counter, read-derived write-backs, and replacement of
  rows holding atomics/counters arrays whose accumulated counts would be lost.
  """
  relation counts_in(write: instr_id, func: func_id), private: true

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
    rival_value(write: w, func: h, origin: s)
    rival_made.made(h, s)
  end

  @doc """
  Translate a rival's stored value into the function naming its key, through the same
  lifted caller chain used for the key.
  """
  relation rival_value(write: instr_id, func: func_id, origin: origin), private: true

  rule rival_value(write: w, func: g, origin: s) do
    table_write(write: w, func: g)
    value_write(w)
    site_reads(site: w, func: g, origin: s)
  end

  rule rival_value(write: w, func: h, origin: s) do
    rival_value(write: w, func: g, origin: {:param, n})
    param_write(write: w, func: g)
    call_arg_reads(caller: h, callee: g, arg_pos: n, origin: s)
  end

  # Made of a read of the table, in the rival's terms (MadeOfRead, asked
  # of the rivals' values).
  instance rival_made = MadeOfRead

  rule rival_made.read(r), do: ets_operation(id: r, kind: "read")

  rule rival_made.write(w, g) do
    table_write(write: w, func: g)
    value_write(w)
  end

  rule rival_made.asked(h, s) do
    rival_value(write: w, func: h, origin: s)
    rival_write(write: w, func: h)
  end

  relation stores_counters(write: instr_id), private: true

  rule stores_counters(w) do
    ets_operation(id: w, operation: op, kind: "write")
    ets_insert_operation(op)
    ets_value(id: w, value: {:local, made})
    remote_call(id: made, mod: m, func: "new", arity: 2)
    (m = ":atomics") or (m = ":counters")
  end

  @doc """
  A refill obtains its value from a call or another store, such as Mnesia or a
  registry. Other values are local to the writer.
  """
  relation fill_source(origin: origin)

  rule fill_source({:call, g}), do: site_reads(origin: {:call, g})
  rule fill_source({:call, g}), do: call_arg_reads(origin: {:call, g})

  rule fill_source({:site, r}) do
    site_reads(origin: {:site, r})
    not ets_operation(id: r)
  end

  rule fill_source({:site, r}) do
    call_arg_reads(origin: {:site, r})
    not ets_operation(id: r)
  end

  @doc """
  A refill row is a cached value computed on a miss or stale read. Other writes
  establish independent state, such as a pid, caller value, or count.
  """
  relation refill_row(write: instr_id), private: true

  rule refill_row(w), do: ets_carried.fills(write: w)

  @doc "A rival that makes the row with a value of its own, not a refill."
  relation makes_own_row(write: instr_id), private: true

  rule makes_own_row(w) do
    makes_row(w)
    not refill_row(w)
  end

  @doc """
  A rival that rewrites the row with a value of its own, or removes it:
  what makes a refill stale.
  """
  relation invalidates(write: instr_id, func: func_id), private: true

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
           ),
           private: true

  rule decides_too(func: f, read: r, write: w, rival_write: w, rival_func: f) do
    rival(func: f, read: r, write: w, rival_write: w, rival_func: f)
  end

  rule decides_too(func: f, read: r, write: w, rival_write: w2, rival_func: h) do
    rival(func: f, read: r, write: w, rival_write: w2, rival_func: h)
    rows.meets(act: w2)
  end

  @doc """
  The write's value is minted by a call the writing function also
  returns, to a caller that uses it or one outside the program.
  """
  relation mint_handed_out(w: instr_id), private: true

  rule mint_handed_out(w) do
    rows.act(site: w, func: h)
    site_reads(site: w, func: h, origin: {:call, g})
    mints(g)
    returns_depends(h, {:call, g})
    result_leaves(h)
  end

  relation result_leaves(func: func_id), private: true

  rule result_leaves(h) do
    rows.act(func: h)
    api_export(h)
  end

  rule result_leaves(h) do
    rows.act(func: h)
    site_depends(origin: {:call, h})
  end

  rule result_leaves(h) do
    rows.act(func: h)
    call_decided(origin: {:call, h})
  end

  rule result_leaves(h) do
    rows.act(func: h)
    call_arg_depends(origin: {:call, h})
  end

  rule result_leaves(h) do
    rows.act(func: h)
    returns_depends(origin: {:call, h})
  end

  @doc """
  The pair's decision escapes through a returned result to a branching caller or an
  external export. A constant-return spec rules out a returned decision.
  """
  relation decision_returned(meet: func_id, func: func_id, check: instr_id), private: true

  rule decision_returned(f, f, c) do
    reads_then_writes(func: f, read: c)
    rows.carries(func: f, origin: src, check: c)
    returns_depends(f, src)
  end

  rule decision_returned(f, g, c) do
    decision_returned(f, h, c)
    rows.carries(func: g, origin: {:call, h}, check: c)
    returns_depends(g, {:call, h})
  end

  relation decision_escapes(meet: func_id, check: instr_id), private: true

  rule decision_escapes(f, c) do
    decision_returned(f, g, c)
    call_decided(origin: {:call, g})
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
  relation verdict_escapes(func: func_id, check: instr_id), private: true

  rule verdict_escapes(f, c) do
    decision_escapes(f, c)
    not ets_carried.answers(f, c)
  end

  @doc """
  Inspect additional decisions and effects only along this pair's returned-read path to
  its meeting function. Shared accessors can belong to separate pairs with different
  decisions.
  """
  relation pair_path(meet: func_id, check: instr_id, func: func_id), private: true

  rule pair_path(f, c, f), do: reads_then_writes(func: f, read: c)

  rule pair_path(f, c, g) do
    reads_then_writes(func: f, read: c)
    rows.carried_through(f, c, g)
  end

  @doc """
  The decision tests row contents beyond the key, directly or through a helper.
  Presence checks and key comparisons alone do not establish a content-dependent
  decision.
  """
  relation tests_row_fields(meet: func_id, read: instr_id), private: true

  rule tests_row_fields(f, r) do
    pair_path(f, r, g)
    rows.carries(func: g, origin: src, check: r)
    field_decides(func: g, origin: src, pos: pos)
    pos >= 1
  end

  rule tests_row_fields(f, r) do
    pair_path(f, r, g)
    rows.carries(func: g, origin: src, check: r)
    call_arg_depends(caller: g, callee: h, arg_pos: n, origin: src)
    field_decides(func: h, origin: {:param, n}, pos: pos)
    pos >= 1
  end

  @doc """
  A guard compares a non-key row field with the value later stored, along this pair's
  data path or in a receiving helper.
  """
  relation guards_row(meet: func_id, read: instr_id, write: instr_id), private: true

  rule guards_row(f, r, w) do
    reads_then_writes(func: f, read: r, write: w)
    pair_path(f, r, g)
    rows.carries(func: g, origin: src, check: r)
    field_compared(func: g, origin: src, pos: pos, other: os)
    pos >= 1
    rows.act(site: w, func: g)
    site_reads(site: w, func: g, origin: os)
  end

  rule guards_row(f, r, w) do
    reads_then_writes(func: f, read: r, write: w)
    pair_path(f, r, g)
    rows.carries(func: g, origin: src, check: r)
    field_compared(func: g, origin: src, pos: pos, other: os)
    pos >= 1
    rows.act(site: w, func: h)
    site_reads(site: w, func: h, origin: {:param, n})
    call_arg_reads(caller: g, callee: h, arg_pos: n, origin: os)
  end

  rule guards_row(f, r, w) do
    reads_then_writes(func: f, read: r, write: w)
    pair_path(f, r, g)
    rows.carries(func: g, origin: src, check: r)
    call_arg_depends(caller: g, callee: h, arg_pos: n, origin: src)
    field_compared(func: h, origin: {:param, n}, pos: pos, other: os)
    pos >= 1
    rows.act(site: w, func: h)
    site_reads(site: w, func: h, origin: os)
  end

  @doc """
  The read controls additional effects beyond the paired write: sends, external
  effects, other shared-state writes, or messages passed through one helper.
  """
  relation decides_more(meet: func_id, read: instr_id, write: instr_id), private: true

  rule decides_more(f, r, w) do
    reads_then_writes(func: f, read: r, write: w)
    pair_path(f, r, g)
    rows.carries(func: g, origin: src, check: r)
    effect_decided(g, src)
  end

  rule decides_more(f, r, w) do
    reads_then_writes(func: f, read: r, write: w, table: table)
    pair_path(f, r, g)
    rows.carries(func: g, origin: src, check: r)
    site_depends(site: s, func: g, origin: src)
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
  relation decision_hands(meet: func_id, read: instr_id, write: instr_id, helper: func_id),
    private: true

  rule decision_hands(meet: f, read: r, write: w, helper: h) do
    reads_then_writes(func: f, read: r, write: w)
    pair_path(f, r, g)
    rows.carries(func: g, origin: src, check: r)
    call_arg_reads(caller: g, callee: h, origin: src)
  end

  # What the helper runs in its caller's process.
  instance decision_reach = Forward[root: func_id]

  rule decision_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule decision_reach.root(h, h), do: decision_hands(helper: h)

  @doc "changes_table(func, table): func writes the ETS table `table`."
  relation changes_table(func: func_id, table: table_ident), private: true

  rule changes_table(k, table) do
    ets_operation(id: s, func: k, kind: "write")
    ets_operation_table(s, table)
  end

  @doc """
  Other state changes include shared stores, registration, sends, peer calls/casts, and
  external runtime writes to processes, ports, files, networks, or nodes.
  """
  relation changes_other_state(func: func_id), private: true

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
  relation other_state_write(site: instr_id, table: table_ident), private: true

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

  # A send, a call or a cast, where the read's value decides on the pair's
  # path or one call down (DecisionSends, Argus.Rules.Clientlib.CheckThenAct).
  instance row_sends = DecisionSends

  rule row_sends.carried(meet: f, func: g, origin: src, read: r) do
    pair_path(f, r, g)
    rows.carries(func: g, origin: src, check: r)
  end

  @doc """
  A rival is a different write or a separate invocation of the paired write, possibly
  with a caller-supplied key.
  """
  relation other_site(func: func_id, write: instr_id, rival_write: instr_id, rival_func: func_id),
    private: true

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
  relation fills_from_source(func: func_id, read: instr_id, write: instr_id), private: true

  rule fills_from_source(f, r, w) do
    ets_carried.fresh_used(func: f, read: r, write: w, origin: src)
    changing_source(src)
  end

  relation changing_source(origin: origin), private: true

  rule changing_source({:site, s}), do: fill_source({:site, s})

  rule changing_source({:call, g}) do
    fill_source({:call, g})
    reads_state(g)
  end

  @doc """
  A function, or a call site's callee outside the program, whose answer
  may depend on state that changes.
  """
  relation reads_state(func: func_id), private: true

  rule reads_state(g) do
    fill_source({:call, g})
    unknown_call(callee: g)
  end

  rule reads_state(g) do
    fill_source({:call, g})
    protocol_dispatch(id: id)
    remote_call(id: id, mod: m, func: n, arity: a)
    g = {:mfa, m, n, a}
  end

  rule reads_state(g) do
    fill_source({:call, g})
    impure_call(id: id, category: category, mode: "read")
    category != "time"
    category != "random"
    remote_call(id: id, mod: m, func: n, arity: a)
    g = {:mfa, m, n, a}
  end

  rule reads_state(g), do: state_reader(g)

  @doc "A program function that reads changing state on its own stack."
  relation state_reader(func: func_id), private: true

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
           ),
           private: true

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
  relation overwrites_found_row(meet: func_id, read: instr_id, write: instr_id), private: true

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
  relation minted_key(write: instr_id), private: true

  rule minted_key(w) do
    makes_row(w)
    operation_key(w, {:local, made})
    remote_call(id: made, mod: m, func: n, arity: a)
    minting_call(m, n, a)
  end

  @doc """
  The table's row-creating writes all use freshly minted keys. Require at least one
  such write and no other key source.
  """
  relation mints_rows(table: table_ident), private: true
  relation names_rows(table: table_ident), private: true

  rule mints_rows(t) do
    race_table(w, t)
    minted_key(w)
  end

  rule names_rows(t) do
    race_table(w, t)
    makes_row(w)
    not minted_key(w)
  end

  @doc """
  Every row uses a minted key, so only its creator can name it. Holding the table alone
  does not establish access to a specific row.
  """
  relation mints_every_row(table: table_ident), private: true

  rule mints_every_row(t) do
    mints_rows(t)
    not names_rows(t)
  end

  @doc """
  The table may contain rows keyed by supplied or computed values. held_row tests the
  opposite case.
  """
  relation on_table_not_all_minted(write: instr_id), private: true

  rule on_table_not_all_minted(w) do
    reads_then_writes(write: w)
    race_table(w, t)
    not mints_every_row(t)
  end

  relation held_row(write: instr_id), private: true

  rule held_row(w) do
    reads_then_writes(write: w)
    ets_table(id: w)
    not makes_row(w)
    not on_table_not_all_minted(w)
  end

  # A write another process makes, as made by calling `func`: the
  # function that names its key (rival, above).
  type RivalWrite :: record(write: instr_id, func: func_id)

  @doc """
  The table is public or supplied by external callers, allowing writes from multiple
  caller processes.
  """
  relation on_public_table(row: EtsRow), private: true

  rule on_public_table(row) do
    decides_write(row: row)
    row = {table, _}
    race_table_public(table)
  end

  rule on_public_table(row) do
    decides_write(row: row)
    row = {{:handed_in, _, _}, _}
  end

  @doc """
  A competing process can write the same row between the paired read and write, either
  by running the pair again or executing another write.
  """
  relation lands_between(rival: RivalWrite, read: instr_id, write: instr_id, func: func_id),
    private: true

  rule lands_between(rival: {w2, h}, read: r, write: w, func: f) do
    rival(func: f, read: r, write: w, rival_write: w2, rival_func: h)
  end

  @doc """
  The rival's interleaving causes harm that neither serial ordering produces.
  ets_harm_by supplies the witness.
  """
  relation harms(rival: RivalWrite, read: instr_id, write: instr_id, func: func_id, harm: symbol),
    private: true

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
           ),
           private: true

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
             name: table_shown,
             key: symbol,
             read: instr_id,
             write: instr_id,
             kind: symbol
           ),
           private: true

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
    row = {table, k}
    key_text(k, key)
    table_shown_as(func, table, name)
    reported_at(func, read, read_at)
    reported_at(func, write, write_at)
    in_module(func, mod)
  end

  @doc """
  Display tables by registered name, allocation name, field-site names, or the
  receiving zero-based parameter for externally supplied tables.
  """
  relation table_shown_as(func: func_id, table: table_ident, name: table_shown), private: true

  rule table_shown_as(f, {:named, t}, {:by_name, t}) do
    decides_write(func: f, row: {{:named, t}, _})
  end

  # A table known by where it is made or kept, by the name its site gives it.
  rule table_shown_as(f, table, {:by_name, name}) do
    decides_write(func: f, row: {table, _})
    (table = {:new, _}) or (table = {:read_from, _, _})
    table_made_at(table, n)
    ets_new(id: n, name: name)
  end

  # A sliced site's table, by the field it is kept under.
  rule table_shown_as(f, {:slice, n, s}, {:under_field, s}) do
    decides_write(func: f, row: {{:slice, n, s}, _})
  end

  rule table_shown_as(f, table, {:in_param, p}) do
    decides_write(func: f, row: {table, _})
    table = {:handed_in, _, _}
    param_table(f, p, table)
  end

  @doc """
  How much an interleaving costs, strongest first: the finding is
  reported at its strongest harm.
  """
  relation ets_harm_rank(kind: symbol, rank: number), private: true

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
  relation ets_best_rank(func: func_id, read: instr_id, write: instr_id, rank: min(number)),
    private: true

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
             name: table_shown,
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
  relation same_race(func: func_id, write: instr_id, other: instr_id), inline: true, private: true

  rule same_race(f, w, w), do: ets_writes.reported(func: f, write: w)
  rule same_race(f, w, w2), do: ets_writes.also_writes(w, w2, f)

  relation race_rank(func: func_id, read: instr_id, write: instr_id, rank: number), private: true

  relation same_race_rank(func: func_id, read: instr_id, write: instr_id, rank: min(number)),
    private: true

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
end
