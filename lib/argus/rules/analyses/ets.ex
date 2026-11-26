defmodule Argus.Rules.Analyses.Ets do
  @moduledoc """
  ETS ownership, lifetime, and concurrency checks: missing heirs, restart-window reads,
  concurrency options, ordered_set contention, growing tables, and stale unnamed-table
  references. Key-level read/write races belong to `Argus.Rules.Analyses.Races`.
  Use `ets_table` from `Argus.Rules.Clientlib.Tables` for identity: names for named tables,
  allocation sites for unnamed tables. Unresolved operations join no table unless a
  rule explicitly treats them as possibly touching an owner's table. Findings label
  creation sites by their supplied name; computed names are handled only where
  specified.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.ProcessStatem
  include Argus.Rules.Clientlib.Vocabulary
  include Argus.Rules.Clientlib.Tables
  include Argus.Rules.Clientlib.Tooling
  include Argus.Rules.Clientlib.Escape

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # ── Ownership & lifecycle ──────────────────────────────────────────

  # Table ownership
  #
  # The process executing :ets.new/2 owns the table. Roots identify server processes,
  # separately spawned processes, application processes, and framework-run behaviour
  # callbacks. own_stack_edge follows each root's stack across modules; client APIs run
  # in the caller's process.
  # Named tables created by helpers count as shared state. Unnamed tables returned by
  # another module or a behaviour are treated as caller-owned data. Assumption: returned
  # references are not also stored elsewhere.
  # `may_hold_table` requires creation on some path and supports lifetime findings.
  # Argus.Rules.Analyses.Failure requires creation on every init path and exclusive owner
  # execution to prove operations safe. Argus.Rules.Analyses.Races separately checks ownership of
  # rows by freshly minted keys. Traverse backward from creators and readers so reachability is
  # limited to relevant table functions.
  instance ets_reach = Backward[target: func_id], edge: own_stack_edge

  rule ets_reach.seed(f, f), do: ets_new(func: f)
  rule ets_reach.seed(f, f), do: ets_operation(func: f, kind: "read")
  rule ets_reach.seed(f, f), do: table_read(reader: f)
  # A function that spawns a linked process: which process runs it says
  # what the spawn ends with (linked_by, below).
  rule ets_reach.seed(f, f), do: spawn_call(caller: f, variant: "spawn_link")
  # An export of a module that makes a table: which process runs it says
  # whether its callers are in view (reader_called_from_outside, below).
  rule ets_reach.seed(e, e) do
    api_export(e)
    function_def(func: e, mod: m)
    ets_new(func: c)
    function_def(func: c, mod: m)
  end

  # A process a table may be held by, named for what starts it: the function
  # a spawn enters, a server's callback module, a behaviour's or an
  # application's. A union and not a glued text ("spawn " <> function), so
  # that two of them are one process only when they are of one kind.
  type root ::
         spawned(func: func_id)
         | server(mod: symbol)
         | behaviour(mod: symbol)
         | app(mod: symbol)

  relation process_root(root: func_id, process: root, mod: module_name, kind: symbol)

  rule process_root(root: c, process: {:server, m}, mod: m, kind: "server") do
    process_entry(m, c)
  end

  rule process_root(root: g, process: {:server, m}, mod: m, kind: "server"), do: own_start(g, m)

  # Special-process sys callbacks run in the process handling sys:handle_system_msg/6,
  # including callbacks that resume its loop.
  rule process_root(root: c, process: {:server, m}, mod: m, kind: "server") do
    own_start(mod: m)
    function_def(func: c, mod: m, name: n, arity: a)
    sys_callback(n, a)
  end

  relation sys_callback(name: symbol, arity: number)

  facts sys_callback: [
          {"system_continue", 3},
          {"system_terminate", 4},
          {"system_code_change", 4},
          {"system_get_state", 1},
          {"system_replace_state", 2}
        ]

  rule process_root(root: g, process: {:spawned, g}, mod: m, kind: "spawn") do
    process_start(kind: kind, runs: {:runs_function, g})
    kind != "server"
    function_def(func: g, mod: m)
    not own_start(g, m)
  end

  rule process_root(root: g, process: {:spawned, g}, mod: m, kind: "spawn") do
    fun_handed_to(fun: g, callee: h)
    fun_sink(h, "start")
    function_def(func: g, mod: m)
    not own_start(g, m)
  end

  rule process_root(root: c, process: {:app, m}, mod: m, kind: "app") do
    application_start(m, c)
  end

  rule process_root(root: f, process: {:behaviour, m}, mod: m, kind: "behaviour") do
    behaves_as(m, b)
    b != "Application"
    not process_behaviour_module(m)
    function_def(func: f, mod: m)
    not known_reaches(f)
  end

  @doc """
  A module's start function creates its own process and returns its pid, or starts no
  separate server. Excludes sidecar keepers. Includes a supervisor_bridge subsystem
  started on the module's own code, linked and stopped by the bridge.
  """
  relation own_start(root: func_id, mod: module_name)

  rule own_start(g, m) do
    process_start(id: id, func: s, kind: kind, runs: runs)
    kind != "server"
    start_function(s, m)
    function_def(func: g, mod: m)
    runs = {:runs_function, g}
    return_var(s, {:term, {:alloc, id}})
  end

  rule own_start(g, m) do
    process_start(func: s, process: p, kind: kind, runs: runs)
    kind != "server"
    start_function(s, m)
    function_def(func: g, mod: m)
    runs = {:runs_function, g}
    return_var(s, {:process, p})
  end

  rule own_start(g, m) do
    process_start(func: s, kind: kind, runs: runs)
    kind != "server"
    start_function(s, m)
    function_def(func: g, mod: m)
    runs = {:runs_function, g}
    not process_start(func: s, kind: "server")
  end

  rule own_start(g, m) do
    process_start(func: s, kind: kind, runs: runs)
    kind != "server"
    behaves_as(m, ":supervisor_bridge")
    callback_function(m, "init", s)
    function_def(func: g, mod: m)
    runs = {:runs_function, g}
  end

  relation start_function(func: func_id, mod: module_name)

  rule start_function(s, m) do
    function_def(func: s, mod: m, name: n)
    (n = "start") or (n = "start_link") or (n = "start_monitor")
  end

  @doc "A function a server, a spawned process or an application runs."
  relation known_root(root: func_id)

  rule known_root(c), do: process_entry(func: c)

  rule known_root(g) do
    process_start(kind: kind, runs: {:runs_function, g})
    kind != "server"
  end

  rule known_root(g) do
    fun_handed_to(fun: g, callee: h)
    fun_sink(h, "start")
  end

  rule known_root(c), do: application_start(func: c)

  relation known_reaches(func: func_id)

  rule known_reaches(t) do
    known_root(c)
    ets_reach.reaches(c, t)
  end

  @doc "The process `proc` (of module `mod`) runs `func` on its own stack."
  relation owner_reaches(process: root, mod: module_name, func: func_id)

  rule owner_reaches(p, m, t) do
    process_root(root: c, process: p, mod: m)
    ets_reach.reaches(c, t)
  end

  @doc """
  Process proc may own the table allocated at site: some path on its stack creates it.
  `Argus.Rules.Analyses.Failure`'s always_holds_table requires every path.
  """
  relation may_hold_table(name: symbol, process: root, mod: module_name, site: instr_id)

  rule may_hold_table(name: name, process: p, mod: mod, site: id) do
    ets_new(id, func, name)
    name != "dynamic"
    owner_reaches(p, mod, func)
    function_def(func: func, mod: mod)
    not handed_back(id, p)
  end

  # A named table belongs to the process executing :ets.new/2, including creation in
  # helpers. handed_back applies only to unnamed tables.
  rule may_hold_table(name: name, process: p, mod: mod, site: id) do
    ets_new(id, func, name)
    name != "dynamic"
    owner_reaches(p, mod, func)
    ets_option(id, "named_table", "true")
  end

  @doc """
  An unnamed table returned by a behaviour module, directly or nested in a returned
  term. return_var and field_store track it as caller-owned data.
  """
  relation handed_back(site: instr_id, process: root)

  rule handed_back(id, p) do
    process_root(process: p, kind: "behaviour")
    ets_new(id: id, func: f)
    not ets_option(id, "named_table", "true")
    table_allocation(id, f, t)
    returns_table(f, t)
  end

  relation returns_table(func: func_id, table: object)

  rule returns_table(f, t), do: return_var(f, {:table, t})

  rule returns_table(f, t) do
    returned_term(f, o)
    field_store(func: f, term: o, source: {:table, t})
  end

  relation returned_term(func: func_id, term: object)

  rule returned_term(f, o), do: return_var(f, {:term, o})

  rule returned_term(f, o) do
    returned_term(f, p)
    field_store(func: f, term: p, source: {:term, o})
  end

  # ── A table that dies with its owner ──

  @doc """
  A readable table dies with an owner lacking an heir, permanent restart, or
  application lifetime. `create` anchors the finding at :ets.new/2.
  """
  relation table_dies_with_owner(
             table: symbol,
             owner: root,
             owner_mod: module_name,
             create: instr_id
           )

  rule table_dies_with_owner(table: table, owner: owner, owner_mod: owner_mod, create: create) do
    may_hold_table(name: table, process: owner, mod: owner_mod, site: create)
    not has_heir(create)
    not private_table(create)
    not restarted_by_supervisor(owner)
    not lives_with_application(owner)
  end

  @doc """
  A private table is inaccessible to other processes. Its contents die with its owner,
  so no external reader can observe its disappearance.
  """
  relation private_table(create: instr_id)

  rule private_table(create), do: ets_option(create, "access", "private")

  @doc """
  A module-owned server, application, or behaviour process. Excludes separately spawned
  keepers, whose lifetime is independent of the module's supervision. A start function
  spawning its own implementation is a server root.
  """
  relation module_process(owner: root, mod: module_name)

  rule module_process(p, mod) do
    process_root(process: p, mod: mod, kind: kind)
    kind != "spawn"
  end

  @doc """
  The owner's module is a permanent static, dynamic, or added child whose restart
  recreates the table. Transient, temporary, and unresolved policies do not establish
  recovery.
  """
  relation restarted_by_supervisor(owner: root)

  rule restarted_by_supervisor(p) do
    module_process(p, mod)
    restart_policy(child: mod, restart: "permanent")
  end

  @doc """
  An application process or root supervisor owns the table for the application's
  lifetime, so it is not lost while that application continues.
  """
  relation lives_with_application(owner: root)

  rule lives_with_application(p) do
    module_process(p, mod)
    behaves_as(mod, "Application")
  end

  rule lives_with_application(p) do
    module_process(p, mod)
    application_root(mod)
  end

  relation ets_unprotected_owner(name: symbol, mod: module_name, site: instr_id)
  output ets_unprotected_owner

  rule ets_unprotected_owner(name, mod, site) do
    table_dies_with_owner(table: name, owner_mod: mod, create: site)
  end

  # ── Concurrent access patterns ─────────────────────────────────────

  @doc """
  Two modules read a table made without :read_concurrency, whose readers
  then take the table's lock in turn.
  """
  relation reads_without_read_concurrency(table: symbol, create: instr_id)

  rule reads_without_read_concurrency(table, create) do
    read_by_two_modules(create: create)
    makes_table(create, table)
    not made_for_concurrent_reads(create)
  end

  @doc """
  Two modules write a table made without :write_concurrency, whose
  writers then take the table's lock in turn.
  """
  relation writes_without_write_concurrency(table: symbol, create: instr_id)

  rule writes_without_write_concurrency(table, create) do
    written_by_two_modules(create: create)
    makes_table(create, table)
    not made_for_concurrent_writes(create)
  end

  @doc """
  Two modules write a table made as an ordered_set, whose writers contend
  more than a hash table's do.
  """
  relation ordered_set_written_by_two_modules(
             table: symbol,
             first: module_name,
             second: module_name,
             create: instr_id
           )

  rule ordered_set_written_by_two_modules(
         table: table,
         first: first,
         second: second,
         create: create
       ) do
    written_by_two_modules(create, first, second)
    makes_table(create, table)
    ordered_set(create)
  end

  @doc """
  Two modules, `first` before `second`, read the table made at `create`
  (each pair once).
  """
  relation read_by_two_modules(create: instr_id, first: module_name, second: module_name)

  rule read_by_two_modules(create, m1, m2) do
    reads_in_module(create, m1)
    reads_in_module(create, m2)
    m1 < m2
  end

  @doc """
  Two modules, `first` before `second`, write the table made at `create`
  (each pair once).
  """
  relation written_by_two_modules(create: instr_id, first: module_name, second: module_name)

  rule written_by_two_modules(create, m1, m2) do
    writes_in_module(create, m1)
    writes_in_module(create, m2)
    m1 < m2
  end

  @doc "Code of `mod` reads the table made at `create`."
  relation reads_in_module(create: instr_id, mod: module_name)

  rule reads_in_module(create, mod) do
    ets_operation(id: id, func: func, kind: "read")
    touches_made_table(id, create)
    function_def(func: func, mod: mod)
  end

  @doc "Code of `mod` writes the table made at `create`."
  relation writes_in_module(create: instr_id, mod: module_name)

  rule writes_in_module(create, mod) do
    ets_operation(id: id, func: func, kind: "write")
    touches_made_table(id, create)
    function_def(func: func, mod: mod)
  end

  @doc """
  The operation at `id` may touch the table the :ets.new/2 at `create`
  makes (`Argus.Rules.Clientlib.Tables`: the same table, by kind and identity).
  """
  relation touches_made_table(id: instr_id, create: instr_id)

  rule touches_made_table(id, create) do
    ets_operation(id: id)
    ets_table(id, t)
    table_made_at(t, create)
  end

  @doc """
  Use the literal name from :ets.new/2 for display. "dynamic" denotes a computed,
  unknown name.
  """
  relation makes_table(create: instr_id, table: symbol)

  rule makes_table(create, table) do
    ets_new(id: create, name: table)
    table != "dynamic"
  end

  relation made_for_concurrent_reads(create: instr_id)

  rule made_for_concurrent_reads(create), do: ets_option(create, "read_concurrency", "true")

  @doc ":write_concurrency true, or :auto."
  relation made_for_concurrent_writes(create: instr_id)

  rule made_for_concurrent_writes(create), do: ets_option(create, "write_concurrency", "true")
  rule made_for_concurrent_writes(create), do: ets_option(create, "write_concurrency", "auto")

  relation ordered_set(create: instr_id)

  rule ordered_set(create), do: ets_option(create, "type", "ordered_set")

  @doc "The module that makes the table at `create`."
  relation made_in(create: instr_id, mod: module_name)

  rule made_in(create, mod) do
    ets_new(id: create, func: func)
    function_def(func: func, mod: mod)
  end

  relation ets_missing_read_concurrency(name: symbol, mod: module_name, site: instr_id)
  output ets_missing_read_concurrency

  rule ets_missing_read_concurrency(name, mod, site) do
    reads_without_read_concurrency(name, site)
    made_in(site, mod)
  end

  relation ets_missing_write_concurrency(name: symbol, mod: module_name, site: instr_id)
  output ets_missing_write_concurrency

  rule ets_missing_write_concurrency(name, mod, site) do
    writes_without_write_concurrency(name, site)
    made_in(site, mod)
  end

  @doc "site is the :ets.new/2 instruction that chose ordered_set."
  relation ets_ordered_set_contention(
             name: symbol,
             mod1: module_name,
             mod2: module_name,
             site: instr_id
           )

  output ets_ordered_set_contention

  rule ets_ordered_set_contention(name: name, mod1: mod1, mod2: mod2, site: site) do
    ordered_set_written_by_two_modules(table: name, first: mod1, second: mod2, create: site)
  end

  # ── Stale reference risk ───────────────────────────────────────────

  @doc """
  A server creates an unnamed table. Restarting creates a new table, leaving retained
  references stale. `create` anchors the finding at :ets.new/2.
  """
  relation unnamed_table_in_server(table: symbol, owner_mod: module_name, create: instr_id)

  rule unnamed_table_in_server(table, owner_mod, create) do
    may_hold_table(name: table, process: owner, mod: owner_mod, site: create)
    runs_as_server(owner)
    not named_site(create)
  end

  @doc "`owner` is a process module's own process (process_root's \"server\")."
  relation runs_as_server(owner: root)

  rule runs_as_server(p) do
    process_root(process: p, mod: mod, kind: "server")
    process_module(mod)
  end

  relation ets_unnamed_in_process(name: symbol, mod: module_name, site: instr_id)
  output ets_unnamed_in_process

  rule ets_unnamed_in_process(name, mod, site), do: unnamed_table_in_server(name, mod, site)

  # Tables that only grow
  #
  # A named table receives inserts outside init and has no known removal. Init-only
  # population is excluded. An unresolved removal in the owner's module is treated as
  # possibly removing this table and suppresses the finding.

  @doc "A named table gains rows outside init/1, and nothing ever removes one."
  relation table_only_grows(table: symbol, create: instr_id)

  rule table_only_grows(table, create) do
    makes_table(create, table)
    named_site(create)
    grows_outside_init(create)
    not loses_rows(create)
  end

  @doc """
  An insert outside initialization adds a row without overwriting its key. Treat
  functions named init, at any arity, as initialization.
  """
  relation grows_outside_init(create: instr_id)

  rule grows_outside_init(create) do
    ets_operation(id: id, func: f, operation: op, kind: "write")
    ets_insert_operation(op)
    touches_made_table(id, create)
    function_def(func: f, name: fname)
    fname != "init"
    not overwrites_row(id)
  end

  @doc """
  Possible row removal: an operation on this table, or an unresolved table operation in
  the creating module. Either suppresses growth warnings.
  """
  relation loses_rows(create: instr_id)

  rule loses_rows(create) do
    ets_operation(id: id, operation: op)
    ets_removal_operation(op)
    touches_made_table(id, create)
  end

  rule loses_rows(create) do
    made_in(create, mod)
    ets_operation(id: id, func: f, operation: op)
    ets_removal_operation(op)
    may_touch_any_table(id)
    function_def(func: f, mod: mod)
  end

  @doc """
  A literal-key insert overwrites a single row when the table is a set with default key
  position. Bags and custom key positions do not establish this bound.
  """
  relation overwrites_row(id: instr_id)

  rule overwrites_row(id) do
    ets_key(id: id, key: {:literal, _})
    touches_made_table(id, t)
    not bag_table(t)
    not keyed_elsewhere(t)
  end

  @doc """
  A keypos other than 1 keys the table on another element than the one
  ets_key read; vernemq's cluster-state table spells the default out.
  """
  relation keyed_elsewhere(table: instr_id)

  rule keyed_elsewhere(t) do
    ets_option(t, "keypos", p)
    p != "1"
  end

  relation bag_table(table: instr_id)

  rule bag_table(t), do: ets_option(t, "type", "bag")
  rule bag_table(t), do: ets_option(t, "type", "duplicate_bag")

  relation ets_write_only_table(name: symbol, mod: module_name, site: instr_id)
  output ets_write_only_table

  rule ets_write_only_table(name, mod, site) do
    table_only_grows(name, site)
    made_in(site, mod)
  end

  # Reads outside the owner
  #
  # A reader that outlives a table's owner may access it between owner exit and
  # recreation, raising ArgumentError. Heirs preserve the table; covering rescues handle
  # the missing-table error.
  # Exclude the owner, processes ended with it by supervision, and owners whose lifetime
  # is the application's. Readers outside visible process roots may outlive the owner.
  # See docs/analyses/ets.md#reads-during-an-owners-restart.

  @doc """
  A reader outlives the table's owner. After the owner exits, reads raise ArgumentError
  until restart recreates the table.
  """
  relation read_while_owner_restarts(
             reader: func_id,
             read: instr_id,
             create: instr_id,
             owner: root,
             owner_mod: module_name
           )

  rule read_while_owner_restarts(
         reader: reader,
         read: read,
         create: create,
         owner: owner,
         owner_mod: owner_mod
       ) do
    reads_held_table(
      read: read,
      reader: reader,
      create: create,
      owner: owner,
      owner_mod: owner_mod
    )

    not has_heir(create)
    reader_outlives(reader, owner, owner_mod)
    not handles_missing_table(read, reader)
  end

  @doc """
  A read of a table held by owner, matched by allocation identity or by the
  computed-name fallback for unresolved reads in the owner's module.
  """
  relation reads_held_table(
             read: instr_id,
             reader: func_id,
             create: instr_id,
             owner: root,
             owner_mod: module_name
           )

  # Use may_hold_table to identify the owning process, including named tables allocated
  # by helpers called on its stack.
  rule reads_held_table(
         read: read,
         reader: reader,
         create: create,
         owner: owner,
         owner_mod: owner_mod
       ) do
    may_hold_table(process: owner, mod: owner_mod, site: create)
    reads_made_table(read, reader, create)
  end

  # For computed-name tables, check only the owner's API: the reader must outlive the
  # owner and the missing-table error must escape.
  rule reads_held_table(
         read: read,
         reader: reader,
         create: create,
         owner: owner,
         owner_mod: owner_mod
       ) do
    computed_read(process: owner, owner: owner_mod, reader: reader, site: read, id: create)
  end

  @doc """
  The read handles a missing table through rescue or a presence guard. Computed table
  names receive no extracted presence guard.
  """
  relation handles_missing_table(read: instr_id, reader: func_id)

  rule handles_missing_table(read, reader), do: read_rescued(read, reader)

  rule handles_missing_table(read, reader) do
    read_when_present(read)
    table_read(site: read, reader: reader)
  end

  relation ets_read_outside_owner(
             name: symbol,
             owner: module_name,
             reader: func_id,
             site: instr_id,
             created: instr_id
           )

  output ets_read_outside_owner

  rule ets_read_outside_owner(
         name: name,
         owner: owner_mod,
         reader: reader,
         site: read,
         created: create
       ) do
    read_while_owner_restarts(reader: reader, read: read, create: create, owner_mod: owner_mod)
    read_names(read: read, reader: reader, create: create, name: name)
  end

  @doc """
  Display the name used by the read, falling back to the creation name or "dynamic"
  when computed.
  """
  relation read_names(read: instr_id, reader: func_id, create: instr_id, name: symbol)

  rule read_names(read: read, reader: reader, create: create, name: name) do
    read_while_owner_restarts(reader: reader, read: read, create: create)
    table_read(site: read, reader: reader, table: {:named, name})
    table_made_at({:named, name}, create)
  end

  rule read_names(read: read, reader: reader, create: create, name: name) do
    read_while_owner_restarts(reader: reader, read: read, create: create)
    not reads_named_table(read, reader, create)
    ets_new(id: create, name: name)
  end

  relation reads_named_table(read: instr_id, reader: func_id, create: instr_id)

  rule reads_named_table(read, reader, create) do
    table_read(site: read, reader: reader, table: {:named, name})
    table_made_at({:named, name}, create)
  end

  @doc """
  Reads that raise when a table is missing. Exclude :ets.info/1,2, which return
  :undefined; see ets_answers_missing_table. `Argus.Rules.Analyses.Races` separately handles
  missing rows.
  """
  relation raises_if_table_missing(site: instr_id)

  rule raises_if_table_missing(site) do
    ets_operation(id: site, operation: op, kind: "read")
    not ets_answers_missing_table(op)
  end

  @doc """
  The missing-table ArgumentError is caught at the read, along every path through
  helpers, or at every call to the reader (`Escape`). Closures require coverage of
  every call receiving them. Unrelated rescues do not qualify.
  """
  relation read_rescued(site: instr_id, func: func_id), inline: true

  rule read_rescued(site, reader), do: table_miss.rescued(site, reader, "badarg")

  instance table_miss = Escape

  rule table_miss.asked(site: site, site_func: g, func: reader, raise: "badarg") do
    table_read(site: site, reader: reader)
    ets_operation(id: site, func: g)
  end

  rule table_miss.asked(site: site, site_func: reader, func: reader, raise: "badarg") do
    computed_read(reader: reader, site: site)
  end

  rule table_miss.asked(site: create, site_func: f, func: start, raise: "badarg") do
    makes_on_its_stack(start, create)
    ets_new(id: create, func: f)
  end

  @doc """
  Every path to the read confirms table presence or creates the table
  (`ets_read_when_present`). A lookup in another clause or unchecked result does not
  qualify. This leaves a check/read race window; reader-created tables still receive
  ownership checks.
  """
  relation read_when_present(site: instr_id), inline: true

  rule read_when_present(site), do: ets_read_when_present(read: site)

  @doc """
  A read that raises if its identified table disappears. Attribute parameter-based
  reads to the caller supplying a literal name, while retaining the actual read site.
  """
  relation table_read(site: instr_id, reader: func_id, table: table_ident)

  rule table_read(site: site, reader: reader, table: t) do
    ets_operation(id: site, func: reader, kind: "read")
    raises_if_table_missing(site)
    not ets_operation_param(id: site)
    ets_table(site, t)
  end

  # A table read in a helper whose table parameter receives a literal name, through any
  # chain of callers forwarding it (the values stage's param_origin). The caller spelling
  # the name is the reader; the lookup remains the site. Literal names resolve only to
  # named tables.
  rule table_read(site: site, reader: caller, table: {:named, name}) do
    ets_operation(id: site, func: reader, table_ref: "dynamic", kind: "read")
    raises_if_table_missing(site)
    table_param(site, p)
    param_origin(func: reader, pos: p, caller: caller, value: name)
  end

  @doc "The parameter an operation's table is, spelled as the values stage spells it."
  relation table_param(site: instr_id, pos: symbol)

  rule table_param(site, p) do
    ets_operation_param(site, n)
    p = to_string(n)
  end

  @doc "`reader` reads, at `read`, the table the :ets.new/2 at `create` makes."
  relation reads_made_table(read: instr_id, reader: func_id, create: instr_id)

  rule reads_made_table(read, reader, create) do
    table_read(site: read, reader: reader, table: t)
    table_made_at(t, create)
  end

  @doc """
  A reader process can continue after owner process `p` exits. Excludes the owner,
  processes ended with it, and application-lifetime owners. External entry points still
  count even when an internal process also reaches the reader; unassigned readers are
  treated as external.
  """
  relation reader_outlives(reader: func_id, process: root, owner: module_name)

  rule reader_outlives(reader, p, owner) do
    read_owner(p, owner, reader)
    not application_lifetime(p)
    owner_reaches(q, qm, reader)
    q != p
    not ended_with(process: p, owner: owner, q: q, qm: qm)
  end

  rule reader_outlives(reader, p, owner) do
    read_owner(p, owner, reader)
    not application_lifetime(p)
    reader_called_from_outside(reader)
  end

  rule reader_outlives(reader, p, owner) do
    read_owner(p, owner, reader)
    not application_lifetime(p)
    not runs_somewhere(reader)
  end

  relation read_owner(process: root, owner: module_name, reader: func_id)

  rule read_owner(p, owner, reader) do
    may_hold_table(process: p, mod: owner, site: create)
    reads_made_table(reader: reader, create: create)
  end

  rule read_owner(p, owner, reader), do: computed_read(process: p, owner: owner, reader: reader)

  relation runs_somewhere(func: func_id)

  rule runs_somewhere(f) do
    read_owner(reader: f)
    owner_reaches(func: f)
  end

  @doc """
  A reader reachable on an external caller's stack from a library-facing export, or an
  unused client API of the owner's module. Process-root functions are excluded. Such
  callers may not appear among the analyzed process roots.
  """
  relation reader_called_from_outside(func: func_id)

  rule reader_called_from_outside(f) do
    read_owner(reader: f)
    library_face(e)
    not process_root(root: e)
    ets_reach.reaches(e, f)
  end

  rule reader_called_from_outside(f) do
    read_owner(owner: owner, reader: f)
    api_export(e)
    function_def(func: e, mod: owner)
    not process_root(root: e)
    ets_reach.reaches(e, f)
    not owner_reaches(func: e)
  end

  @doc """
  The reader ends with the owner through supervision or a spawn_link chain. Assumption:
  linked spawned processes do not trap exits; treating them as ending suppresses
  findings.
  """
  relation ended_with(process: root, owner: module_name, q: root, qm: module_name)

  rule ended_with(process: p, owner: owner, q: q, qm: qm) do
    read_owner(p, owner, reader)
    process_root(process: p, mod: owner, kind: "server")
    owner_reaches(q, qm, reader)
    process_root(process: q, mod: qm, kind: "server")
    ends_with(owner, qm)
  end

  rule ended_with(process: p, owner: owner, q: q, qm: qm) do
    read_owner(p, owner, reader)
    owner_reaches(q, qm, reader)
    linked_by(q, r)
    ends_by(p, owner, r)
  end

  @doc """
  The process `q` (process_root's "spawn <function it runs>") is
  spawned linked by a function the process `r` runs.
  """
  relation linked_by(q: root, starter: root)

  rule linked_by({:spawned, g}, r) do
    process_start(id: id, func: s, kind: "spawn", runs: {:runs_function, g})
    spawn_call(id: id, caller: s, variant: "spawn_link")
    owner_reaches(process: r, func: s)
  end

  @doc "`r` is the owner's process p, or a process that ends with it."
  relation ends_by(process: root, owner: module_name, r: root)

  rule ends_by(p, owner, p), do: read_owner(process: p, owner: owner)

  rule ends_by(p, owner, r) do
    read_owner(process: p, owner: owner)
    process_root(process: p, mod: owner, kind: "server")
    process_root(process: r, mod: rm, kind: "server")
    ends_with(owner, rm)
  end

  @doc """
  An application process or its uniquely started root supervisor. Its exit ends the
  application, so there is no in-application restart window. Workers, shared
  supervisors, sidecar keepers, and child-owned tables have separate lifetimes.
  """
  relation application_lifetime(process: root)

  rule application_lifetime(p), do: process_root(process: p, kind: "app")

  rule application_lifetime(p) do
    process_root(process: p, mod: m, kind: "server")
    application_root(m)
  end

  @doc """
  Tables with computed names

  Use known allocation/read links where available. Otherwise, an unresolved read in the
  owner's module may refer to its computed-name table. Reads known to target another
  visible allocation are excluded.
  """
  relation computed_read(
             process: root,
             owner: module_name,
             reader: func_id,
             site: instr_id,
             id: instr_id
           )

  rule computed_read(process: p, owner: owner, reader: reader, site: site, id: id) do
    computed_name_held(p, owner, id)
    reads_made_table(site, reader, id)
  end

  rule computed_read(process: p, owner: owner, reader: reader, site: site, id: id) do
    computed_name_held(p, owner, id)
    ets_operation(id: site, func: reader, table_ref: "dynamic", kind: "read")
    raises_if_table_missing(site)
    not reads_table_made_in_view(site)
    function_def(func: reader, mod: owner)
  end

  @doc """
  A visible allocation identifies the accessed table, avoiding fallback to an unknown
  runtime name.
  """
  relation reads_table_made_in_view(site: instr_id)

  rule reads_table_made_in_view(site) do
    ets_operation(id: site, table_ref: "dynamic", kind: "read")
    ets_table(site, t)
    table_made_at(table: t)
  end

  @doc """
  The owner's server makes the table at `id` under a computed name, and
  no heir takes it over.
  """
  relation computed_name_held(process: root, owner: module_name, id: instr_id)

  rule computed_name_held(p, owner, id) do
    ets_new(id, creator, "dynamic")
    function_def(func: creator, mod: owner)
    process_root(process: p, mod: owner, kind: "server")
    owner_reaches(p, owner, creator)
    not has_heir(id)
  end

  # Named tables created by start functions
  #
  # start_link runs in the starter's process, often the supervisor. A named table created
  # there can survive the server and collide with its next start. Follow only the start
  # function's own stack; exclude tables also created by the server's callbacks.
  # Suppress when creation requires an absent name, ArgumentError is caught, the table
  # may be given away, the table is unnamed, or the child is temporary. Library starts
  # still count when their supervisors are outside the analyzed program.

  @doc """
  A start function creates a named table in its caller's process. The table survives
  the server, so restarting fails when :ets.new/2 reuses its name.
  """
  relation table_made_in_start(mod: module_name, start: func_id, create: instr_id)

  rule table_made_in_start(mod, start, create) do
    starts_server(start, mod)
    makes_on_its_stack(start, create)
    named_site(create)
    not made_by_server(create, mod)
    not made_only_when_free(create, start)
    not given_away(create, start)
    not rescued_when_taken(create, start)
  end

  relation starts_server_api(mod: module_name, func: symbol)

  facts starts_server_api: [
          {"GenServer", "start_link"},
          {"GenServer", "start"},
          {":gen_server", "start_link"},
          {":gen_server", "start"},
          {":gen_statem", "start_link"},
          {":gen_statem", "start"},
          {"GenStateMachine", "start_link"},
          {"GenStage", "start_link"},
          {"Agent", "start_link"},
          {"Supervisor", "start_link"},
          {":supervisor", "start_link"}
        ]

  @doc """
  `start` is mod's `start_link`, and starts a server itself (a call to
  one of the APIs above).
  """
  relation starts_server(start: func_id, mod: module_name)

  rule starts_server(s, m) do
    function_def(func: s, mod: m, name: "start_link", exported: 1)
    process_behaviour_module(m)
    remote_call(caller: s, mod: api, func: op)
    starts_server_api(api, op)
    not child_spec_restart(m, "temporary")
  end

  instance start_side = Backward[target: func_id], edge: own_stack_edge

  rule start_side.seed(f, f) do
    ets_new(id: n, func: f)
    ets_option(n, "named_table", "true")
  end

  @doc """
  The :ets.new/2 at `create` runs on start's own stack: in the start
  function, or a function it calls in the same process.
  """
  relation makes_on_its_stack(start: func_id, create: instr_id)

  rule makes_on_its_stack(start, create) do
    starts_server(start: start)
    start_side.reaches(start, f)
    ets_new(id: create, func: f)
  end

  @doc "The module's own process makes it: init/1 or a callback reaches it."
  relation made_by_server(site: instr_id, mod: module_name)

  rule made_by_server(n, m) do
    ets_new(id: n, func: f)
    process_entry(m, c)
    start_side.reaches(c, f)
  end

  @doc """
  Creation is guarded by :ets.whereis/1 or :ets.info/1,2 returning :undefined, in
  either the creator or start function.
  """
  relation made_only_when_free(create: instr_id, start: func_id)

  rule made_only_when_free(create, start) do
    makes_on_its_stack(start, create)
    ets_new(create, f, name)
    ets_made_when_absent(func: f, name: name)
  end

  rule made_only_when_free(create, start) do
    makes_on_its_stack(start, create)
    ets_new(id: create, name: name)
    ets_made_when_absent(func: start, name: name)
  end

  @doc """
  The creator or start function gives this table, or a possible alias, away. Its owner
  is then no longer the caller.
  """
  relation given_away(create: instr_id, start: func_id)

  rule given_away(create, start) do
    makes_on_its_stack(start, create)
    ets_new(id: create, func: f)
    gives_table_away(f, create) or gives_some_table_away(f)
  end

  rule given_away(create, start) do
    makes_on_its_stack(start, create)
    gives_table_away(start, create) or gives_some_table_away(start)
  end

  @doc "`func` gives away the table made at `create`."
  relation gives_table_away(func: func_id, create: instr_id)

  rule gives_table_away(f, create) do
    ets_operation(id: id, func: f, operation: "give_away")
    touches_made_table(id, create)
  end

  @doc "`func` gives away a table no view names: it may be any."
  relation gives_some_table_away(func: func_id)

  rule gives_some_table_away(f) do
    ets_operation(id: id, func: f, operation: "give_away")
    may_touch_any_table(id)
  end

  @doc """
  The start function cannot leak the table-name collision ArgumentError because every
  path to creation, or every caller of the start, has a matching handler (`Escape`).
  """
  relation rescued_when_taken(create: instr_id, start: func_id)

  rule rescued_when_taken(create, start), do: table_miss.rescued(create, start, "badarg")

  relation ets_created_in_start(name: symbol, mod: module_name, site: instr_id, start: func_id)
  output ets_created_in_start

  rule ets_created_in_start(name: name, mod: mod, site: site, start: start) do
    table_made_in_start(mod, start, site)
    ets_new(id: site, name: name)
  end
end
