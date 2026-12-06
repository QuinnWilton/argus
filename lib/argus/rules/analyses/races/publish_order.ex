defmodule Argus.Rules.Analyses.Races.PublishOrder do
  @moduledoc """
  Premature publication

  A writer publishes value V in table A before creating the row keyed by V in B. A
  concurrent reader can obtain V from A and fail on B's missing row. Write B before
  publishing V; a losing insert_new publication may require cleanup.
  Resolve writes through same-process helpers and translate parameter keys into caller
  terms. `ets_effect_order` orders them within one iteration. Join value/key identities
  and table identities without requiring a literal V.
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Races.Shared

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
           ),
           private: true

  rule publish_order_race(
         writer: writer,
         publish: publish,
         complete: complete,
         reader: reader,
         reader_func: reader_func
       ) do
    gap_read(
      writer: writer,
      publish: publish,
      complete: complete,
      reader: reader,
      reader_func: reader_func
    )

    can_read_in_the_gap(writer, reader_func)
  end

  @doc """
  The reader targets the completing write's shared table and can leak a missing-row
  exception. A matching local or all-caller rescue suppresses the crash.
  """
  relation looks_up_row_of(reader: instr_id, complete: instr_id)

  rule looks_up_row_of(r, w2) do
    readable_elsewhere(w2, b)
    ets_table(r, b)
  end

  @doc """
  A read of the published table hands its values out, and the reader's
  key may be one of them (key_may_come_from, below).
  """
  relation finds_published_value(reader: instr_id, publish: instr_id), private: true

  rule finds_published_value(r, w1) do
    ets_table(w1, a)
    key_may_come_from(r, a)
  end

  @doc "A table some read hands a value out of (hands_out, below)."
  relation handed_out_from(table: table_ident), private: true

  rule handed_out_from(a) do
    ets_table(ra, a)
    hands_out(ra)
  end

  @doc """
  An explicit call instruction runs the callee on its caller's stack. runs_elsewhere
  applies only to execution edges lacking that direct call.
  """
  relation same_stack_site(site: instr_id, caller: func_id, callee: func_id), private: true

  rule same_stack_site(c, f, g), do: local_call(id: c, caller: f, target: g)

  rule same_stack_site(c, f, g) do
    remote_call(id: c, caller: f, mod: m, func: n, arity: a)
    g = {:mfa, m, n, a}
    function_def(func: g)
  end

  relation object_insert(w: instr_id, func: func_id), inline: true, private: true

  rule object_insert(w, f), do: ets_operation(id: w, func: f, operation: "insert", kind: "write")

  rule object_insert(w, f) do
    ets_operation(id: w, func: f, operation: "insert_new", kind: "write")
  end

  relation reaches_insert(func: func_id), private: true

  rule reaches_insert(f), do: object_insert(func: f)

  rule reaches_insert(f) do
    same_stack_site(caller: f, callee: g)
    reaches_insert(g)
  end

  rule insert_at_asked(f), do: ets_effect_order(func: f)

  rule insert_at_asked(g) do
    insert_at_asked(f)
    same_stack_site(caller: f, callee: g)
    reaches_insert(g)
  end

  @doc "`func` runs the insert `w` at `at`: w itself, or a call leading to it."
  relation insert_at(func: func_id, at: instr_id, w: instr_id), demand: [:func], private: true

  rule insert_at(f, w, w) do
    object_insert(w, f)
  end

  rule insert_at(f, c, w) do
    same_stack_site(c, f, g)
    insert_at(func: g, w: w)
  end

  @doc """
  The insert's key and the values past it, in `func`'s terms. A literal
  means the same everywhere; a parameter is what the call passes.
  """
  relation key_in(func: func_id, at: instr_id, w: instr_id, key: ident), private: true

  rule key_in(func: f, at: w, w: w, key: k) do
    insert_at(f, w, w)
    ets_key(w, k)
  end

  rule key_in(func: f, at: c, w: w, key: {:literal, k}) do
    insert_at(f, c, w)
    ets_key(w, {:literal, k})
  end

  rule key_in(func: f, at: c, w: w, key: k) do
    insert_at(f, c, w)
    key_in(func: g, w: w, key: {:param, p})
    ets_call_arg(id: c, callee: g, pos: p, value: k)
  end

  relation value_in(func: func_id, at: instr_id, w: instr_id, pos: number, value: ident),
    private: true

  rule value_in(func: f, at: w, w: w, pos: pos, value: v) do
    insert_at(f, w, w)
    ets_value(id: w, pos: pos, value: v)
  end

  rule value_in(func: f, at: c, w: w, pos: pos, value: {:literal, v}) do
    insert_at(f, c, w)
    ets_value(id: w, pos: pos, value: {:literal, v})
  end

  rule value_in(func: f, at: c, w: w, pos: pos, value: v) do
    insert_at(f, c, w)
    value_in(func: g, w: w, pos: pos, value: {:param, p})
    ets_call_arg(id: c, callee: g, pos: p, value: v)
  end

  @doc """
  W1 stores V in table A; W2 stores a row keyed by V in table B. Literal V needs no
  read from A.
  """
  relation publish_candidate(func: func_id, publish: instr_id, complete: instr_id), private: true

  rule publish_candidate(f, w1, w2) do
    ets_effect_order(f, a1, a2)
    w1 != w2
    value_in(func: f, at: a1, w: w1, value: v)
    v != {:literal, _}
    key_in(func: f, at: a2, w: w2, key: v)
  end

  @doc """
  Require two distinct rows: V is a non-key value in the published row and the
  completing row's key. The tables may be the same. Rewriting one key twice is not
  publication.
  """
  relation publishes_early(func: func_id, publish: instr_id, complete: instr_id)

  rule publishes_early(f, w1, w2) do
    publish_candidate(f, w1, w2)
    value_in(func: f, at: a1, w: w1, value: v)
    key_in(func: f, at: a1, w: w1, key: k)
    key_in(func: f, w: w2, key: v)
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
  relation hands_out(r: instr_id), private: true

  rule hands_out(r) do
    ets_operation(id: r, operation: "lookup")
    returns_depends(origin: {:site, r})
  end

  rule hands_out(r) do
    ets_operation(id: r, operation: "lookup")
    site_reads(origin: {:site, r})
  end

  rule hands_out(r) do
    ets_operation(id: r, operation: "lookup")
    call_arg_reads(origin: {:site, r})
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
  relation readable_elsewhere(id: instr_id, table: table_ident)

  rule readable_elsewhere(id, t) do
    ets_table(id, t)
    table_readable_elsewhere(t)
  end

  @doc """
  Candidate readers raise on missing rows in a completing table. Exclude literal keys,
  which cannot have been obtained from the published value.
  """
  relation gap_reader(reader: instr_id, reader_func: func_id, published: table_ident),
    private: true

  rule gap_reader(reader: r, reader_func: g, published: a) do
    publishes_early(publish: w1, complete: w2)
    ets_table(w1, a)
    handed_out_from(a)
    fails_if_row_missing(r, g)
    looks_up_row_of(r, w2)
    ets_key(id: r, key: k)
    k != {:literal, _}
  end

  # Reader key provenance
  #
  # The key must derive from the published table or an unknown external parameter/call
  # result. Keys known to come from unrelated sources cannot hold its published values.
  #

  rule from_table_asked(g, {:param, n}) do
    gap_reader(reader: r, reader_func: g)
    ets_key(r, {:param, n})
  end

  rule from_table_asked(g, s) do
    gap_reader(reader: r, reader_func: g)
    ets_key(id: r, key: k)
    k != {:param, _}
    site_reads(site: r, func: g, origin: s)
  end

  rule from_table_asked(c, s) do
    from_table_asked(g, {:param, n})
    call_arg_reads(caller: c, callee: g, arg_pos: n, origin: s)
  end

  rule from_table_asked(h, s) do
    from_table_asked(origin: {:call, h})
    returns_depends(h, s)
  end

  relation from_table(func: func_id, origin: origin, table: table_ident),
    demand: [:func, :origin],
    private: true

  rule from_table(func: g, origin: {:site, ra}, table: t) do
    ets_operation(id: ra, func: g, kind: "read")
    ets_table(ra, t)
  end

  rule from_table(func: g, origin: {:call, h}, table: t) do
    returns_depends(h, s)
    from_table(func: h, origin: s, table: t)
  end

  rule from_table(func: g, origin: {:param, n}, table: t) do
    call_arg_reads(caller: c, callee: g, arg_pos: n, origin: s)
    from_table(func: c, origin: s, table: t)
  end

  @doc "Sources whose origin the program does not show."
  relation open_source(func: func_id, origin: origin), private: true

  rule open_source(g, {:param, p}) do
    from_table_asked(g, {:param, p})
    api_export(g)
  end

  rule open_source(g, {:param, p}) do
    from_table_asked(g, {:param, p})
    fun_ref(callee: g)
  end

  rule open_source(g, {:call, called}) do
    from_table_asked(g, {:call, called})
    not returns_tracked(called)
  end

  # A parameter is open where a caller fills it from a source that is open there.
  rule open_source(g, {:param, n}) do
    from_table_asked(g, {:param, n})
    call_arg_reads(caller: c, callee: g, arg_pos: n, origin: s)
    open_source(c, s)
  end

  rule open_source(g, {:call, h}) do
    from_table_asked(g, {:call, h})
    returns_depends(h, s)
    open_source(h, s)
  end

  @doc "A function returns_depends has a row of."
  relation returns_tracked(called: func_id), private: true

  rule returns_tracked(h), do: returns_depends(func: h)

  @doc """
  An unknown-origin key may be the published value when it reads a different table. If
  both mappings share one table, require evidence that the reader extracted V there;
  otherwise it might be reading the already-published row itself.
  """
  relation key_may_come_from(r: instr_id, table: table_ident), private: true

  rule key_may_come_from(r, t) do
    gap_reader(reader: r, reader_func: g, published: t)
    ets_key(r, {:param, n})
    from_table(func: g, origin: {:param, n}, table: t)
  end

  rule key_may_come_from(r, t) do
    gap_reader(reader: r, reader_func: g, published: t)
    ets_key(r, {:param, n})
    open_source(g, {:param, n})
    not ets_table(r, t)
  end

  rule key_may_come_from(r, t) do
    gap_reader(reader: r, reader_func: g, published: t)
    ets_key(id: r, key: k)
    k != {:param, _}
    site_reads(site: r, func: g, origin: s)
    from_table(func: g, origin: s, table: t)
  end

  rule key_may_come_from(r, t) do
    gap_reader(reader: r, reader_func: g, published: t)
    ets_key(id: r, key: k)
    k != {:param, _}
    site_reads(site: r, func: g, origin: s)
    open_source(g, s)
    not ets_table(r, t)
  end

  # A key made of nothing the function shows: a value read out of a
  # persistent term, the environment or the configuration is made of
  # no argument of its read, so the dependence facts give it no origin
  # to call open.
  rule key_may_come_from(r, t) do
    gap_reader(reader: r, reader_func: g, published: t)
    ets_key(r, {:local, _})
    not site_reads(site: r, func: g)
    not ets_table(r, t)
  end

  @doc """
  The writers and readers whose processes are asked about: the race
  but for the processes.
  """
  relation gap_read(
             writer: func_id,
             publish: instr_id,
             complete: instr_id,
             reader: instr_id,
             reader_func: func_id
           ),
           private: true

  rule gap_read(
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
  end

  rule runs.seed(f), do: gap_read(writer: f)
  rule runs.seed(g), do: gap_read(reader_func: g)

  @doc """
  The reader can run between the writes, either through concurrent instances or in a
  process distinct from the writer.
  """
  relation can_read_in_the_gap(writer: func_id, reader_func: func_id), private: true

  rule can_read_in_the_gap(f, g) do
    gap_read(writer: f, reader_func: g)
    not runs.single_process(f)
  end

  rule can_read_in_the_gap(f, g) do
    gap_read(writer: f, reader_func: g)
    not runs.single_process(g)
  end

  rule can_read_in_the_gap(f, g) do
    gap_read(writer: f, reader_func: g)
    runs.beside_single_process(f, g)
  end

  @doc "The two tables, each as the `table_ident` its operation is on."
  relation ets_publish_order(
             mod: module_name,
             func: func_id,
             published_in: table_ident,
             completed_in: table_ident,
             publish: instr_id,
             complete: instr_id,
             reader: instr_id
           )

  output ets_publish_order

  rule ets_publish_order(
         mod: mod,
         func: writer,
         published_in: pub_table,
         completed_in: row_table,
         publish: publish,
         complete: complete,
         reader: reader
       ) do
    publish_order_race(writer: writer, publish: publish, complete: complete, reader: reader)
    in_module(writer, mod)
    ets_table(publish, pub_table)
    ets_table(complete, row_table)
    ets_table(reader, row_table)
  end
end
