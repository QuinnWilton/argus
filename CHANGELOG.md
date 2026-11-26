# Changelog

Notable changes and upgrade notes for Argus. Entries describe the release in
which a change appeared; older names and APIs may have changed since then.

## Unreleased

- **A helper that only forwards is read where it is called.** A private
  function whose whole body places its arguments and constants and makes
  one tail call of another module's function (`defp ask(server, request),
  do: GenServer.call(server, request, 5_000)`) is presented to every
  extractor and rule as the compiler would leave it inlined
  (`Argus.Pipeline.Forwarders`): its callers hold the call, and the
  helper is no function of the program. A finding that stood at such a
  helper stands at each caller, at the caller's line, and what turned on
  the call's place (under a `try`, before the acknowledgement, in
  `init/1`, beside the monitor of its answer) is decided there. The
  bytecode facts of a module with such a helper are of the module as
  presented: the helper has no rows, and its callers' instructions are
  numbered with the call in place.

- **Three readings that the above exposed, mended.** TLS options are read
  through the copies between the list and the call, not only where the
  literal is moved into the call's own register, so `:ssl.connect(host,
  443, [])` and a list placed by another argument's shuffle are read. A
  shared store or key named by the same pure call of one value and
  constants at two sites (`Keyword.get(opts, :name, :cache)`) is one
  store. A fun handed both to `Task.start/1` and to a call that may run
  it is no longer taken to run only elsewhere.

- **A rule a comparison of constants makes impossible is still held to
  bind its variables (`H0614`).** `out(x, y) :- e(x, _), 1 = 2.` was
  accepted, since FlowLog drops such a rule unread, and the reference
  engine refused it. The checker now refuses it, under a code of its
  own.

- **A program refused for an error `of:` leaves out says so (`H1403`).**
  `Herbrand.check(program, of: app)` and `Herbrand.Check.diagnostics/2`
  answered the diagnostics at one application's rule modules, and for a
  program whose only errors were at a dependency's modules that was
  `{:error, []}`, or no error at all. The answer now ends with one
  diagnostic that names the modules the errors are at.

- **A private relation's name is its module's own.** `relation
  name(...), private: true` refused a reader in another module and still
  took the name in every program that included the module, so a package
  could not declare a relation named like one argus keeps private
  (`H0301`). In a linked program a private relation is now named with
  its module (`Herbrand.Link.private_name/2`,
  `argus_rules_clientlib_calls.site_clause`; with two underscores in the
  FlowLog text), and a module that includes it may declare a relation
  of the name, private or not. Nothing a rule writes changes. What does:
  the lowered text of every program that holds a private relation (in
  names only; every engine compiled for one is built again, and every
  solve runs once), the name such a relation has in a solve's answer
  and in its output file where its own module outputs it, and in `mix
  argus.debug`, which still takes the bare name. `H0301`'s help says
  which declaration to change, and the project check of a name two
  modules declare (`H1401`) leaves private relations out.

- **`mix herbrand.nominal` reports the project's own columns, and two
  faults of its inference are mended.** A project whose programs
  include a dependency's rule modules was shown that dependency's
  candidates; the report is now of the columns its own sources declare
  (`Herbrand.Nominal.of/2`). The inference took a demanded relation and
  the relation of its keys, which are declared at one line, for one
  set of columns, and proposed a sealed type for a column a rule writes
  a string into: both proposed typings that were wrong, and neither is
  proposed now.

- **The relation of a demand's keys takes the key columns' types, and
  `H0503` says so where an asker meets it.** `r_asked` is declared by
  `demand:` with each key column's type, a nominal type among them. A
  rule that asks with a value it holds as the parent type is refused
  as any rule that derives a narrower type is, and casts: `rule
  r_asked(as(x, instr_id)), do: ...`. The diagnostic now says whose
  keys the relation holds; `Herbrand.Rules`, "Demand", has the rule.

- **`H1007` no longer warns of a count that ranges over the key, and
  its help for a count is one that changes no answer.** A demanded
  relation counted at a key the rule brings is still warned of where
  the rule does not say the key is asked for; the help now puts the
  literal inside the count (`count(r(k, _) and r_asked(k))`), which
  counts the same rows, where "beside it" could be followed into a
  rule that counts something else. A count whose key variable stands
  nowhere else in the rule, or whose key is `_`, counts the rows there
  are and is not warned of. The messages say "does not say is asked
  for": reading `r_asked(k)` asks for nothing.

- **`argus_beam` exports the formatter's list of Herbrand's statement
  macros.** A project that writes rules takes them with `import_deps:
  [:argus_beam]` in its `.formatter.exs`, where it had to copy
  `locals_without_parens` by hand.

- **Breaking for callers of `Herbrand.Check.check/2`: it is
  `Herbrand.check/2`.** The checker's function answered a list of
  diagnostics and then, under the same name, `{:ok, elaborated} |
  {:error, diagnostics}`, so a caller written for the list failed where
  it ran, on a tuple it enumerated. There is one `check/2` now, the
  facade's, which takes a rule module, a program module, a linked
  program or a program built as data. The checker's own entry is
  `Herbrand.Check.elaborate/2`, and the list is
  `Herbrand.Check.diagnostics/2`, as before.

- **A facts directory says the format its ids are written in, and one
  written another way is refused.** A fact file holds a function or
  any other union value as its id, and a directory written before ids
  were 128 bits holds numbers no program at this version computes: a
  solve over it joined nothing on a value and answered fewer rows
  without a word. Whatever writes a facts directory now writes
  `facts.format` beside the relations (`Argus.Pipeline.run/3`,
  `write_facts/2`, `mix argus.flowlog facts`, the directories of
  `Argus.Run` and of a debug bundle), and a program that reads a value
  from its inputs is solved only over a directory that says this
  version's format: `{:error, {:facts_format, dir, found}}` otherwise,
  from `Argus.FlowLog.run/3`, `solve/3` over `{:facts, dir}`, the bench
  and `mix argus.debug`, with a description that says to extract the
  facts again. A directory written by hand with ids from
  `Argus.Values.encode/2` is marked with `Argus.Facts.Format.mark/1`.
  A sidecar written by another version is
  `{:unreadable_values, path, {:format, found}}`, where it was
  `:malformed`, and its description says to write the program again.

- **A module added beside a program builds no analysis's findings
  again.** Since functions and instructions became values and opaque
  IDs, a session that kept the graph (an editor on `Argus.Graph`, a
  project's manifest) built every analysis's findings again whenever a
  module, or a function, was added or removed anywhere, though no
  solve answered another row. Two things of the whole program stood in
  what `findings` reads. A solve's value held each constructor's
  relation whole, a row for every function of the program among them
  (`func_id__mfa.csv`); it now holds the rows its outputs name
  (`Argus.Graph.Named`), which are the rows that read them back. And
  the lookup the findings are anchored by read every module's fence;
  it now asks the graph for each instruction (`site({program, id})`),
  whose answer moves only when the instruction does. The solves
  themselves still run when a module is added: each reads the
  functions' given rows, which hold the new module's. No finding
  moves.

- **A part of a raw fact map is taken with `Argus.Facts.project/3`.**
  A raw map (`Argus.Pipeline.extract/2`) holds a function, and every
  other value, as an id whose row is in the type's given relations
  (`func_id__mfa__given`), so a map cut down with `Map.take/2` no
  longer decoded: `Argus.Facts.decode/2` raised "the id ... has no
  given row". `project/3` keeps the given relations the part's values
  are read from (`Argus.Facts.given/2` names them), and works on a
  decoded map too, where it is `Map.take/2` with them; decoding a part
  and taking a part of the decoded whole are the same rows. A raw map
  cut down any other way is refused where a row of it holds an id, by
  an error that names the given relation it lacks and says so:

  ```elixir
  # before (0.25): raised at the tip
  raw |> Map.take(relations) |> Argus.Facts.decode()

  # after
  raw |> Argus.Facts.project(relations) |> Argus.Facts.decode()
  # or: raw |> Argus.Facts.decode() |> Map.take(relations)
  ```

- **Breaking for callers of `Argus.Graph.Relations.rows/3`: a row holds
  values, never ids.** It answered the facts' own text, in which a
  function's column (and any column of a union type) is the value's
  id, a number that means nothing without the type's given relations.
  It now answers what `Argus.Graph.Findings.results/3` answers of an
  analysis's rows: each column in order, text as it is, and a valued
  column the value, a function as its ID (`"Mod:name/arity"`), read
  from the given relations through the graph. A given relation's row
  is the value and then its fields. The facts' own rows, ids and all,
  are `Argus.Graph.Relations.raw_rows/3`, for what hands them on
  unread (the priors' questions) and for a test of the ids.

- **Breaking for readers of labels: a label is the function's own, and
  `Argus.Transcript.Function.file_label/2` reads it back as the BEAM
  file's.** Since extraction reads a module through its transcript
  (`Argus.Transcript`), every label argus writes is numbered inside
  its function, from 1 in the order the function defines its labels:
  the `label` columns of `label_at`, `jump`, `branch`, `select_branch`
  and `function_entry`, and `Argus.Cfg.Block.label`. Before, they were
  the labels the compiler numbers through the whole module, the `N` of
  the `{:label, N}` and `{:f, N}` a disassembly of the file prints.
  The function's own numbering is what lets a function's facts stand
  when another function of its module is edited, so it stays; nothing
  said it had changed, and a reader that joined a block's label to the
  file's disassembly found nothing. The way back is kept on the
  transcript: a function's `labels` gives the file's label of each of
  its own, and `file_label/2` reads one.

  ```elixir
  {:ok, disassembly} = BeamSpy.BeamFile.disassemble(beam)
  transcript = Argus.Transcript.new(disassembly)
  function = Argus.Transcript.function(transcript, :run, 1)
  Argus.Transcript.Function.file_label(function, block.label)
  ```

- `Argus.Cfg.Function.region/2` is back: the block and every block it
  dominates, in block order. 0.22 removed it as a function nothing in
  argus calls; gloss attributes source constructs by it, and lowdown,
  planchette and encore through gloss.

- `Argus.FlowLog.solve/3`, `write/3` and `identity/2` refuse an option
  they do not take, with an `ArgumentError` that names it and the ones
  there are. An option nobody read was accepted in silence, so a
  caller that went on passing one that had been removed (`confirm:`)
  kept tests that passed for no reason.

- **A value's id is 128 bits, and nothing looks for two values under
  one.** A union value, a list and a function are held by an engine as
  an id computed from their contents. The id was 64 bits of a SHA-256,
  and because two values could share one, every program and the host
  held values apart: a salt and an id width to lower a program with
  (`values: [salt:, bits:]`), `given: :checked`, relations of the terms
  a rule only compares, a `herbrand__collision` output, a check of a
  facts directory's and a session's given rows before a solve
  (`Argus.FlowLog.Values.check_dir/2`, the graph's `values_checked`),
  the answers `{:collision, type}` and `{:provisional, stop}`, and the
  errors `{:value_collision, ...}` and `{:value_ids, ...}`. An id is now
  the first 128 bits of the same digest, in an engine column of a type
  of its own (`id128`) that the engine interns, so a row holds an id in
  one 32-bit slot as it holds a symbol. Two values are taken never to
  share an id (`docs/herbrand/semantics.md`, "Identity", states the
  chances: about 1.5 × 10⁻²⁵ over ten million values of one
  constructor), and all of the above is gone:
  - `Herbrand.Pass.lower/2`, `Herbrand.FlowLog.prepare/1` and
    `Argus.Rules.tree/0` take no options for values, and
    `Argus.Pipeline`'s `values:`, `Argus.Graph.set_value_ids/2` and the
    `value_ids` input are removed. There is one way to compute an id.
  - `Herbrand.FlowLog.answer/2` answers rows, a limit, a bound or an
    error, and reads nothing an engine wrote as a limit stopped it
    (`stop_files/1` is gone; `solved` is `{:stopped, exceeded}`).
    `Herbrand.Values.decode/2`, `refused/2` and `encode/2` answer no
    collision, `collided/1` is gone, and `handed/2` refuses only a
    constructor declared otherwise.
  - `Herbrand.Reference.solve/3` takes no `:stopped` option and answers
    no `{:stopped, exceeded, published}`: it existed so that the reading
    of an engine's stop could be held to a definition, and nothing reads
    a stop now. A limit reached is `{:limit, exceeded}`.
  - A lowered program reads a constructor's given rows only where it
    needs the rows (a rule takes a value apart, an output may hold one,
    or the type's values are counted), which is what `given: :checked`
    did. A type with a `bound:` that a program is only given values of
    is still counted where the values are given (`uncounted`).
  - FlowLog (the fork argus pins) has the type `id128` and the
    built-ins `hash128`, `id_with` and `id_low`; Herbrand's dialect and
    reference engine have them too. The engine protocol is 3.
  - Every fact file, pack and stored solve that holds an id is
    respelled (a function's column is a 128-bit number in decimal), and
    stores are keyed anew.

- **Fact columns that hold one of a few words say which.** A column
  whose values an extractor chooses among literals of its own code
  (`arg_term.kind`, `catch_class.class`, `call_result.fate`,
  `callback_tag.callback`, `spawn_call.variant` and others) is declared
  `{:one_of, type}` of a closed type (`Argus.Schema.closed/0`,
  `Argus.Schema.Types.closed/0`), and to the rules is of `type name ::
  one_of(...)` (`Argus.Rules.Types`). A rule that compares such a column
  with a word its type does not list no longer compiles (`H0505`), and
  the derived columns the words reach are declared with the type. An
  extractor that hands a row another word fails where the row is handed
  (`Argus.Values.encode/3`), naming the relation, the column and the
  word. A package's rule that joins such a column against a column of
  another closed type of its own is refused (`H0501`): compare with the
  words, or declare the column with argus's type. Rows are text as
  before, and no finding moves. `creating_operation.api` and
  `name_release.api` share one type, `name_api`; the rules' own
  `server_handler` is the schema's.

- `unreachable_state` takes a state with no way in for a possible
  first state, where `init/1` computes the first, also in a machine
  whose transitions all go through a helper handed its target: such a
  state was reported though the same machine with one transition
  spelled in place was not.
- `terminal_without_stop` reads a state function's bare `:stop` as the
  machine stopped: a state whose way out is `def closed(:cast, :quit,
  _data), do: :stop` was reported as one that never stops, where
  `{:stop, :normal, data}` was not.
- `supervisor_registered_as_worker` and `own_spec_registered_as_worker`
  count a module that is a `DynamicSupervisor` as the supervisor it is:
  a parent's `%{id: ..., start: {Pool, :start_link, [[]]}}` for a `use
  DynamicSupervisor` module was not reported.
- `sibling_dependency` (`cached_pid`) knows a sibling by the name its
  own start registers, where the name is an atom of its own and not
  the module's (`GenServer.start_link(__MODULE__, arg, name: :bus)`),
  and follows the kept pid of a library's process into a helper of the
  handler's module that calls it.
- `Code.eval_string/1,2,3` and `Code.compile_string/1,2` handed a
  literal string are no code execution sink, as `EEx.eval_string` of a
  literal template already was not: text the program spells holds no
  caller's (`literal_code` in `code_execution_api`). Run on each
  element of a collection they are a sink, as before.
- **A store that has lost what a kept manifest names is solved again in
  the run that finds it so.** With a manifest kept and two modules or
  more, a store that was removed, or collected past the period it keeps
  a manifest's roots for, made the next run report no finding at all:
  every analysis degraded with `Roux.Blob.MissingError` (or the
  points-to stage with a missing entry), and only the run after it was
  right. The manifest still held the digest of each stage's outputs, a
  solve read the rows of a constructor a stage wrote by such a digest,
  and found the entry gone. A stage's output is now put back, by solving
  the stage again, wherever it is read by its digest
  (`Argus.Graph.Solve`), and a stage that cannot be solved again is the
  reader's error by name, never a raise.
- `repeated_subscription` holds a subscription behind a test of a state
  field against atoms to the gate's own proof: one whose clause hands
  the state back as it came, so that the gate stays open, is reported
  where it is spelled in the clause, as it was from a closure. A test
  of the state that is no such gate (a membership test, a stored pid
  compared) still excuses the subscription, and a monitor whose
  reference is dropped is excused by any test of the state, as before.
- A timer armed by a helper for the pid it is handed is the server's
  own where every caller of the helper hands `self()`
  (`Argus.Extractor.Handed.self?/2`): `timer_loop_rearmed`,
  `timer_cancel_without_flush` and a timer's unhandled message are
  reported through `defp arm(pid), do: Process.send_after(pid, :tick,
  1_000)` as they are with `self()` spelled in place.
- **Herbrand's surface, before it is first released.** Rule modules written
  against an earlier tip change as follows; `Herbrand.Rules` says each form.
  - An input is one statement: `input name(field: type, ...)`. `relation
    ..., mode: :mutable` and a bare `input name` are refused.
  - A string test takes its text first: `matches?(text, pattern)` and
    `contains?(text, part)`, for `match(pattern, text)` and
    `contains(part, text)`. A float's whole part is `trunc(x)`, for
    `ftoi(x)`.
  - `use Herbrand.Program, complete:` (was `closed:`), `type ..., bound: n`
    (was `limit: n`), `rule ..., derives_input: true` (was
    `extends_input:`).
  - A demanded relation declares the relation of the keys asked of it:
    `relation r(...), demand: [:key]` declares `r_asked(key)`, and a demand
    relation is declared nowhere else. A demanded relation that is read and
    that nothing asks for is an error, and a negation or a count of one at
    a key the rule does not ask for is a warning. A count is read with the
    atoms beside it: `asked(x)` beside `c = count(o(x, _))` asks for the key
    counted at, and is not warned of.
  - A closed type's values are its members: a cast of a value to one, and a
    computed string where one is held, are errors. So are the rows an input
    is given: a string that is no member, in a column of the type or inside
    a record, a union value or a list there, is refused where the rows are
    given, with the input, the column and the string
    (`Herbrand.Reference.solve/3`: `:bad_input`;
    `Herbrand.FlowLog.inputs/2`: `{:error, {:bad_input, message}}`). An
    input's rows were "whatever they are given" before, and a rule read a
    string that was no member as a value of the type.
  - Every diagnostic is in one table, `Herbrand.Diagnostic.Codes`, with
    what to write instead and a program that shows it. The codes are
    renumbered by family, four digits (`H0101`), and several that meant
    more than one mistake are split.
  - `Herbrand.check/2`, `Herbrand.solve/3` and `Herbrand.explain/1` take a
    program from its module's name.
  - A checked program has its instances made. `Herbrand.Check.check/2`
    answers a program with no component in it (`Herbrand.Elaborated`,
    `Herbrand.Program.flat/1`): an instance's relation is a relation
    named `walk.reaches`, and each binding of an instance is the rule it
    stands for. Every pass and both engines read that program, and none
    instantiates one. FlowLog is given no `.comp`: its text names an
    instance's relation `walk__reaches`, as it did wherever a pass had
    to instantiate. So `Herbrand.Pass.Instantiate` and the `:components`
    feature are gone; the features are `:instance_names`
    (`Herbrand.Pass.Names`) and `:bindings`, and
    `Herbrand.Pass.lower/3` refuses a feature it does not know. A
    component's rule is elaborated and lowered in each instance apart,
    so two diagnostics have nothing left to say and are gone: a rule
    that negates a float in one instance and a whole number in another
    (`H0409`), and a component's rule that derives a demanded relation
    of the scope around it (`H1006`), which is read with the guard as
    any rule of the relation is. `Herbrand.Elaborated.declared/1` (read
    the program), `Herbrand.Program.instantiate/2`'s `demand:` option
    (`Herbrand.Pass.Demand.read/1`) and `Herbrand.Program.resolutions/1`
    are gone with them.
  - `Herbrand.Values.souffle/1,4` is `Herbrand.Souffle.print/1,4`: the
    one thing of Soufflé's in the library is in a module of its own.
    Herbrand targets FlowLog and says so (`Herbrand`, "Which engines").
  - An engine's known defects are its test's to say: `use
    Herbrand.Conformance, ..., pins: %{case_name => pin}`. The suite's
    cases carry no engine's pin, and FlowLog's four are with FlowLog's
    conformance tests.
  - `Herbrand.Reference.solve/3` ends a solve whose rule builds a value
    of more parts than `:max_value_size` (100,000 unless given) with
    `:value_size`, where a value that doubles each round ran it out of
    memory.
  - A value held apart from a term with `_` (`whole != {:pair, _, []}`)
    lowers where an equality gives the value a term. The field read out
    of such a value is a term too, and a list or a constructor two
    unions name says no type of its own: the lowering refused the
    program ("nothing says which list type a list is of") though the
    checker had accepted it.
  - A relation can be private to its module: `relation name(...),
    private: true`. A rule, fact, directive or binding of another module
    that names it does not link (`H0110`, `:private_relation`), so the
    relation changes by reading its own module alone. Nothing is
    renamed: a private relation is in every program that includes its
    module, under its own name. argus's rule modules mark the relations
    no other module and no test's program names. `IR.Relation` has the
    field `private`, so rule modules compiled before it are stale.
  - A relation with a preference that a recursion derives is refused
    (`H0805`), whatever decides it. `Herbrand.Pass.Decided`, which read
    such a preference as negations where what set the first tier apart
    lay below the recursion, is gone: it served two relations of
    argus's (`site_clause`, `clause_of`), and each is now the negation
    an author writes, `not clause_at(...)` in the fallback's rule. No
    row of either moved.
  - A component takes type parameters. `type node` in a component is a
    type its instances give, `instance walk = Reach[node: func_id]`, and
    `type node, default: symbol` one an instance may leave out. It
    replaces a component that left a type to the components extending
    it, which is how `Argus.Rules.Clientlib.Reach` said what a walk
    carries: `Backward`, `BackwardToFunction`, `Forward`,
    `ForwardFromFunction`, `ForwardFromStart`, `Bounded`,
    `BoundedFromFunction` and the two `BackwardUnguardedSameProcess`
    components are four, and an instance says the type: `instance holds
    = Backward[target: func_id], edge: holding_edge` for `instance holds
    = BackwardToFunction, edge: holding_edge`. `BackwardWalk`,
    `ForwardWalk`, `BoundedWalk` and `OwnStackBeforeAck` are gone (the
    last is `Backward[target: symbol], edge: before_ack_edge`).
    `extends:` stays for a component that adds members to another. An
    instance that gives a parameter no type, a parameter the component
    does not have, and a parameter outside a component are `H0208` to
    `H0210`.
- `kills_monitored_child` reads a stop from the table of stops: a
  monitored process stopped with `Agent.stop`, `:gen_server.stop`,
  `:gen_statem.stop`, `:proc_lib.stop` or `:supervisor.terminate_child`
  is reported as one stopped with `GenServer.stop` was.
- `effect_in_context` follows a transaction's body through a wrapper: a
  function that hands its own parameter to `transaction/1,2` (or to
  such a wrapper) opens the transaction for the closure its caller
  hands it.
- **A helper handed one term by every caller is read with that term.**
  A parameter of a function the module neither exports nor makes a fun
  of is called only by the module's own code, and where every such call
  hands the same term there, the extractors read the parameter as that
  term (`Argus.Extractor.Handed`): a server started by
  `defp start(module, arg), do: GenServer.start_link(module, arg)` is
  the module its one caller names, and a decode's, a socket's or an
  rpc's options spelled by the caller are the call's, as a TLS
  connect's are. Callers that
  differ, a caller out of view and a term nothing resolves leave the
  parameter unknown, as before. An argument that is such a parameter
  has an `arg_term` row beside its `arg_param` row. Findings appear at
  calls made through such helpers, and a finding that named the caller
  who spells a table's or a server's name now names the helper that
  uses it when every caller spells the same name.
- `compressed_etf_from_input` is no longer reported at the caller of a
  private delegate whose decode is itself reported as unsafe, and a
  decode's delegate is one whichever of its parameters holds the bytes
  (`etf_decode_site` gains the column `bytes`).
- **Herbrand's checker answers an elaborated program, and lowering
  answers once.**
  - `Herbrand.Check.check/2` answers `{:ok, elaborated}` or `{:error,
    diagnostics}`; `Herbrand.Check.diagnostics/2` is the list it used to
    answer. A `Herbrand.Elaborated` is the checked program with what
    follows from its types written out, and is what
    `Herbrand.Pass.lower/3`, `Herbrand.FlowLog.prepare/2` and
    `Herbrand.Reference.solve/3` read, and each takes nothing else: a
    linked or bare program raises `ArgumentError`, which names
    `Herbrand.Check.check/2`. Nothing after the checker checks a
    program for its caller. `Herbrand.Elaborated.unchecked/1` takes a
    program as it is, for a program a pass made and for tests, and
    `Herbrand.Lowered.elaborated/1` is a lowered program as one. The
    reference engine's `check:` option and its error `:unchecked` are
    gone. `Argus.FlowLog.solve/3` and `write/3` check a program they
    are given once, answer `{:error, {:unchecked, errors}}` for one the
    checker refuses, and take a `Herbrand.Elaborated` as checked.
  - `-x` of a float is accepted, and is `0.0 - x`. It was `H016`.
  - `Herbrand.Pass.lower/3` answers a `Herbrand.Lowered`: the program,
    its origins, the boundary, and what each limit of the lowered
    program is of the written one (`Herbrand.Lowered.stop/2`), from one
    run of the passes. `Herbrand.Pass.boundary/3` and
    `Herbrand.Pass.refusal/4` are gone, with
    `Herbrand.FlowLog.Prepared`'s `values`; `prepared.lowered` is the
    `Herbrand.Lowered`. `Herbrand.Program.lower/2` checks the program
    as it declares itself and answers `{:ok, lowered}`.
  - Refused where they were accepted and could not be lowered (`H102`):
    a record written where a head's column holds a union, and a record
    that holds a list compared with a value of another type.

- **Herbrand's reference engine runs a program as written, through no
  pass.** `Herbrand.Reference` no longer reads a program through
  `Herbrand.Pass.Inline` or `Herbrand.Pass.Decided`. An atom of an
  inline relation is read from the definition
  (`Herbrand.Reference.Inline`): a positive atom as its rules' bodies
  with an equality for each column, and a negated predicate as each
  rule holding of the values in no way. A relation with a preference
  inside a recursion is solved in whole rounds, each keeping the rows
  the preference keeps (`prefer.rounds` in the semantics), whatever the
  rules' shape. So "the lowered program answers as the written one"
  holds the two passes to something that is not themselves. A program
  solved unchecked whose preference is not decided below its recursion
  answers `:no_fixpoint` where its rounds do not settle; it was
  `:unstratified`.
  `Herbrand.Program.Manifest.build/1` and `build!/1` build a program's
  manifest; `Herbrand.Program.manifest/1` and `manifest!/1` are those.
  A `Herbrand.Elaborated` carries the program's declarations as the
  checker instantiated them (`Herbrand.Elaborated.declared/1`), so a
  prepare of a checked program does not instantiate the written program
  again. `Herbrand.IR.column_type/1` is the type a column holds under a
  lattice.

- **Fixes from the line-level reviews of what earlier reviews left
  unread.** Each has a fixture pair under `test/fixtures/kinds/`.
  Findings that no longer appear:
  - `unhandled_info` for a timer or a send whose message is an element
    of another call's answer (`{:ok, message} = Keyword.fetch(conf,
    :message)`), which was read as a literal tuple tagged `:call_field`.
  - `unhandled_failure` (rpc, `case`) for taking the pair of
    `:rpc.multicall` apart: it never answers `{:badrpc, _}`.
  - `unbounded_effect_in_init` (`recv`) for a socket read after
    `:proc_lib.init_ack` in the acknowledging function.
  - `timer_loop_rearmed` for a loop whose timer references are kept in a
    map under a computed key.
  - `unhandled_exit_signal` for a server whose `trap_exit` is set in a
    helper that a spawned closure calls: that process traps, not the
    server.
  - a `sink_reachable` fed by "the request" for a verified cookie read
    with `Map.fetch!/2`.

  Findings that now appear:
  - `unhandled_info` where a `:DOWN` is flushed on one of two paths
    only, and where the one receive in the server's own code waits for
    another message (`{:ack, ^ref}` no longer answers for every
    message the server is sent).
  - `dual_restart_authority` where the `:DOWN` clause follows a clause
    for a wider tuple, and `partial_noproc_catch` where the guarded
    call is in an arm that raises.
  - `reply_defect` (`dropped_from`) where one branch after the clause's
    first call returns `{:noreply, state}` without `from` and a sibling
    keeps it.
  - `timer_loop_rearmed` where the reference is stored by a put that
    is a function's last expression, and `timer_cancel` of a timer read
    with `Map.fetch!/2` is the field's.
  - `call_chain` (`budget`) through a task awaited with no bound.
  - `unbounded_effect_in_init` (`connect`) where the module's only
    deferral never connects again.
  - the route of a sink a controller action holds itself, and of a code
    or command sink.
  - races with a task started in a `handle_call/3` clause asked for only
    by `:gen_server.send_request`, `multi_call` or `abcast`
    (`opaque_request_api`).

  Facts: `literal_value` spells the empty list `[]` (it was `nil`, as
  the atom is); `term_size` has no row for a list whose last element is
  unknown; `:ets.foldl/3` and `foldr/3` are operations on their third
  argument and a call that names no table is none; a spawn's arity is
  its argument cells; a put under a key with an unknown part overwrites
  no field. An Erlang module named `tr` is extracted.
  `keyed_read_api` and `propagator_api` name what the bytecode holds
  (`:erlang.is_map_key/2`, `:erlang.map_get/2`,
  `:erlang.insert_element/3`), and `call_instruction` says which calls
  a compiler writes as an instruction: `:maps.put/3` is a map update
  under OTP 28.
  - `mix argus.flowlog facts` refuses a directory that holds more than
    facts; `mix argus.priors` refuses an option it does not have;
    `mix argus.corpus accept` fails where a checkout kept its old
    baseline.
  - `Herbrand.Dl.Printer.print/2` writes a type's members, makers and
    limit, a union and a list.

- **`receive_marker` (schema).** A new relation of the monitor
  extractor: the compiler's receive marker for the reference a call
  answers, `bound` where the function binds the answer to a marker and
  `used` where a receive of the function starts from the mark of it.
  The compiler marks only a reference a receive matches, in the
  function or in the caller it is handed back to, so a monitor taken in
  a one-line helper whose caller waits for its `:DOWN` is now followed
  into that wait (`monitor_leak`, kind `wait`), which it was only where
  the helper's monitor was a tail call, and with the caller's receive
  matching the reference it never is.

- **A solve a limit stops answers the collision that made it.** A run
  of argus's own programs read a stop as the limit it named: an
  analysis whose row budget two values under one id had filled was
  reported as over its budget (or solved again by a smaller program),
  with the chances "Identity" gives. `Argus.FlowLog.run/3` and the
  query graph's solves now read the collisions the engine wrote as it
  stopped (`Argus.FlowLog.Values.halted/4`), and answer
  `{:value_collision, type, ids}` where there is one.
  `Argus.FlowLog.Solve.run/6` takes `:stopped`, the reader of a stop,
  called while the stop's files are there; nothing a stop wrote is kept
  in a store. Where the engine withheld its collisions the stop is the
  limit, as before.

- **A stop is read from the one solve that made it (breaking).** A limit
  an engine stops at in a program that holds values as ids may be the work
  of two values under one id. It was settled by solving the program again
  with its limits gated, a commit for each layer of rows below the limit.
  The engine now writes what it held as it stopped, the collisions among
  it, and `Herbrand.FlowLog.answer/2` reads them from that solve: a row
  there is `{:collision, type}`, and none is the limit or the bound, now
  the definition's (`docs/herbrand/semantics.md`, "Bounds", has the
  argument).
  - `t:Herbrand.FlowLog.solved/0` is `{:ok, files}`, `{:stopped, exceeded,
    published}` or `{:error, reason}`; `published` holds every output's
    standing and the rows of the files `Herbrand.FlowLog.stop_files/1`
    names, which is all a host reads of a stop. `{:limit, exceeded}` is
    no longer a thing an engine did.
  - `Herbrand.FlowLog.Gate`, `confirm/3` and `provisional?/2` are gone,
    with the checker's refusal of the names a gate made (`...__allowed`,
    `...__wanted`, `...__held`) and `Argus.FlowLog.solve/3`'s `:confirm`.
  - `{:provisional, stop}` stays, for one case: the engine withheld its
    output of collisions, which it does where a rule that builds a value
    negates or counts a relation the stop cut short. Nothing then says
    whose the stop is, and it is not answered as the definition's.
  - `Herbrand.Reference.solve/3` takes `stopped: :published` and answers
    a stop as such an engine does (`{:stopped, exceeded, published}`,
    each relation with its standing), so code that reads an engine's stop
    is held to it with no engine.
  - `Herbrand.Pass.lower/3` refuses a lowering that derives the
    collisions inside a recursion: a recursion that begins after a stop
    holds its first round only.

- **An engine a `.limitsize` stops writes what it had derived.** The
  FlowLog fork (pinned at `e5276f7`) ends a commit past a limit by
  cutting every loop at a round and deriving the rest of the program
  once from what the loops held, where it stopped stepping and wrote
  nothing. `Argus.FlowLog.Engine.commit/6` answers `{:stopped, stop}`:
  the relation, the output files written and each output's standing
  (`:whole`, `:prefix`, `:bound`, or `:withheld`, which is not written).
  A limit is tested against the rows a relation holds at a round, so
  both engines report the same count, and the generic engine counts with
  the fork's own `Limits`. The engine protocol is 2; the toolchain and
  every engine are built again.

- **A monitor released in a helper beside the one that stops the
  process is released.** `kills_monitored_child` looked for the
  `Process.demonitor` in the function that stops the process, in its
  callers and in what it calls. A clause that calls one helper to stop
  the process and another to release the monitor was reported; the
  release in a function the stop's caller calls in the same clause now
  counts.

- **`GenServer.stop/2` and a monitor taken with options are calls whose
  failure is their peer's.** `boundary_call_api` listed
  `GenServer.stop/1,3` and `:erlang.monitor/2` (what
  `Process.monitor/1` compiles to) and not `GenServer.stop/2` or
  `:erlang.monitor/3` (`Process.monitor/2`), so a guard around one of
  those was read as swallowing the caller's own failure.

- **A dropped result is reported at every arity of the calls whose
  result is to be checked.** `checked_result_api` listed
  `Agent.start/1,2` and `Agent.start_link/1,2` and not the module and
  function forms (`/3`, `/4`), `GenServer.stop/1,3` and not `/2`,
  `File.open/1,2` and not `/3`, `File.read/1` and `:file.read_file/1`
  and not the arities that take options, `:file.write_file/2` and not
  `/3`, and `:gen_tcp.connect/3,4` and not the socket address form
  (`/2`). A result dropped at one of those was not reported
  (`unchecked_result`), by how the call was spelled.

- **A port closed by `Port.close/1` counts as released.** The table of
  releasing calls (`release_api`) listed `Port.close/1`, which Elixir
  compiles to `:erlang.port_close/1`, and not that call, so no compiled
  module ever matched the row: a cleanup that only closes a port was
  read as code that can raise. Both are listed now.

- **Why an analysis did not run is said in words.**
  `Argus.FlowLog.describe_error/1`, which every report's degradation
  notice goes through, fell back to `inspect/1` for the errors a
  package's author meets first: an input nobody writes
  (`Argus.MissingRelationError`, shown as a struct), a stage of the
  session's own that failed, a program that cannot be written, an
  output the solve did not write, an analysis that raised. Each reason
  the code on a solve's path answers now has a description, and the
  suite fails on one that has none.

- **A package's analysis whose program cannot be written degrades
  alone in `Argus.run_analyses/2` too.** The call answered `{:error,
  {:rules_not_written, module, reason}}` for the whole selection,
  where a project's run (`mix argus`, the `:argus` compiler) reported
  that analysis as degraded and the others as usual. The library call
  now does the same: the analysis is in the result's `degraded` with
  the reason, and every other analysis runs and reports.

- **`Argus.run_analyses/2` says when a stage did not run in full.** Its
  result has `notices` (`t:Argus.Findings.notice/0`): the points-to
  stage ran selective or field-insensitive, with the objects it
  resolved so, or the values stage ran knowing no value. A library
  caller learned of it only from a logged warning, where a project's
  run reported it (`Argus.Driver.Result`). Both ask the graph the same
  way (`Argus.Graph.stage_notices/3`), of the stages the analyses that
  reported read: a project's run no longer reports a stage that a run
  before solved and this one's analyses do not read.

- **`ARGUS_NO_CACHE` keeps nothing of a project's run either.** `mix
  argus`, the `:argus` compiler and the escript still wrote the
  project's manifest, which then named entries of a temporary store
  the run had removed, and still used a store the configuration named
  (`store:`). Without a cache the run reads and writes no manifest and
  its store is a temporary one, as the documentation said.

- **`ARGUS_NO_CACHE` holds for a program written with no store named.**
  `Argus.Analysis.Catalog.written/3` and `rules_path/2` without
  `store:` (and `Argus.Analysis.Package.load/2`, `Argus.Debug.capture!/4`
  through them) wrote a rule module's program in the default store
  whatever the environment said. Under `ARGUS_NO_CACHE` they write it
  in a temporary store of the VM's own, removed when a Mix task or an
  escript ends.

- **`Argus.Analysis.extract_facts/3` leaves nothing behind when it
  fails.** It made its directory before the stages were solved, and a
  stage that failed answered `{:error, reason}` with the half-written
  directory still in the system's temporary directory, where no caller
  knew to remove it.

- **`mix argus.facts diff` refuses what it was silently wrong about.**
  `--extractor` with a name that is no compiled module, or a module
  with no `declarations/0`, was the same as no `--extractor`: the
  relations that hold values were compared as ids. It is an error now.
  A renaming file that does not parse or raises, declarations that
  cannot stand beside the schema's, and `--only` naming a given
  relation (read for its values, never compared) are each a message
  and no stack trace; `Argus.Facts.Diff.compare/3` answers
  `{:undeclared, why}`, `{:not_a_renaming, why}` and
  `{:given_relation, names}` for them.

- **The message for two values under one id says what can be done.** It
  told the reader to lower the program again with another salt and to
  call `Argus.Graph.set_value_ids/2`, which no run of argus's analyses
  can do: their programs are compiled with their salt. It now says to
  report it, and names the salt options only for a program and facts
  of a caller's own (`Argus.FlowLog.write/3`, `Argus.Pipeline.run/3`).

- **A value whose field holds bytes that are not UTF-8 text has the id
  the rules compute for it.** `Argus.Values` hashed a string field's
  raw bytes, and an engine holds such a byte as a character of its own
  (`Argus.Tsv`) and hashes that: the id in a fact file was not the id a
  rule built for the same contents, and a join between a value the
  facts gave and one a rule built found nothing, silently. A string is
  hashed as an engine holds it (`Argus.Tsv.held/1`). Only the ids of
  values with such a field move (a binary literal's bytes, an atom
  named with them).

- **A stage that cannot be read fails its readers with its own reason.**
  A stage of a session's own (`Argus.Graph.extend/2`, `stages:`) whose
  program does not compile publishes nothing, and a program that read
  one of its relations was told the relation is nobody's to write
  (`Argus.MissingRelationError`, `:unwritten`). It now fails with
  `{{:custom, path}, reason}`, the stage and why it has no program.

- **A program's own type may be named `object`, `module`, `runs` or
  `func_id`.** A solve's values of a type of one of those names were
  read back as the text argus holds its own such type as, whatever the
  program declared, and a rule module with a type of its own under the
  name crashed where its rows were read. Only a type declared as the
  schema declares it is read as text (`Argus.Values.spelled_type/2`);
  any other is read as its value, like every type.

- **A row of the wrong width is refused when read.**
  `Argus.Values.decode/2` and `Argus.FlowLog.Values.decode/2` read a
  row column by column and stopped at the shorter of the row and its
  relation's columns: facts written under another schema lost a column
  or had one read as another type's id, with no error. Both raise
  `ArgumentError` naming the relation and the row, as
  `Argus.Values.encode/3` does.

- **A facts directory's given values are read by the files the program's
  plan names.** `Argus.FlowLog.Values.check_dir/2` looked for a type's
  given files by the type's name as a prefix, so a type `a` was held to
  the values of a type `a__b` too, and a file it could not read raised.
  The plan now names each constructor's given relation (`held`), and an
  unreadable one is `{:error, {:unreadable_given, path, reason}}`. A
  sidecar written by an earlier version has no such key and is refused
  as unreadable: write the program again (`Argus.FlowLog.write/3`; a
  run writes its own again by itself).

- **Analyses that share a relation build its evidence once between
  them.** An analysis that skips rows (`finding/2` answers `:skip`)
  renders the evidence frames of the findings it reports and no
  other's, where each of a package's categories rendered every
  evidence row of the shared relations before skipping. An analysis
  that skips nothing builds as before.

- **`Argus.Analysis.run_rules/3` keeps nothing under `ARGUS_NO_CACHE`.**
  Without `store:` it wrote a rule module's program in the default
  store even when the environment said to keep nothing; it writes it
  in a temporary store that goes with the call, as a run does, and so
  does `Argus.Analysis.input_relations/2`.

- **The JSON report carries each finding's `kind`.** `mix argus --format
  json` writes `"kind"` after `"analysis"`: the output relation that
  reported the finding and what tells it from the relation's other
  kinds (`"task_result_defect/never_awaited"`), the stable name to
  filter and tally by. `Argus.Report.Entry` has the field.

- **A refused package option says whose it is.** The error for options
  a package does not take starts with the package's module where the
  package's own message does not name it (`MyPkg: unknown keys
  [:unsupported_type] ...`), in a configuration and in
  `Argus.run_analyses/2`, and a configuration error's path ends at the
  entry (`at: :argus → :analyses → MyPkg`).

- **`mix argus --timings` says what each analysis took.** After the
  report, on stderr whatever the format: each analysis's time in
  milliseconds, the part of it spent writing a package's program
  (`load`), and the findings it placed. The escript takes the flag too.
  `Argus.Driver.Result` carries the same as `timings`, shaped as
  `Argus.run_analyses/2`'s `ran`, and `Argus.Graph.located_timed/4`
  answers the time each analysis took beside `located/4`'s answer.

- **`Argus.Package.unclaimed/3` answers the rows nobody claims.**
  Analyses that share an output relation each skip the rows that are
  not their own, and a row every one of them skips was reported by none
  with nothing to say so. For a package's tests, `unclaimed/3` solves
  the package's programs over the given modules and answers each such
  row with its relation and the analyses that skip it, over every
  analysis the package offers; `Argus.Analysis.Package.unclaimed/2` is
  the same question of rows already solved.

- **`Argus.run_analyses/2` takes the list a configuration takes.** A
  set's name stands for its members inside a list
  (`analyses: [:default, MyPkg]` was `{:error, {:unknown_analysis,
  :default}}`), and an analysis a package in the list offers is named
  by its name. `Argus.Analysis.Selection.resolve/2` is the one
  expansion `Argus.Config`, the command line and `run_analyses/2` share.

- **A package may offer an analysis it does not run by default.** With
  the optional `c:Argus.Package.default/1`, `analyses/1` answers every
  analysis the package has and `default/1` those that run where the
  package is named and none of its analyses is. The others are known as
  argus's own non-default analyses are: `mix argus NAME` and `--all` run
  them, `--list` shows them (the ones the configuration runs are
  marked), `severity:` and `ignore:` take their names, and naming one
  beside its package (`analyses: [:default, MyPkg, :backend]`) runs it
  on every run. `Argus.Package.expand/1` and `run_analyses/2` take a
  package as its default analyses; `Argus.Package.analyses/1` still
  answers all of them. `Argus.CLI.list/1` takes the configuration.

- **`mix argus --list` names the configured packages' analyses.** After
  argus's own analyses and sets, it lists each analysis of a package the
  project's configuration names, by the name `severity:`, `ignore:` and
  the command line take, with its description and module. A project
  that names one is compiled first, since the modules are its own or its
  dependencies'.

- **`Argus.Located.from_finding/1` takes a placed finding apart.**
  `Argus.run_analyses/2` answers findings with their place written in
  and `Argus.locate/3` answers `Argus.Located` structs; the new function
  is the inverse of `to_finding/1`, for a caller that wants the one
  shape from both. `locate/3`'s doc says its answer is not yet refined
  by the source.

- **`Herbrand.Rules.facts/2` waits for the rule module, and
  `Herbrand.Rules.relations/1` reads its declarations.** `facts/2` in
  another module's body (a table read into a module attribute) failed
  with "is no rule module" on a build that reached the reader first,
  and passed on one that did not; it waits for the module's compilation.
  `relations/1` answers each relation a module declares with its
  columns' types and whether it is an input or an output, for host code
  that must agree with them.

- **A package is named once, with its options in its user's words.** A
  module that implements `Argus.Package` (`analyses/1`, and `inputs/1`
  from the user's options to its rules' rows) stands where a run names
  its analyses: `argus: [analyses: [:default, {MyPkg, unsupported_types:
  [:c128]}]]`, or `Argus.run_analyses(modules, analyses: [MyPkg])`. It
  is expanded to its analyses, each given the same rows, when the
  configuration is loaded. Analyses that name one rule module and are
  given different rows are refused, naming both and the relations that
  differ, where they were silently a second program and a second solve.

- **An analysis may take part of a relation.** `finding/2` answers
  `:skip` for a row it reports nothing for, so a package whose
  categories are by a column's value (a `kind`) writes one analysis
  module for each over the same output relations, with no relation
  copied for each category, and a finding's `kind` names the relation
  the rules write. An answer that is neither a finding nor `:skip`
  (`nil`) costs its row, shown raw with what to answer, where it
  crashed the analysis. `Argus.Analysis`, "Several analyses over one
  relation".

- **A package's program is written once, and not at all when nothing
  moved.** Each package analysis a run named linked, lowered and wrote
  its program again, warm or cold, so thirteen analyses over one program
  paid for thirteen. Analyses that name one rule module with the same
  rows share one written program for the run
  (`Argus.Analysis.Package.load_each/2`), and the store remembers where
  a program was written under the digests of its rule modules, the code
  that lowers them and its rows (`Argus.FlowLog.identity/2`), so a warm
  run links and lowers nothing. Each write says which it did
  (`[:argus, :program, :written]`, `lowered?:`), and an analysis's entry
  in `Argus.Findings`' `ran` counts its program's time: `load_ms`, inside
  `duration_ms`.

- **A run that names its store keeps to it.** A rule module's program
  (`{:rules, module}`, or an analysis module's `rules/0`) was written
  under the default store whatever store the call named, and argus's own
  rules were unpacked there too. The program is written under the run's
  store (`<store>/dl/rules/`), and argus's own rules are unpacked beside
  the engine toolchain (`ARGUS_FLOWLOG_DIR`, default
  `~/.cache/argus/flowlog/dl/`), which is the build cache they belong
  to. A project names a store of its own with `store:` in its `argus:`
  configuration; `Argus.Analysis.run_rules/3` takes `store:`. "What a
  run writes, and where" in `Argus.Run` lists each place and the
  variable that moves it. `Argus.Dirs.dl/0` is `Argus.Dl.unpacked/0`,
  and `argus gc` also removes written rule modules no run used for a
  week.

- **What a row holds is written down.** `Argus.Analysis` ("What a row
  holds") says what `Argus.analyze/3` answers for a column of each type: a
  union's value as a tuple that starts with its constructor's name, argus's
  and a program's own alike, a function as its ID, a number as text; and
  how `Argus.FlowLog.solve/3`'s typed rows differ.

- **`Herbrand.Check.check/2` answers for the modules asked.** A program
  that includes a library's rule modules is checked whole, and its check
  listed what it found in the library too (each relation of it the program
  does not read, `H051`). `of:` takes an application, several, or a
  function of a rule module, and only the diagnostics at those modules come
  back.

- **A rule with no body says what it lacks.** `rule made_at({:at, call},
  call)` failed with "undefined function rule/1". It says a rule has a
  body, that a row with no condition is a `fact`, and how a rule of an
  inline relation says what its head's columns are.

- **`Herbrand.Rules.facts/2` reads a rule module's facts as rows.** Host
  code that words a message from the rules' own tables read them out of
  `Herbrand.IR`'s structs. `Herbrand.Rules.facts(Module, :relation)`
  answers each fact's columns as values, a union's as a tuple and a list's
  as a list: what `Herbrand.Program.given/2` takes for a row.

- **`Task.Supervisor`'s starts that take options after an MFA are starts.**
  `async/5`, `async_nolink/5` and `start_child/5` had no row in
  `spawn_api`, so a task started that way was no process start: its body
  was not read, its handle not followed, and a yield on it reported as one
  that may miss a crash whatever the body did. They are listed, with
  `start_child/4` and the three in `supervisor_call_api` and
  `start_child/5` in `checked_result_api`.

- **A hand-off server that may answer in the handler is a bottleneck
  again.** A server five modules wait on is not reported where every return
  of its `handle_call/3` defers the reply. A reply was seen only as a
  literal tuple or a tail call, so a clause returning what a fun it is
  handed answers (`fun.(from, state)`) or a term read from the state
  counted as deferring, and the fan-in finding was wrongly withheld. A new
  fact, `callback_return_opaque(id, func, callback)`, says where a callback
  returns a value it did not build with a literal tag, and such a return
  may be an answer.

- **A request built before its server is read by its tag.** `call_tag` read
  a GenServer call's or cast's request only where the tuple was written
  straight into the argument's register. Where the compiler builds it first
  and swaps it into place (a closure over the server, a helper that takes
  the key before the pid: `def fetch(key, server)`), the call had no tag,
  and nothing that puts a call down to a server by its request saw it. The
  tag is read off the argument facts too, which follow the swap. `call_tag`
  and `call_tag_arity` are the arguments stage's now, not stage 0's: a
  facts directory holds them after `derive_arguments/2`.

- **A package's analysis runs and reports as argus's own do.** A module
  outside argus that implements `Argus.Analysis` with `rules/0` stands
  wherever a run names its analyses, alone or with rows for its inputs:
  `Argus.run_analyses(modules, analyses: [:mailbox, MyApp.Analyses.Slow])`,
  `Argus.analyze(modules, MyApp.Analyses.Slow)`, and a Mix project's
  `argus: [analyses: [:default, {MyApp.Analyses.Slow, inputs: %{...}}]]`,
  which the `:argus` compiler and `mix argus` run. Its `extractors/0` are
  its package's and run beside argus's; the optional `inputs/0` callback
  gives its program's own inputs their rows. Its findings are built with
  the program's table of instructions, placed, and reported under its
  name, which `severity:`, `ignore: [findings: ...]` and the command line
  take. The escript and the rebar3 plugin load no package's module.
  `docs/design/package-analyses.md` has the design.

- **A program that reads `line_info` on the query graph is refused by
  name.** The graph hands a solve every relation of the facts but
  `line_info`, so that an edit that only moves lines solves nothing. A rule
  module that read it through `Argus.analyze/3` linked, checked clean and
  derived nothing, where the docs promise a missing relation is an error.
  It is `Argus.MissingRelationError` now (reason `:left_out`), saying what
  to use: `Argus.locate/3` to place findings, or a facts directory, which
  holds the relation's file. `line_info` is the only such relation
  (`Argus.Graph.Relations.left_out/0`).

- **`Argus.locate/3` places findings built from rows.** A caller that
  solves a rule module with `Argus.analyze/3` and builds its findings with
  `Argus.Findings.build/2` had no way to place them: the graph's own
  placing took argus's analyses only, so a package extracted a facts
  directory a second time to read `line_info` and placed each finding by
  hand. `Argus.locate(modules, findings, opts)` answers each finding as an
  `Argus.Located` (file, line, the line a span ends on, and the same for
  each related frame), from the modules' line tables in the store the
  solve used.

- **An analysis outside argus names its program as a rule module.** The
  `Argus.Analysis` behaviour required `rules_file/0`, a file of argus's own
  tree, of every analysis, so a package's analysis module (the one
  `Argus.Findings.build/2` builds findings with) answered a file name it
  did not have. `rules/0` names a rule module instead, and each of the two
  callbacks is optional beside the other. The moduledoc's example of a
  custom analysis is written with it.

- **A module with no Docs chunk at a long path extracts cleanly on OTP 28.**
  Before OTP 29, `:beam_lib` names the file that lacks a chunk by an atom of
  its path, and raises `system_limit` for a path longer than 255 characters.
  The docs extractor then failed on every such module (any Erlang module
  without `-moduledoc`, in a deep build directory) and the run reported an
  extraction error for each. A chunk that cannot be asked for is no chunk.

- **An `exit/2` or a `link/1` at a literal atom is no signal and no link.**
  The VM takes a pid or a port there and refuses a registered name with
  `badarg`, so nothing is stopped and nothing linked. `exit_call` named the
  atom as the signal's target, and `process_link` named the module as
  linked, which kept `coupling` from reporting a pair of siblings as
  dependent across a restart. `exit_call`'s target is `self` or `dynamic`,
  `process_link`'s linked module is always `dynamic`, and `coupling` reads a
  link from the pid points-to resolves alone.

- **A table known only by its field is another module's only on evidence.**
  The races gave an ETS operation whose table is known only as the field it
  is read from (`db.claims`, in a function nothing in view calls) the table
  under that field of every per-element `:ets.new/2` site in the program, so
  a claim in a module that merely has a field of the same name was reported
  as a race on another module's public table. The operation is given a
  site's table only where its module makes the site's tables or has an
  operation that reads one from that field.

- **`mix herbrand.nominal` types no column with a closed type its rules
  break.** A column one closed type reached was typed with it though a rule
  or a fact wrote a string the type does not list into the column, and the
  checker then refused those rules (`H150`). Such a column is left as
  declared. The tool reads facts as it reads a rule's head.

- **A fault in a rule's body is reported at its literal's line.** A rule
  module's own compile errors for a body literal (an expression as an
  atom's argument, a `not` over more than one atom) named the rule's first
  line; they name the line the literal is written on.

- **An inline relation's rule may leave a head's column to its reader.**
  `rule origin(x, y, "")` of an inline relation, where nothing in the body
  names `y`, drew `H050` ("the variable `y` is used once"; "write `_`"),
  and `_` in a head is refused. Such a rule holds whatever its reader has
  in the column, so neither the rule module nor `H050` warns of it.

- **The reach components' documentation names modules, and maps 0.21's.**
  `Argus.Rules.Clientlib.Reach` and `Imports` cited `.dl` files that no
  longer exist; they name the rule modules. `Reach` has a table from
  0.21's components (`CallReachSet`, `ForwardCallReachCut`, ...) to the
  walk and the `edge:` that replace each, and `Imports` lists the narrower
  includes for a program that reads only the bytecode facts and the call
  graph.

- **`H028` no longer suggests a cast to a sealed type.** Its help for a value
  of the parent type offered `as(x, module_name)`, which `H180` refuses. For
  a sealed type it names the relations that make one instead.

- **A relation declared twice says where.** The link error for a name two
  modules declare (a program's own relation and one of a library it
  includes whole) names both declarations, each with its module, file and
  line, and is reported at the entry module's own.

- **A rule module of a stale build is refused by name.** A rule module
  keeps its statements as Herbrand's IR structs were when it was compiled.
  One left from before a struct gained a field made the first pass to read
  the field raise (`KeyError: key :demand not found`, in
  `lib/argus/dl/embedded.ex` when argus was a path dependency), with nothing
  to say which build was stale. A module now keeps the IR's shape
  (`Herbrand.IR.shape/0`), and the linker refuses one of another shape:
  `Herbrand.Link.Error`, `:stale`, naming the module and the command that
  recompiles it.

- **`demand:` binds what a head takes apart.** A rule of a demanded
  relation whose head takes a key apart (`appended([name | rest], right,
  ...)`, `area({:box, w, h}, ...)`) was refused where it was compiled, "the
  head's variable is bound by no literal of the body", unless it wrote the
  guard itself, which said the demand twice. The guard is the demand
  relation's atom over the key and the key taken apart, so it binds the
  variables of the term's parts, and the rule module's check now knows it.
  `H174` warns of the guard written by hand over such a head, as it does
  over a variable. A variable inside a computation (`n + 1`) is still the
  body's to bind.

- **A package's extractors go with its rule module: `extractors:`.**
  `Argus.analyze(modules, {:rules, M}, extractors: [E])` runs the
  extractors of a package's own in the query graph, beside argus's: their
  rows are kept in the store by each module's content and the extractor's
  code, and the rule module reads their relations as it reads argus's.
  Before, such a program answered `Argus.MissingRelationError` there, and
  ran only over a directory `Argus.Pipeline.run/3` wrote, with nothing kept
  between runs. `Argus.Analysis.extract_facts/3` takes the option too. An
  extractor's relations are declared once, in the rule module, as inputs:
  `Argus.Extractor.Declarations.from_rules/2` answers
  `c:Argus.Extractor.declarations/0` from them. See `Argus.Analysis`, "With
  an extractor and options of its own".

- **`inputs:` hands a rule module the rows of its own inputs.** The options
  a custom program's rules read are input relations nothing extracts, and
  had to be written as `.facts` files into a directory by hand.
  `Argus.analyze(modules, {:rules, M}, inputs: %{threshold: [[200]]})` and
  `Argus.Analysis.run_rules/3` take them as rows by relation, typed by the
  relation's columns; they are written into the program as facts
  (`Argus.FlowLog.write/3`'s `:given`), so the query graph keeps a solve by
  them as it does by the rules. A relation of the facts or of a stage is
  refused.

- **`Herbrand.Program.given/2`: rows for a program's inputs, written into
  it.** A host hands a program its own options (a threshold, names to leave
  out) as rows by relation; each relation named holds those rows as facts
  and reads no file. The program with other rows is another text, so a
  host that keys a solve by the program keys it by the rows.

- **Breaking: a function is the value `mfa(mod, name, arity)`.** `func_id`
  was a subtype of `symbol` that held the text `"Mod:name/arity"`, built and
  read by the rules as text. It is a union with one constructor
  (`Argus.Schema.Types`, `Argus.Rules.Types`):

  ```elixir
  type func_id :: mfa(mod: symbol, name: symbol, arity: number)
  ```

  A rule that only carries a function is as it was. One that made a function
  from its parts writes the term, one that read a function's text matches it,
  and a function a rule or a fact names is a term:

  ```elixir
  # before
  callee = mod <> ":" <> func <> "/" <> to_string(arity)
  match(".*:start_link/[0-9]+", g)
  facts sends: [{":erlang:send/2"}, {":erlang:send/3"}]

  # after
  callee = {:mfa, mod, func, arity}
  g = {:mfa, _, "start_link", _}
  facts sends: [{{:mfa, ":erlang", "send", 2}}, {{:mfa, ":erlang", "send", 3}}]
  ```

  A function joins a function and nothing else, so the columns that held one
  under the type `symbol` are `func_id` (`call_edge.callee`,
  `unconditional_call_edge.callee`, `fun_handed_to.callee` and
  `local_call.target` among the relations programs share). A column that
  holds a function beside something that is none (`process_start.runs`,
  `call_arg_depends.source` and its kind, `raise_source.via`) stays `symbol`
  and holds the ID as text, which a rule reads with `func_text`
  (`Argus.Rules.Clientlib.Functions`). A rule that holds only such a text and
  wants the function reads `function_of_text(text, func)`, a relation stage 0
  publishes (`function_of_text.facts`): a row for each function the bytecode's
  facts name.

  **Host code is as it was.** An extractor writes a function as its ID in a
  column declared `:func_id`, and a reader of rows is given the ID back
  (`Argus.Facts.decode/2`, `Argus.analyze/3`, a finding builder, `mix
  argus.debug`, `mix argus.facts diff`): the two meet where rows are written
  and read (`Argus.Values`, "A function"; `docs/design/union-values.md`). No
  finding and no finding's text moves.

  **Fact files.** Before, a function's column of a fact file held the text
  `Mod:name/arity`. After, it holds the id of the function's value, a 64-bit
  number in decimal, in every such column of every fact relation and of every
  relation a stage publishes, and the directory holds
  `func_id__mfa__given.facts`: a row of the id, the module, the name and the
  arity for each function the facts name. A tool that read a function out of a
  `.facts` file reads the rows through `Argus.Facts.decode/2` instead, or
  joins the given relation.

  `Argus.Pipeline.extract_module/2` and `extract_data/2` write values as ids
  whether or not `values:` is given (no salt, every bit, without it): before,
  a producer that declared no type of its own was not read against the types
  unless the option said so.

  **A program of a caller's own.** A relation with a function's column holds a
  value, so `.dl` text that reads one is refused by name
  (`{:valued_relation, relation, path}`), as text that read a `source` was: the
  program is a rule module that includes argus's own (`{:rules, module}`). A
  rule module that built or matched a function's ID as text no longer
  compiles, and says where.

  **Reach components.** A walk's nodes are functions. `Backward`, `Forward`,
  `Bounded`, `BackwardUnguardedSameProcess` and `OwnStackBeforeAck` carry text
  beside them as before (`target`, `root`); an instance that seeds a function
  there is made of `BackwardToFunction`, `ForwardFromFunction`,
  `BoundedFromFunction`, `BackwardUnguardedSameProcessToFunction` or
  `OwnStackBeforeAckToFunction`.

- **Breaking for rule modules: a call's target is a `module` value.** The
  columns that held a module's name, `"via:Registry"` or `"dynamic"` as text
  are of the union `module :: mod(name) | via_registry(registry) |
  dynamic_module()` (`Argus.Schema.Types`, `Argus.Rules.Types`): a request's
  target and what follows from one, among the shared relations
  `sync_call.callee_mod`, `sync_call_site.callee_mod`,
  `sync_call_timeout.callee_mod`, `async_cast.callee_mod`,
  `async_cast_site.callee_mod`, `supervisor_call.target` and
  `server_process.mod`. A rule that read the text matches the value:

  ```elixir
  # before
  sync_call(f, m)
  not unresolved_target(m)
  callee != "dynamic"

  # after
  sync_call(f, {:mod, m})        # or `resolved_target(t)` to carry it on
  callee != {:dynamic_module}
  ```

  `resolved_target/1` stands where `not unresolved_target/1` stood, and
  `module_text/2` (`Argus.Rules.Clientlib.Functions`) spells a module for a
  column of text. Host code is unchanged: a module is handed and read back as
  the text it was (`Argus.Values.spelled/2`, `spelling/2`), no output
  relation changed shape and no finding or finding text moved.

- **Breaking for readers of fact files and for rule modules: a fact column
  that holds a module or `"dynamic"` is a `module` value.** `spawn_call.mod`
  and the `supervisor` column of `dynamic_child`, `added_child`,
  `dynamic_child_restart`, `shorthand_arg`, `shorthand_option`,
  `task_supervisor_start` and `task_supervisor_cap` held a module's name or
  `"dynamic"` as text, which a rule read through `spelled_module` or
  compared with the word. Each is `{:value, :module}`: a fact file holds the
  value's id, with `module__mod__given`, `module__via_registry__given` and
  `module__dynamic_module__given` filled beside it, and `Argus.Facts.decode/2`
  and every tool that reads rows answer the text it was. An extractor hands
  the text as before. A rule matches the module or carries the value:

  ```elixir
  # before
  dynamic_child(supervisor: spelled, child_mod: mod)
  module_named(spelled, sup)
  sup != "dynamic"

  # after
  dynamic_child(supervisor: {:mod, sup}, child_mod: mod)
  sup != {:dynamic_module}
  ```

  The relations that carry a supervisor on hold the value
  (`child_subtree.supervisor`, `restart_policy.supervisor`,
  `dynamic_restart`, `added_restart`, `own_field`, `process_link.to_mod`
  among those programs share), and so do two outputs,
  `dual_restart_authority.supervisor` and
  `own_spec_registered_as_worker.supervisor`, which a reader is handed as
  the text they held. A Task.Supervisor named through a
  `PartitionSupervisor` (`"via:Name"`) is `via_registry(name)`. No finding
  or finding text moved.

- **Breaking for readers of fact files and for rule modules: what a started
  process runs is a `runs` value.** `process_start.runs` held a function's ID,
  a module's name or `"dynamic"` as text. It is the union `runs ::
  runs_function(func) | runs_module(mod) | runs_dynamic()`, as are the columns
  that carry it on (`awaits_task.runs`, the `spawned` and `loader` of
  `RunsConcurrently`, mailbox's relations by what a process runs):

  ```elixir
  # before
  process_start(func: f, kind: kind, runs: runs)
  function_of_text(runs, g)

  # after
  process_start(func: f, kind: kind, runs: {:runs_function, g})
  ```

  `function_text_defined/1` is `runs_defined/1`; `runs_server/2` and
  `runs_text/2` (`Argus.Rules.Clientlib.Functions`) read a start as a
  `module` and as text. A fact file holds the value's id in
  `process_start`'s last column, with `runs__runs_function__given`,
  `runs__runs_module__given` and `runs__runs_dynamic__given` beside it;
  `Argus.Facts.decode/2` and every tool that reads rows answer the text it
  was. An extractor hands the text as before. No output relation changed
  shape and no finding or finding text moved.

- The ETS analysis names a process root as the value `spawned(func) |
  server(mod) | behaviour(mod) | app(mod)` (the type `root` of
  `Argus.Rules.Analyses.Ets`) where it glued `"spawn "`, `"server "`,
  `"behaviour "` or `"app "` to a name. No output held the text.

- **Breaking for readers of fact files and for rule modules: what a value
  depends on is an `origin`.** The eleven dependence relations
  (`Argus.Schema.Dependence`: `site_depends`, `call_decided`,
  `call_arg_depends`, `returns_depends`, `returns_reads`, `site_reads`,
  `sink_reads`, `call_arg_reads`, `field_decides`, `field_compared`,
  `effect_decided`) held a source as two columns of text, `kind` (`param`,
  `call`, `site`) and `source` (a position, a function's ID, an
  instruction's ID). They hold one column, `origin`, of the union

  ```elixir
  type origin :: param(pos: number) | call(callee: func_id) | site(site: instr_id)
  ```

  and `field_compared` holds its second source in `other`. `param` is also a
  constructor of `source` and of `ident`; a term is of the union its place asks
  for. The position is a number, as an argument's position is, so a rule joins
  the two as they are (`call_arg_reads(caller: c, callee: g, arg_pos: n,
  origin: s)` with `asked(g, {:param, n})`) where it spelled one as text
  (`p = to_string(n)`); the relations that carried such a position as text
  hold a number (`CheckThenAct`'s `param_arg` and `act_when`, `MadeOfRead`'s and
  `PairCarries`' `maps_param`, `path_param` and `fresh_param`,
  `ParamReadsReach`'s `seed` and `reaches`, `unsafe_input`'s `literal_fed`,
  `message_param` and their like).

  A rule matches what it wants, and a call's source is the callee itself, so
  the lookups of a function by its text are gone from these rules:

  ```elixir
  # before
  site_depends(site: a, func: h, kind: "call", source: called)
  function_of_text(called, g)
  returns_depends(g, "param", q)
  sink_reads(site: id, arg_pos: 0, kind: kind)
  kind != "param"

  # after
  site_depends(site: a, func: h, origin: {:call, g})
  returns_depends(g, {:param, q})
  sink_reads(site: id, arg_pos: 0, origin: origin)
  origin != {:param, _}
  ```

  The relations the rules derive from them carry the value in one column
  (`CheckThenAct`'s `carries`, `decides`, `fresh`; `MadeOfRead`'s `asked` and
  `made`; `races`' `key_needed`, `from_table`, `open_source`, `fill_source`).

  **Fact files.** Each of the eleven loses a column: where `kind` and
  `source` stood is the value's id, with `origin__param__given`,
  `origin__call__given` and `origin__site__given` beside them.
  `Argus.Facts.decode/2` answers the value (`{:param, 0}`, `{:call,
  "Mod:name/1"}`, `{:site, "Mod:name/1#3"}`), which is what
  `Argus.Extractors.Dependence` hands. No analysis output changed shape and
  no finding moved.

- **Breaking for readers of fact files, for rule modules and for readers of
  the races' outputs: what names a value is an `ident`, and an ETS table a
  `table_ident`.** A key, a table or a name was two columns of text, a source
  (`literal`, `param`, `field`, `element N`, `local`, `self`, `tuple`,
  `dynamic`, `any`) and a value whose meaning the source's word decided (a
  spelling, a position, a map key, an instruction's ID, nothing). It is one
  column of the union (`Argus.Schema.Types`, `Argus.Rules.Types`)

  ```elixir
  type ident ::
         literal(value: symbol) | param(pos: number) | field(key: symbol)
         | element(index: number, param: number) | local(site: instr_id)
         | held(func: func_id, value: symbol) | self() | tuple(spelled: symbol)
         | dynamic() | any()
         | table(table: table_ident)
         | part(index: number, of: ident) | mapped(transform: func_id, of: ident)
  ```

  A position is a number. `held` is what the shared-store extractor wrote as
  a `local` whose text was a function and a value. The last three are the
  rules': a table as a check-then-act's resource, and the shared-store
  rules' "element N of" and "mapped F" prefixes of a source's word.

  **Fact relations.** Each pair is one column: `arg_tuple.value`,
  `creating_operation.key`, `ets_key.key`, `ets_key_element.element`,
  `ets_value.value`, `ets_call_arg.value` (whose `pos` is a number),
  `ets_table_path.root`, `mnesia_operation.table` and `.key`,
  `name_lookup.key`, `name_release.key`, `shared_store_operation.store` and
  `.key` (a `mapped` where the extractor prefixed the source with a
  transform), `shared_store_argument.value`, `shared_store_lock.store` and
  `.key`, and `timer_cancel.ref` in the place of its `source`, `key` and
  `param`. A fact file holds the value's id there, with the constructors'
  rows beside it (`ident__param__given` and its like), and
  `Argus.Facts.decode/2` answers the value (`{:param, 0}`, `{:literal,
  ":cache"}`, `{:element, 1, 0}`, `{:self}`), which is what the extractors
  hand (`Argus.Extractor.Identity.value/1`). The arguments stage's
  `call_arg_tuple` holds one in `value`.

  **An ETS table** was a kind (`named`, `new`, `field`, `handed_in`) and a
  text glued for the kind (`"Mod path"`, `"param 0 of Mod:f/1"`, and for one
  of the tables a site makes per element `"site field"`). It is

  ```elixir
  type table_ident ::
         named(name: symbol) | new(site: instr_id) | slice(site: instr_id, field: symbol)
         | field(mod: module_name, path: symbol) | handed_in(pos: number, way_in: func_id)
  ```

  in `Argus.Rules.Clientlib.Tables` (`ets_table`, `site_table`, `param_table`,
  `table_made_at`, `table_public` and the rest hold one column `table`; the
  record type `EtsTable` and `table_source` are gone, and `table_resource`
  reads a table as a check-then-act's resource).

  **Rule modules.** A rule matches the constructor where it compared the
  word, and carries one variable where it carried two:

  ```elixir
  # before
  ets_key(r, "param", p)
  ets_key(id: w, source: ks)
  ks != "literal"
  rows.meets(f: f, c: r, a: w, rs: ts, r: t, ks: ks, k: k)
  param_table(func: f, pos: p, kind: "handed_in", ident: t)

  # after
  ets_key(r, {:param, p})
  ets_key(id: w, key: k)
  k != {:literal, _}
  rows.meets(f: f, c: r, a: w, r: resource, k: k)
  param_table(f, p, {:handed_in, q, way_in})
  ```

  `CheckThenAct`'s relations hold a resource and a key in `r` and `k` (`check`,
  `act`, `needs`, `lift`, `carries`, `returns_check`, `acts_if`, `joined`,
  `met`, `deferred`, `lifted`, `meets`); `acts_if` says when the act runs as
  an `act_when` (`always() | when_param(pos)`); `liftable`, `global_identity`,
  `module_identity`, `either_any` and `may_agree` over source words are
  constructor tests and a table of shapes (`shapes_agree`,
  `shapes_may_agree`). A position these relations hold is a number, joined
  with an argument's position as it is. `key_text` answers the text a row
  shows for an identity, for the outputs below that show a key without what
  kind of key it is.

  **Outputs** (`Argus.Analyses.Races`). `registry_race` holds `key`, an
  `ident`, where `key_source` and `key` stood; `ets_publish_order` holds
  `published_in` and `completed_in`, and `ets_missing_row` holds `table`,
  each a `table_ident` where a kind and a text stood; `ets_check_then_act` and
  `ets_broad_delete` hold `name` as a `table_shown` (`by_name(name) |
  under_field(field) | in_param(pos) | an_argument()`) where they held
  `"field F"`, `"param N"` and `"an argument"` as text. A decoded row holds
  the value (`{:handed_in, 0, "Mod:f/1"}`), which a finding builder matches.
  The `key` of `ets_check_then_act`, `ets_broad_delete`, `mnesia_check_then_act`
  and `shared_store_claim` (and the last one's `store`) is the text it was.
  No finding's text changed and no finding moved.
- **Breaking for readers of fact files and for rule modules: an abstract
  object of the points-to stage is an `object` value.** What a variable may
  hold was a name in a column of text: a term's instruction, `"<kind> <id>"`
  for a process, `"table <id>"` for a table, and the names the rules glued
  for their own (`"start " <> call`, `"result " <> call`, `"pair " <> map`,
  `"built " <> call <> " " <> term`, `"outside " <> callee`, `"child " <>
  supervisor <> "#" <> pos`). It is the union (`Argus.Schema.Types`,
  `Argus.Rules.Types`)

  ```elixir
  type object ::
         alloc(site: instr_id)
         | part(site: instr_id, path: symbol)
         | started(kind: symbol, site: instr_id)
         | ets(site: instr_id)
         | pair(map: object)
         | kept(call: instr_id)
         | kept_result(call: instr_id)
         | built(call: instr_id, term: object)
         | outside(callee: func_id)
         | child(supervisor: module_name, pos: number),
       limit: 100_000_000
  ```

  and a `source`'s `term`, `process` and `table` hold one. A rule that
  carries an object is as it was. One that glued a name builds the value,
  and one that read an instruction as the term built there says so:

  ```elixir
  # before
  rule kept_instance(c, "start " <> c), do: kept_fresh(site: c)
  process_start(id: t, process: b)
  term_allocation(term: t, shape: "tuple", tag: ":ok", arity: "2")
  return_var(s, {:term, id})

  # after
  rule kept_instance(c, {:kept, c}), do: kept_fresh(site: c)
  process_start(id: id, process: b)
  t = {:alloc, id}
  term_allocation(term: t, shape: "tuple", tag: ":ok", arity: "2")
  return_var(s, {:term, {:alloc, id}})
  ```

  **Relations.** Six fact columns are `{:value, :object}`:
  `process_start.process`, `table_allocation.table`, `term_allocation.term`,
  `field_store.term`, `term_update_base.term` and
  `term_update_overwrites.term`. Of what the points-to stage publishes, every
  column that held a process, a table or a term holds the value:

  | Relation | Before | After |
  |---|---|---|
  | `server_process` | `(process: symbol, mod: module)` | `(process: object, mod: module)` |
  | `instance` | `(process: symbol, base: symbol)` | `(process: object, base: object)` |
  | `supervised_process` | `(process: symbol, supervisor, pos)` | `(process: object, supervisor, pos)` |
  | `private_process` | `(process: symbol, func, site)` | `(process: object, func, site)` |
  | `process`, `approximated_process`, `task_escapes` | `(process: symbol)` | `(process: object)` |
  | `named_pid` | `(name, process: symbol)` | `(name, process: object)` |
  | `process_call`, `process_signal`, `call_site_target`, `task_handled` | the last column `process: symbol` | `process: object` |
  | `var_process` | `(func, source, process: symbol)` | `(func, source, process: object)` |
  | `var_table` | `(func, source, table: symbol)` | `(func, source, table: object)` |
  | `approximated_table`, `kept_in_dictionary` | `(table: symbol)` | `(table: object)` |

  The relations the libraries derive from them carry the value
  (`call_target`, `send_target`, `signal_target`, `watched_process`,
  `started_by_module`, the `spawned` and `loader` of `RunsConcurrently`). No
  analysis output holds one.

  **Fact files.** Each such column holds the value's id, with the rows of
  `object__<constructor>__given` beside it, and a `source__term__given`,
  `source__process__given` or `source__table__given` row holds the object's
  id where it held the name. A facts directory the stage was derived into
  holds the rows of the objects the stage built too.

  **Host code is unchanged.** An object is handed and read back as the name
  it always had (`Argus.Values`, "An object"): an extractor writes the text it
  wrote, which is read as the value where its rows are taken
  (`Argus.Values.spelled/2`), and `Argus.Facts.decode/2`, a solve's answer and
  every tool that shows or compares rows answer the name again
  (`Argus.Values.spelling/2`), a rule-built object's as the rules glued it. A
  source read back holds the name (`{:term, "Demo:run/1#3"}`). Only the names
  an extractor writes are read from text, and strictly: text that is none
  fails the producer's step by name, and an object the rules build is handed
  as its value (`{:kept, call}`), since an instruction's ID may hold a space
  and `"built <call> <object>"` has no one reading. No finding or finding
  text moved.

  **The limit.** `pair` and `built` hold an object, so the type says how many
  values a program may hold, those the facts give among them
  (`docs/herbrand/semantics.md`, "Bounds"). A program that builds an object
  (the points-to stage's) counts them in its solve. A program that builds
  none holds only the objects it is given, so it reads no row of the type to
  count: `Herbrand.Pass.Constructors` leaves the count of a limited type's
  given values to whoever gives them where a program lowered `given:
  :checked` builds no value of the type (`Herbrand.Values.Boundary`'s
  `uncounted`; `Herbrand.Values.encode/2` answers `{:bound, type}`), and argus
  counts the facts' and the stages' rows of the type before the solve
  (`Argus.FlowLog.Values.check_dir/2` for a directory, `Argus.Graph.Solve`
  for the graph), with the answer the solve gave. Each analysis that holds an
  object, and the values stage, read and counted every one before this; none
  does now.
  The number is far past any program's (a project of several
  hundred modules holds tens of thousands): it is there because a type that
  holds itself must say one, not as a budget. A program that passed it
  stops with `{:value_limit, "object", rows, 100_000_000}`: a solve stopped at
  a relation that counts a type's values names the type
  (`Argus.FlowLog.Values.stopped/2`; the plan's `limited` says which relations
  those are, from `Herbrand.Values.Boundary`'s), and
  `Argus.FlowLog.describe_error/1` says "the solve holds more values of the
  type `object` than its `limit:`". A stage stopped so fails by the type's
  name and tries no smaller program, since no budget was outgrown.

- Who runs a function, in `RunsConcurrently`
  (`Argus.Rules.Clientlib.Concurrency`), is the value `entry_module(mod) |
  entry_process(process)` (the type `runner`) where `entry_reaches`,
  `up_reaches`, `many_instances` and `handed_off` held a module's name or a
  process's in one column of text.

- **Breaking for rule modules: a module's name is the sealed type
  `module_name`.** The module of a function (`mfa(mod, name, arity)`), of a
  `module` (`mod(name)`, `via_registry(registry)`) and of a `runs`
  (`runs_module(mod)`) is a `module_name`, a subtype of `symbol` that only
  `module_named/2` (`Argus.Rules.Clientlib.Functions`) makes from text. The
  fact columns that hold a module's name and nothing else are declared
  `:module_name` (`t:Argus.Schema.field_type/0`: `function_def.mod`,
  `remote_call.mod`, `supervisor_child.supervisor` and `child_mod`,
  `implements_behaviour.mod` and `behaviour`, the `statem_*.mod` columns and
  their like), and the columns derived from them are typed so
  (`mix herbrand.nominal --write`). A column that holds a name or the word
  `"dynamic"` stays `symbol`.

  A rule that wrapped such a text as a module no longer compiles (`H028`),
  which is the fault four rules shipped with for a commit (`{:mod, pool}`
  over `dynamic_child.supervisor` made a module spelled `dynamic`): it reads
  `spelled_module(text, module)`, or `module_named(text, name)` for the name
  alone. `as(text, module_name)` and a name built with `<>` are `H180`. A
  custom rule module that declares a relation of its own for module names
  declares the column `module_name`, and one that built a function from a
  text column reads the text through `module_named`.

  Rows are text as they were: a fact file, a stage's output and a decoded row
  hold the name, and no finding moved. `named_function` (stage 0) no longer
  names a function for a spawn whose module the bytecode does not say.

- **Herbrand: a subtype can be sealed.** `type name :: subtype(symbol),
  made_by: [spelled]` declares a subtype whose values a rule does not make by
  saying so (`Herbrand.IR.TypeDecl`'s `made_by`). A value of it is read from
  a column of the type, written as a constant, or made by a rule of a
  relation the type names, where `as(value, name)` stands. In any other rule
  that cast is `H180`, and so is a computed value (`a <> b`, a count) derived
  where the type is held, in a head's column or a field of a term built
  there; a value of the parent type there was `H028` already, through a term,
  an equality and an inline relation alike. So a union's field of a sealed
  type cannot be wrapped around a column of text: `{:mod, text}` does not
  compile where `text` may be a word that names no module. `made_by: []`
  leaves the type's values to the inputs. Nothing changes after the check:
  lowered for FlowLog the type is declared without its makers
  (`Herbrand.Pass.Sealed`, feature `:sealed`).

  A variable an atom puts in a column of a parent type and a term's field
  holds as a subtype is of the subtype, as where two columns join: `raw(n)`
  and `target({:named, n})` make `n` a `name`.

- **Herbrand: two unions may declare a constructor of one name.** A
  constructor's name was one constructor's in the whole program (`H100`), so
  every union argus's rules declare took its names from a program that
  includes them. A term is now of the union its place asks for: the column of
  the atom, head or fact it stands in, the field of the term around it, the
  other side of its `=` or `!=`, or the union `as` names
  (`as({:nowhere}, place)`). A term of a shared name that no place gives a
  union is the new error `H107`, which names the unions; `H100` remains for
  one union that declares a name twice. `Herbrand.IR.Construct` has a `type`
  field, `nil` as written and the union's name once
  `Herbrand.Values.Resolve` has read a term of a shared name, and
  `Herbrand.Values.Schema.constructor/2` takes the term. Ids, relation names
  and the lowered text of a program in which no name is shared are unchanged.

- **Herbrand: instances that differ in a type their component declares
  link.** A component may leave a type to the components that inherit it
  (`component Backward, extends: BackwardWalk do type target :: symbol end`),
  so that rules written once hold a column at one type in one instance and at
  another in the next. A rule of the inherited component that named such a
  relation was refused where two instances were made
  (`:ambiguous_relation`, "names relations of different fields in different
  instances"): a reference is ambiguous only where the instances' relations
  differ in their fields' names, which is what reading an atom needs, and
  each instance is checked with its own types as before.

- **A finding says its kind.** Every finding carries `kind`, a stable name
  of what sort of finding it is within its analysis: the output relation that
  reported it, and, where the relation reports several sorts, what its
  analysis reads off the row to tell them apart
  (`"effect_in_context/node"`, `"sink_reachable/atom/transitive/live_view"`).
  Findings of one kind have one title, and a title can be reworded without
  moving a kind, so a test or a filter names the kind and not the prose. An
  analysis says what tells its kinds apart with the optional `kind/2`
  callback (`Argus.Analysis`); without it a finding's kind is its relation.
  Titles, details and reports are as they were.
- **`mix argus.facts diff` compares a relation written in another shape.** A
  change that makes two columns one value's leaves the relation a column
  narrower, and a directory written before it could not be read where the
  relation also held a function: every row was reported. A row that is not
  as wide as its relation is declared is now read by the renaming (a type
  the renaming names stood as the text columns it spells, every other column
  as one, a value where the directory holds values of its type), and the
  report lists each relation whose rows are not as wide on one side as on
  the other, with each side's columns and whether it was read so or compared
  as written (`Argus.Facts.Diff`, `reshaped`). A cell that is no id in a
  column of a value's type is the text it is.
- **`mix argus.facts diff` reads a value's field as text where a directory
  holds no value of the field's type.** A value may hold a value of another
  type in a field, and a directory written before the field was one holds
  text there: the diff read the text as an id and failed. Such a field is
  the text it is, as a column of the type already was (`Argus.Facts.Diff`):
  the comparison a change that makes a value's field a value is gated by.
- **`mix argus.changes` reports what moved in argus's programs since an
  earlier commit**: the programs whose plan changed, and the relations each
  reads or writes that were added, removed or reshaped (`Argus.Changes`). It
  is read, not asserted: the pinned plans (`test/argus/herbrand/plan_pins.exs`,
  `HERBRAND_RECORD_PLANS`) and the pinned analysis inputs
  (`test/argus/analysis_inputs.exs`, `mix argus.pins`) are gone, and nothing
  fails when a rule edit moves a plan or an input set.
- **`mix argus.corpus milestone`** is `diff` over the checkouts that between
  them hold every kind of finding the corpus holds
  (`test/corpus/milestone.exs`), for reading once a milestone; `--all`
  compares every checkout, as `diff` still does.
- **A write that several reads decide at one rank is reported at the earliest
  read.** `OnePerWrite` (`Argus.Rules.Clientlib.CheckThenAct`: the ETS and
  Mnesia check-then-act findings) reports one finding a write: its lowest
  rank, then the least read, then the least meeting function. "Least" was by
  the IDs' text, in which `M:f/1#17` comes before `M:f/1#9` and a module's
  name before a longer one whatever follows. It is now by the read's
  function (module, name, arity) and its index in that function, and the
  meeting function by module, name and arity. Where two reads of one function
  tie, the finding points at the earlier one: the first check is where the
  window opens. `strongest`'s witnesses are those parts (not an output). On
  the fixtures, Bandit, Sequin and Ash no finding's read changes: one write
  of the four sets has several reads at its lowest rank, and both orders
  choose the same one for it. `CheckThenAct.CheckedTwice` is a fixture where
  they differ.
- **A broadcast a wrapper makes from a task is a published message.** A
  message handed to a wrapper of `Phoenix.PubSub.broadcast` was followed
  through wrappers that hand their parameter on (`publishes_param`,
  `Argus.Rules.Clientlib.Runs`), and not through one that broadcasts from a
  closure a task runs (`Task.start(fn -> broadcast(topic, message) end)`,
  aprs.me's shape): the closure's captured variable is now its maker's
  parameter (`closure_param_origin`). A clause for such a message runs
  again each time another process broadcasts, where it was taken to run
  once (`Kinds.SelfMessage.LoadsOnTaskBroadcast`).
- **An `rpc:multicall/4` to a function its module does not define is
  reported.** `rpc_callee` (`Argus.Rules.Clientlib.ApiCalls`) read the
  module and function only of the remote calls whose arguments have one
  form, so `rpc_undefined` never held a `multicall/4`, whose module is its
  first or its second argument by which form the call is. It now reads the
  module where `rpc_mod_arg` says, as `rpc_target` does
  (`Kinds.MulticallForms`).
- **A lookup that decides an insert is reported where a helper handed the
  table makes either.** `:ets.lookup(state.table, key)` deciding
  `put(state.table, key)` was not an `ets_check_then_act`: the helper's
  table is its parameter, which crossed the call as the caller's field,
  and the lookup beside the call names the table itself. The races' pairs
  are an instance of `CheckThenActOnNamed`
  (`Argus.Rules.Clientlib.CheckThenAct`), where a parameter filled from a
  field is also the table the caller's own operations read from that
  field; and a pair whose lookup and insert are each a helper handed the
  one field meets on a table both may touch (`Kinds.TableHandedToHelper`).
  A helper handed another field's table still completes no claim.
- **Rules no longer read calls the Elixir compiler rewrites.** The mailbox
  read `Process.monitor/1,2`, `Port.open/2` and `Port.connect/2` beside
  the `:erlang` calls Elixir compiles them to, called or captured, so
  the first spelling never reached a rule from Elixir code. Those arms
  are gone, and so are `link_site`'s for `Process.link/1` and
  `Port.open/2`, `sends_message`'s for `Process.send/3`, and the
  shutdown's `port_program_call` for `Port.open/2`, whose `api` was
  never `Port.open`. A module written in another language that calls Elixir's
  wrapper by that name is no longer read as the `:erlang` call is.
- **Breaking: what a function acts through is a `via`.** Two fact relations
  held a callee's ID or a marker word in one column of text (`"self"` for the
  function's own code, `"dynamic"` for a call whose callee the bytecode does
  not name). The column says so in its type, the fifth union argus ships:

  ```elixir
  type via :: callee(func: func_id) | own_code() | dynamic_callee()
  ```

  | Relation | Column | Before | After |
  |---|---|---|---|
  | `raise_source` (fact relation) | `via` | the callee's ID, `"self"` or `"dynamic"` | `{:callee, id}`, `{:own_code}` or `{:dynamic_callee}` |
  | `statem_returns_call` (fact relation) | `callee` | the callee's ID or `"dynamic"` | `{:callee, id}` or `{:dynamic_callee}` |

  A rule reads the callee by pattern (`raise_source(f, {:callee, g})`) where
  it held the words out with `!=`. No output's column is of the type, and no
  finding moves. A program that includes argus's rules can no longer name a
  constructor of its own `callee`, `own_code` or `dynamic_callee`. The
  error-handling and gen_statem extractors hand values, so their facts are
  extracted again once.
- **Breaking: a function a row names, or none, is a `some_func`.** A column
  that held a function's ID, or `""` where there is no function to name, says
  so in its type, the fourth union argus ships (`Argus.Schema.Types`,
  `Argus.Rules.Types`):

  ```elixir
  type some_func :: func(func: func_id) | no_func()
  ```

  A rule reads it by pattern (`callback: {:func, f}`, `transform: {:no_func}`)
  where it compared the column with `""`. No finding and no finding's text
  moves.

  **Public rows whose column changes type.** Before, each column below held
  text: the function's ID or `""`. After, it holds a `some_func`:
  `{:func, id}` or `{:no_func}` in a decoded row, and its id in a row of text.

  | Relation | Column |
  |---|---|
  | `shared_store_argument` (fact relation) | `transform` |
  | `decoded_bytes_value` (fact relation) | `callee` |
  | `orphan_process` (failure) | `callback` |
  | `own_spec_registered_as_worker` (structure) | `via` |

  `started_by_own_spec.via` (structure, not an output) is one too.
  `mapped_store_source.transform` stays a `func_id`: it never held `""`. A
  program that includes argus's rules can no longer name a constructor of its
  own `func` or `no_func`. `unsafe_input` reads a value now and has a sidecar.
  The shared-store and term-validation extractors hand values, so their facts
  are extracted again once.
- **Herbrand: a limit a solve stops at is confirmed, and a collision is never
  answered as a limit or a bound.** The rule is now one
  (`docs/herbrand/semantics.md`, "Bounds"): a solve in which two values share
  an id answers `{:collision, type}`, whatever else it reaches, and a limit
  or a bound is answered only by a solve that found none. The two stops the
  entry below left open are closed: the limit on the relation a recursion
  builds a limited type's values into, and a relation's own `limit`. An
  engine counts both as it solves, and the stop alone cannot say; it is
  read with the collisions the engine wrote as it stopped (see "A stop is
  read from the one solve that made it", above). Found by
  `Herbrand.ValuesGivenTest`'s property at seed 707060;
  `Herbrand.Test.GenerateValues.limited/0` generates a limit in every
  program, a relation's own among them, and `Herbrand.ValuesLimitsTest` holds
  the three places a limit sits.
- **Breaking: a site that may be none is a `where`.** A column that held an
  instruction's ID or a marker word (`""` where there is no instruction to
  point at, `"dynamic"` where a supervisor's tree is not found in the
  bytecode) says so in its type, the second union argus ships
  (`Argus.Schema.Types`, `Argus.Rules.Types`):

  ```elixir
  type where :: at(site: instr_id) | nowhere() | somewhere()
  ```

  A rule reads it by pattern (`site: {:at, id}`, `site: {:nowhere}`) where it
  compared the column with `""`, and a column of it joins no column of
  instructions without the pattern. No finding and no finding's text moves.

  **Public rows whose column changes type.** Before, each column below held
  text: the ID, `""` or `"dynamic"`. After, it holds a `where`: `{:at, id}`,
  `{:nowhere}` or `{:somewhere}` in a decoded row, and its id in a row of text.

  | Relation | Column |
  |---|---|
  | `supervisor_site` (fact relation; its `"dynamic"` is `somewhere()`) | `site` |
  | `call_chain`, `unbounded_wait`, `call_cycle_path` (blocking) | `site` |
  | `call_cycle` (blocking) | `site_a`, `site_b` |
  | `sibling_dependency` (coupling) | `supervisor_site` |
  | `dual_restart_authority` (coupling) | `start_site` |
  | `exit_target_owner` (failure) | `supervisor_site` |
  | `reply_defect` (mailbox) | `site` |
  | `teardown_touches_sibling`, `foreign_dynamic_children` (shutdown) | `site`, `supervisor_site` |
  | `foreign_children_starter` (shutdown) | `site` |
  | `permanent_child_stops_normally` (shutdown) | `supervisor_site` |
  | `terminate_path` (shutdown) | `call` |
  | `blocks_on_peer`, `deferral_defect`, `unbounded_effect_in_init` (startup) | `site` |
  | `init_lock_path`, `init_reaches_receive` (startup) | `call` |
  | `post_start_initialization` (startup) | `start` |
  | `consumer_supervisor_permanent_child` (structure) | `supervisor_site` |

  `Argus.Schema.columns(:supervisor_site)` answers `site: {:value, :where}`, a
  facts directory holds `where__at__given`, `where__nowhere__given` and
  `where__somewhere__given` beside the `source`'s given relations, and each
  analysis above declares the column `{:value, :where}`
  (`c:Argus.Analysis.output_relations/0`). Before: `["Sup", "Sup:init/1#3"]`
  and `["Dyn", "dynamic"]` in `supervisor_site`. After, decoded
  (`Argus.Facts.decode/2`): `%{mod: "Sup", site: {:at, "Sup:init/1#3"}}` and
  `%{mod: "Dyn", site: {:somewhere}}`. Among the rules' own relations the
  request sites of `clientlib/calls` (`sync_request_at`, `async_request_at`,
  `site_request`, `site_clause`), `global_path`, an `Escape`'s `first` and
  each analysis's `*_or_empty` relation hold one too.

  **For a reader of rows.** `Argus.analyze/3`, `Argus.FlowLog.run/3` and a
  `finding/2` or `evidence/2` callback are handed the value.
  `Argus.Findings.at_site/2` and `at_site_in_func/3` take a `where` beside the
  text they took and match its constructor (an instruction anchors there,
  none at the fallback), `at_where/1` is the anchor of a `where` alone, and
  `Argus.Findings.Rows.sort/1` orders rows as their text ordered them. An
  evidence relation joins a finding's `where` by the instruction it holds
  (`rpc_infinity_caller`'s `site`, `init_lock_path`'s `lock`). The generic
  rendering of a row shows a `where` as the text it stood for.

  **What to change.** A program that reads one of these columns matches the
  constructor; one that declares a union of its own names no constructor
  `at`, `nowhere` or `somewhere` once it includes argus's rules (a
  constructor's name is one type's in a program). A facts directory made
  before holds text where an id is read: extract it again, or compare the two
  with `mix argus.facts diff --renaming` and a `where` spelled as the text it
  was (`fn {:at, site} -> [site]; {:nowhere} -> [""]; {:somewhere} ->
  ["dynamic"] end`).
  Programs whose text moves have their plan pins recorded again: the nine
  analyses that hold a `where` (`blocking`, `coupling`, `ets`, `failure`,
  `mailbox`, `races`, `shutdown`, `startup`, `structure`).
- **Breaking: what closes a failure's span is a `span_end`.** The handler-end
  columns held an instruction's ID, `""`, and in `unhandled_failure` a wrapper
  function's ID. They hold a union of the schema's:

  ```elixir
  type span_end :: ends_at(site: instr_id) | unended() | wrapper(func: func_id)
  ```

  | Relation | Column | Before | After |
  |---|---|---|---|
  | `bare_rescue`, `try_call` (fact relations) | `guard_end` | the ID, or `""` | `ends_at(id)`, `unended()` |
  | `catch_class` (fact relation) | `span_end` | the ID, or `""` | `ends_at(id)`, `unended()` |
  | `unhandled_failure` (failure) | `span_end` | the ID, `""`, or a wrapper's function ID | `ends_at(id)`, `unended()`, `wrapper(func)` |
  | `handling_site` (failure), `partial_noproc_catch` (blocking) | `guard_end` | the ID, or `""` | `ends_at(id)`, `unended()` |

  A facts directory gains `span_end__ends_at__given`, `span_end__unended__given`
  and `span_end__wrapper__given`. `Argus.Findings.at_end/1` is the anchor of
  one (the instruction's where it ends at one, the empty anchor otherwise, as
  the text gave). No finding and no finding's text moves. A reader matches the
  constructor; a program of a caller's own names no constructor `ends_at`,
  `unended` or `wrapper`. The plan pins of `blocking`, `ets`, `failure` and
  the other programs that read `catch_class` or `try_call` are recorded again.
- **What makes a message is a `step_from`.** `produced` and `enters`
  (`clientlib/runs`) held a clause function's ID in `from`, or the word
  `"start"` or `"again"`. The column is a union declared beside them,
  `step_from :: from(func: func_id) | again() | start()`, and a rule that
  reads the function matches `{:from, h}`. No fact relation and no output
  holds one, and no row of either moves. A rule module of a caller's own that
  reads `produced` or `enters` matches the constructor, and names no
  constructor of its own `from`, `again` or `start`. The plan pins of
  `coupling` and `mailbox`, the two programs that reach the relations, are
  recorded again.
- **`mix argus.facts diff` reads a column as text where a directory holds no
  value of its type.** A directory was taken to hold values as soon as it
  had any given relation, so one written after a source was a value and
  before a site was a `where` had its site's text read as ids, and the diff
  failed on the first (`Argus.Facts.Diff`). Which columns a directory holds
  as values is decided a type at a time, by whether it has a file for one of
  the type's given relations: the comparison a change that makes a column a
  value's is gated by, once a first type has shipped.
- **Breaking: a *source* is one column that holds a union value.** Where a
  value comes from inside one function was two columns of text in every
  relation that named one, a kind and a payload (`var_kind`, `var`). It is one
  column, `source`, of the first union type argus ships
  (`Argus.Schema.Types`, `Argus.Rules.Types`):

  ```elixir
  type source ::
         param(pos: symbol) | result(call: instr_id) | reply(call: instr_id)
         | load(load: symbol) | term(term: symbol) | process(process: symbol)
         | table(table: symbol) | name(name: symbol) | literal(value: symbol)
         | dictionary(key: symbol) | self() | remote(site: instr_id)
  ```

  A rule reads it by pattern (`source: {:param, k}`), and a kind that is no
  constructor is an error where it was a string no row had.

  **Public rows that change shape.**

  | Relation | Before | After |
  |---|---|---|
  | `var_process` (the points-to stage's) | `(func, var_kind, var, process)` | `(func, source, process)` |
  | `var_table` (the points-to stage's) | `(func, var_kind, var, table)` | `(func, source, table)` |
  | `call_arg_var` | `(id, caller, callee, arg_pos, via, var_kind, var)` | `(id, caller, callee, arg_pos, via, source)` |
  | `return_var` | `(func, var_kind, var)` | `(func, source)` |
  | `field_store`, `field_load`, `term_update_base`, `table_use`, `dictionary_put`, `unmodeled_use`, `task_operation_var`, and `process_call_var`, `process_message_var`, `process_register_var`, `process_send_var`, `process_signal_var`, `process_probe_var` | the last two columns `(…, var_kind, var)` | one column `(…, source)` |

  `Argus.Schema.columns/1` and `Argus.Staged.columns/1` answer the column as
  `{:value, :source}`. In a row of text (a `.facts` file, a program's raw
  output, `Argus.Pipeline.extract/2`'s rows) the column holds the value's id, a
  decimal number, and the rows the ids stand for are the *given
  relations* beside it, one for each constructor (`source__param__given(id,
  pos)`, …, `source__self__given(id)`; `Argus.Values.given/1`). Before:
  `["M:f/1", "param", "0"]`. After: `["M:f/1", "4606677714655083480"]` with
  `["4606677714655083480", "0"]` in `source__param__given`, which
  `Argus.Facts.decode/2` reads as `%{func: "M:f/1", source: {:param, "0"}}` and
  `Argus.Values.decode/2` as `["M:f/1", {:param, "0"}]`. The old kind strings
  are the constructors' names; `"self"` held the payload `"self"` and
  `{:self}` holds none.

  **Per-module extraction names how values are written.**
  `Argus.Pipeline.run/3` and `extract/2` hand values without being asked, as
  the graph does. `extract_module/2`, `extract_data/2` and `extract_prepared/2`
  never default it: without `values:` (`values: []` for salt 0 at 64 bits) the
  term-flow producer's step fails, and says so in `extraction_error`, where it
  wrote rows of text before.

  **What to change.** A reader of rows decodes them (`Argus.Facts.decode/2`,
  with the given relations in the map it is handed) and matches the tuple. A
  program that reads one of these relations is a rule module that includes
  argus's own, so that the type is declared (`{:rules, module}`); `.dl` text
  is refused the relation by name. A facts directory made before holds text
  where an id is read: extract it again.

  Derived relations inside the rules follow (`var_points_to`, `hands`,
  `var_value` and the other relations of the points-to and values stages hold
  one `source`); `reads_name` holds the source and the name it spells;
  `name_kind` and `traced_kind`, the tables of kinds, are gone. One rule's
  text is narrower and its rows the same: blocking's `starts_an_instance`
  negates `process_register_var` at a start's own site for the `process`
  source the start writes there, where it named the payload of any kind.

  `Argus.Extractors.TermFlow` hands the values; the pipeline writes ids and
  given rows as it does for any producer that hands one. A shipped program
  that holds a `source` has a sidecar (`points_to.values`,
  `analyses/shutdown.values`, …); one that reads none (`stage0`, `arguments`,
  `analyses/structure`, …) has none. Every program is lowered to take its
  given values as checked, so a program that only passes a source on reads no
  constructor's rows. No finding and no finding's text moves.
- **Tools show and compare a source as its value.**
  - `Argus.Facts.decode/2` decodes a stage's relation that holds a value
    (`var_process`, `var_table`) as it does a fact relation.
  - `Argus.Analysis.extract_facts/3`'s directory holds the given relations and,
    with them, the rows of the values the points-to stage built, so a program
    or a reader over the directory finds a row for every id.
  - `mix argus.debug` and the explorer show a column that holds a value as its
    constructor's term (`param("0")`, `self()`), for a fact relation, a
    stage's relation, an output and an intermediate relation a probe exposes,
    and `--where source='param("0")'` filters on it; `describe` names the
    type. A bundle's `bundle.json` gains `values` (the valued columns of the
    program's relations) and a field's `value`. A bundle's solve checks its
    facts' values and refuses a collision as any solve does. A bundle holds
    its program as the one file it ships as, so `source` finds a relation's
    rules there, and no component: a shipped program's components are
    instantiated where it is lowered.
  - `mix argus.facts diff` compares a stage's valued relation as its values
    spell (`Argus.Facts.Diff`), and `mix argus.flowlog bench` checks a
    directory's values before it measures a program that takes them as checked.
- **Breaking: the shipped `.dl` tree is one self-contained file for each
  program, and is the engine's input only.** `Argus.Rules.tree/1`, and so
  `Argus.Dl.root/0` and `Argus.Dl.Embedded.files/0`, hold `analyses/<name>.dl`
  for each built-in analysis and a file for each stage program
  (`stage0.dl`, `arguments.dl`, `points_to.dl`, `points_to_selective.dl`,
  `points_to_field_insensitive.dl`, `values.dl`, `values_unknown.dl`): the
  program linked and lowered whole, written as one text that includes nothing.
  The files of library modules are gone (`base.dl`, `layer2.dl`, `priors.dl`,
  `project.dl`, `types.dl`, `clientlib/*.dl`, `staged/*.dl`, an analysis's
  parts), and with them `staged/stage0.for_stage0.dl` and its like;
  `Argus.Rules.module/1` answers for a program's file alone.

  Why: a program that holds union values is lowered whole. Which of a type's
  constructors a program reads, and where it builds a value, decide the text
  of every module it links, so a library module has no one text for another
  program to `.include`.

  **What to change.** A `.dl` file of your own that includes a file of
  argus's tree no longer finds it. Write the program as a rule module that
  includes argus's rule modules, and hand argus the module:

  ```elixir
  defmodule MyApp.Rules.Unused do
    use Herbrand.Rules

    include Argus.Rules.Clientlib.Imports

    relation unused(func: func_id)
    output unused

    rule unused(f) do
      function_def(func: f, exported: 0)
      not call_edge(_, f)
    end
  end

  Argus.analyze(modules, {:rules, MyApp.Rules.Unused})
  ```

  `{:rules, module}` is taken wherever `{:custom, path}` is
  (`Argus.analyze/3`, `Argus.Analysis.run_rules/3`, `extract_facts/3`,
  `input_relations/2`, `Argus.Debug.capture!/4`, and `mix argus.debug capture
  MyApp.Rules.Unused DIR`): the module's program is lowered whole and written
  under the blob store, once for each text of it
  (`Argus.Analysis.Catalog.written/1`), and the graph gives it its rows from
  the facts and from the stages it reads, union values among them.
  `Argus.FlowLog.write/3` writes the same file where you name it.

  A `.dl` text file is still a program (`{:custom, path}`) when it is
  self-contained: it declares the relations it reads itself (`.decl
  function_def(func: symbol, ...) mutable` and `.input function_def`, the
  columns as `Argus.Schema.columns/1` lists them). It cannot read a relation
  that holds union values: a solve of one answers `{:error, {:valued_relation,
  relation, path}}`, which says to write a rule module
  (`Argus.Analysis.valued?/1`).
- `Argus.Dl.Program.declared_digest/2` counts the declaration of an input
  relation only where the program loads it, in any file of the program
  (`Argus.Dl.Program.inputs/1`), where it did so for a file of declarations
  alone: a shipped program's file declares every fact relation itself now.
  A relation added to the schema still moves no program's digest. The digest
  of every program moves once with this (the files are other files), so
  engines are built and solves run again once; no FlowLog plan moved. A
  caller's `.dl` file that declares its own inputs is counted so too.
- **The host answers for the values a checked program is given.** A program
  lowered `given: :checked` does not look for two given values under one id,
  so whoever gives it rows does, once, where each program that held a value
  read every constructor's rows to look:
  - on the query graph, the new query `values_checked({program, type})` holds
    each given relation of a type the facts declare to one row for each id
    (`Argus.Values.collided/1`), and a solve of a program whose plan lists the
    type (`t:Argus.FlowLog.Values.plan/0`'s new `checked`,
    `Argus.FlowLog.Values.checked/1`) demands it before it reads a row,
    whether or not it reads a given relation. Such a program is also held to
    the facts' salt and width where it reads none of their given rows;
  - rows of one constructor that two stages each wrote are held to one row for
    each id where a program reads both stages, also when it reads neither's
    rows of it;
  - over a facts directory, `Argus.FlowLog.run/3` checks the directory's given
    relations before each solve of such a program
    (`Argus.FlowLog.Values.check_dir/2`).

  Each answers `{:error, {:value_collision, type, {salt, bits}}}`, as a solve
  that looked does. `Argus.Rules.tree/1` lowers the shipped programs
  `given: :checked` and writes no sidecar for a program that declares a type
  and holds no value of it (`Argus.FlowLog.Values.holds?/1`); nothing shipped
  holds a value yet, so the shipped tree is the same bytes. **A sidecar
  written before is to be written again**: `Argus.FlowLog.Values.read/1`
  requires the plan's `checked`.
- A facts directory holds union values whole. `Argus.Analysis.extract_facts/3`
  writes the given relations of the schema's types beside the schema's
  relations and checks them first; a stage's solve into a directory, from the
  graph (`Argus.Run`) and over the directory itself (`Argus.Analysis.derive_*`),
  hands the rows of the values it publishes on with them
  (`Argus.FlowLog.Values.hand_on/3`, which now also takes a function from a
  constructor's relation to the rows written of it).
- **A rule module is a custom program: `{:rules, module}`.** Wherever a
  program of a caller's own is named by its file (`{:custom, path}`:
  `Argus.analyze/3`, `Argus.Analysis.run_rules/3`, `extract_facts/3`,
  `input_relations/2`, `Argus.Debug.capture!/4`), a rule module
  (`Herbrand.Rules`) is named by itself, and `mix argus.debug capture` takes a
  rule module's name. The module's program, which may include argus's own
  rule modules, is linked and lowered whole, to take its given values as
  checked as the shipped programs do, and written with its sidecar under the
  blob store, in a directory named by what was written
  (`Argus.Analysis.Catalog.written/1`, `written_each/1`). The graph then keys
  and routes it as any program's file: its given rows come from the facts and
  from the stages it reads. A module that is no rule module, or that the
  lowering refuses, is `{:error, {:rules_not_written, module, reason}}`.
- A program with no sidecar (`.dl` text) that reads a relation holding union
  values is refused by name, on the graph and over a facts directory
  (`Argus.Analysis.run_rules/3`): `{:error, {:valued_relation, relation,
  path}}`, where it would have read ids it has no rows for
  (`Argus.Analysis.valued?/1`). Nothing shipped holds a value yet.
- `Argus.FlowLog.write/3` and `Argus.FlowLog.solve/3` take a rule module
  (`Herbrand.Rules`) where they took a linked program: the module is the
  program linked from it, so a caller's own program is `Argus.FlowLog.write(
  MyApp.Rules.Unused, path)` with no call into the linker.
- `Herbrand.Dl.Printer` writes a bit operation as a rule module spells one
  (`band(a, 15)`, `bor`, `bxor`, `bshl`, `bshr`, `bshru`), where it refused a
  file that held one ("no spelling for this BinOp"). A lowered program that
  computes ids with them prints back as rule modules.
- **Herbrand: an id says its value's constructor.** The id of a value of a
  union type with several constructors carries the constructor's place among
  the type's, as declared and counted from 0, in its low bits (as many as tell
  the constructors apart, `Herbrand.Values.Schema.tag/2`), and the hash's bits
  above them (`Herbrand.Values.identify/3`, `tag_mask/2`, `place_of/2`):
  `(hash("source.result", c) band 0xFFFFFFFFFFFFFFF0) bor 1`. A type's only
  constructor and a list are as they were. What it buys, lowered for FlowLog
  (`Herbrand.Pass.Constructors`): `s != {:param, _}` and a term taken apart
  that reads no field (`s = {:result, _}`) are arithmetic on the id and read
  no relation, at any level and inside a recursion; the relation
  `type__constructor__other` and the relation of a type's ids that looked for
  two constructors under one id are gone, since two constructors never share
  one. **Every id of such a type changes**: rows written with ids before are
  to be written again, and two programs that exchange ids declare a type's
  constructors in one order (`Herbrand.Values.handed/2` answers `{:declared,
  type}` otherwise; `t:Argus.FlowLog.Values.declared/0` carries the place).
  `Argus.Values` computes the same ids. `docs/herbrand/semantics.md`,
  "Identity".
- **Herbrand: a value is built once for each row of the atom that binds it.**
  Where one positive atom of a rule's body, outside the recursion the rule's
  head is in, binds every variable of a term the head builds, the
  constructor's row is derived by a rule of its own from that atom alone, at
  the atom's level, and the rule that holds the value only computes its id; two rules that build one constructor's values from
  one atom's rows share the rule. A rule of a recursion then builds nothing
  inside the recursion, and the constructor's relation stays outside it. The
  value is built for rows of the atom the rest of the body may not hold, which
  changes no answer (a constructor's row is read only by the id of a value
  some row holds) but is another lowered text, more rows in a constructor's
  output, and a value that can share an id with another. A type with a
  `limit:`, a list, and a term whose variables only an atom of the rule's own
  recursion, of a lattice relation or of one with a preference binds are built
  where their rule derives, as before.
- **Herbrand: a program can take its given values as checked.** `given:
  :checked` among the constructor pass's options
  (`t:Herbrand.Values.given_option/0`; `Herbrand.Pass.lower/3`,
  `Herbrand.FlowLog.prepare/2`'s `values:`) says that whoever gives the
  program its values answers for two of them under one id. The lowered program
  then reads a constructor's given rows only where it needs the rows (it
  builds values of that constructor, takes one apart, writes one out, or
  counts them) and holds to one row for each id only the constructors it
  builds values of; one that builds none has no `herbrand__collision` output
  (`Herbrand.Values.Boundary`'s `collision` is `nil`, its new `checked` is
  `true`, and `given` names only the inputs that are read).
  `Herbrand.Values.encode/2` checks every value it encodes for such a program
  and answers `{:collision, type}` itself, as `Herbrand.FlowLog.inputs/2` then
  does; `Herbrand.Values.collided/1` is the same check over given rows written
  another way. The default, `given: :unchecked`, is the lowering as it was.
  The argument that no collision goes unanswered is in
  `docs/herbrand/semantics.md` ("Who answers for given values"), and
  `Herbrand.ValuesGivenTest` holds generated programs to it at ids of a few
  bits: an answer is the definition's rows or a collision.
- **Herbrand: a term a rule only compares is held apart from the values a
  solve holds.** A term of constants that a rule's body writes (`source:
  {:param, "2"}` as an atom's argument, positive, negated or counted, alone or
  inside another term) and any term on a side of `!=` that no row holds was
  lowered to its id and compared, and nothing answered for it: under the id of
  a given or built value of its constructor a rule read that value as the
  term, and the solve answered rows the definition does not give, with no
  collision. That was so however the program was lowered, `given: :checked`
  or not, and never at 64 bits in anything observed: a generated program at
  ids of five bits found it. Now such a term's id and fields are a row of
  `type__constructor__compared` (a fact for a term of constants, a rule of the
  body that binds it for a computed one), which nothing reads but new rules of
  `herbrand__collision`: the term against the rows of its constructor, two
  terms a rule compares with each other, and a compared list's cell under the
  empty list's id. The constructor's own relation gains no row, so no output,
  count or limit moves. A program lowered `given: :checked` reads the given
  rows of a constructor it compares a term of (`Herbrand.Values.Boundary`'s
  `given` names it, and its `collision` is set). A term of a constructor with
  no field is that constructor's one value and gets nothing.
  **Lowered text and digests change** for a program with such a term, and its
  answers do not; of the shipped programs only `analyses/failure.dl` moves (one
  declaration, one rule, two facts for `RemotePids`' two parameter positions).
  The argument is rewritten to name every way a value enters a solve
  (`docs/herbrand/semantics.md`, "Identity"; `Herbrand.Pass.Constructors`,
  "Given values checked ahead of the solve").
  `Herbrand.Test.GenerateValues` writes such terms in two programs of three,
  and `comparing/0` makes programs that do nothing else, for which
  `Herbrand.ValuesGivenTest` shows that each place a term stands in is told
  from an unheld one at ids of one to three bits.
- **Herbrand: a type's limit that only two values under one id reach is a
  collision, not a bound.** Two values under one id make a join on the id hold
  for a pair the definition keeps apart, and what the rule then builds was
  counted against its type's `limit:`: the solve stopped at the limit and
  answered `{:bound, type}` where the definition has rows, checked or not,
  before the collision could be read. The relation that counts a type's values
  (`type__ids`) now holds nothing in a solve that finds a collision, so that
  solve ends and answers `{:collision, type}`. The count is read into
  `herbrand__bound` by a rule that derives nothing (it was read into
  `herbrand__collision` so), so a program whose only values are given and
  checked has no collision output for a limited type
  (`Herbrand.Values.Boundary`'s `collision` is `nil`, its `bound` is set).
  **Lowered text changes** for a program with a `limit:` on a type; argus
  ships none. Not reached by this: a limit on the relation a recursion builds
  a limited type's values into, and a relation's own `limit`, stop a solve
  before it can look for a collision (`docs/herbrand/semantics.md`, "Bounds").
  Found by `Herbrand.ValuesGivenTest`'s property at seed 22.
- **Herbrand: a value is built ahead of its rule only for a constructor a
  recursion takes apart.** Building a value once for each row of the atom
  that binds it (above) keeps a constructor's relation outside a recursion
  that joins it. Where no recursion reads the constructor's relation, nothing
  joins it while it grows, and the rule built ahead held a value for every
  row of the binding atom where the rules that hold one derive few: a site
  built from every call of a program for the handful a finding points at. So
  a value is built ahead only where some rule with its head in a recursion
  reads the constructor's relation (a pattern that names a field; a test of
  the constructor alone, `{:result, _}`, reads the id and no relation); any
  other is built where its rule derives, the constructor's row beside the
  rule's own, at the rule's level. No answer changes. **Lowered text
  changes** for a program that builds a value of a constructor no recursion
  takes apart: fewer rules, fewer rows in such a constructor's relation and
  output, and a level's relation for each level a rule builds at. Of argus's
  programs five move, and their plan pins are recorded again: the three
  points-to programs (a `table` source's rows are built with the two rules
  that hold one), `failure` (a `result`) and `shutdown` (a `load`).
- **Herbrand: a variable only another alternative of an `or` read is `_`.** A
  rule that holds a term is lowered an alternative at a time, and a variable
  of a positive atom that only one alternative compared was named once in
  the others. FlowLog reads that as it reads `_`; a rule module printed back
  from the lowered text warned of it (`Herbrand.Dl.Printer`). Such a variable
  is written `_`, as is any variable the lowering leaves named once in a
  positive atom. No shipped program's text moves.
- Union values can travel from a producer through fact files and the stage
  graph. Nothing argus ships hands one: no relation of `Argus.Schema` has a
  column of a union type, and no fact, row or finding moved. The design is
  `docs/design/union-values.md`.
  - **Types and columns.** `t:Argus.Schema.field_type/0` gains `{:value,
    type}`; `Argus.Schema.types/0` (from `Argus.Schema.Types`, empty) and
    `Argus.Schema.valued/0` list the schema's union types and the relations
    with a column of one. `mix argus.gen.rules` declares a union type in
    `Argus.Rules.Types` (`Mix.Tasks.Argus.Gen.Rules.print/2`).
  - **Producers.** An extractor outside argus may declare relations and union
    types of its own (the optional `c:Argus.Extractor.declarations/0`), and
    hands a value (`{:at, site}`) where a column is declared of one. The
    pipeline writes its id and its constructors' given rows
    (`type__constructor__given`) among the extractor's rows
    (`Argus.Values.encode/3`); `Argus.Pipeline.run/3`, `extract/2` and
    `extract_module/2` take `values: [salt: n, bits: n]` (for `run/3` and
    `extract/2` defaulted when the schema declares a type; for the calls
    the graph makes for each module and function, asked for or not at all). `Argus.Values` is
    the types, the ids, and the reading back; `Argus.Facts.decode/2` takes the
    extractors whose declarations the facts hold and decodes a value column
    to the value.
  - **The graph.** A program that is given a constructor's rows is given the
    facts' rows of it together with those each stage it reads wrote
    (`Argus.FlowLog.Values.handed/2`; the new query `stage_values`). New
    inputs: `value_ids`, the salt and width the facts' values are written
    with (`Argus.Graph.set_value_ids/2`), and `extension`, producers and
    stages of a session's own (`Argus.Graph.extend/2`,
    `Argus.Graph.Extension`), which is what the tests of the routing run on.
    A stage's value has a `values` key when its program holds values, and no
    such key otherwise. New errors of a solve, described by
    `Argus.FlowLog.describe_error/1`: `{:value_ids, {salt, bits}, {:facts |
    stage, {salt, bits}}}` for a program lowered otherwise than what it
    reads, and `{:value_declared, type, stage}` for a type two programs
    declare apart. A collision is still an error and nothing lowers again on
    its own; the design note says what that would take.
  - **A facts directory.** `Argus.FlowLog.Values.hand_on/3` puts a solve's
    constructor rows with the given rows a directory holds, for a chain of
    programs solved over one directory.
  - **Comparing.** `mix argus.facts diff` and `mix argus.flowlog bench
    --against` compare a relation that holds values as the values spell, by
    a renaming (`--renaming FILE`, `Argus.Values.Renaming`; `mix argus.facts
    diff` also takes `--extractor MODULE`). `Argus.Facts.Diff.compare/3`
    takes `renaming:` and `extractors:`, answers `given` (the given
    relations read and not compared), and two new errors (`{:unspelled,
    relation, why}`, `{:values_collide, dir, why}`); `Argus.FlowLog.Bench.measure/3`
    takes `renaming:`, and measures a program with a sidecar as it was
    written. Without values in a directory or a program, both answer as they
    did.
  - **A sidecar's plan** (`t:Argus.FlowLog.Values.plan/0`) holds what each
    constructor's columns are declared as, for each constructor and each
    given input: a sidecar written before this is written again by whoever
    lowers its program.
  - **Keys.** Every producer's code changed, so every module is extracted
    again once. A producer's rows depend on `Argus.Schema.types/0` (the read
    `types`) only where a run hands values (`values:`), or the producer
    declares types of its own: no key of a run without them gained a read.
- A program that holds union values or lists can be solved on the query
  graph and over a facts directory. `Argus.FlowLog.write/3` writes a Herbrand
  program where `{:custom, path}` names it: its FlowLog text, and beside it
  its *sidecar* (`Argus.FlowLog.Values.sidecar/1`, the program's name with
  the extension `.values`), which holds what reads a solve of it back as
  plain data (`t:Argus.FlowLog.Values.plan/0`), so that no query of the
  graph reaches Herbrand's code to read one. `Argus.Rules.tree/1` writes the same file
  for a shipped program that holds values, and takes how values are lowered
  to ids (`values:`, a salt for every program of the tree); no shipped
  program holds one, and the shipped tree is byte for byte what it was. For
  a program with a sidecar, `Argus.analyze/3`, `Argus.Analysis.run_rules/3`
  and `Argus.FlowLog.run/3` answer the program as it was written: a column
  of a union type holds the value (a tuple of the constructor's name and
  its fields), not the id the engine held, and the relations the lowering
  added (each constructor's rows, `herbrand__collision`) are not answered.
  A solve whose `herbrand__collision` output holds a row has no answer:
  `{:error, {:value_collision, type, {salt, bits}}}`, on the graph a failed
  solve like any other (not kept, and everything that reads it fails with
  it), described by `Argus.FlowLog.describe_error/1`. Nothing lowers again
  on its own: the remedy is another salt (`values: [salt: n]`), which the
  message names. `{:error, {:value_bound, type}}` is a list built past its
  type's `max:`.
- `Herbrand.Values.handed/2` says what one lowered program's solve hands
  another's that reads its outputs as inputs: for each constructor the
  reader is given rows of, the output of the first program that holds that
  constructor's rows. The rows serve the reader as they are written (an id
  is computed from the type's name, the constructor's and the contents), and
  a property holds a reader solved over them to the same reader solved, as
  written, over the values themselves. Two programs lowered with another
  salt or width, or that declare a constructor apart, are refused
  (`{:ids, from, to}`, `{:declared, type}`). `Herbrand.Values.refused/2`
  reads a solve's collision and bound outputs alone and says whether the
  solve has an answer to hand on; `decode/2` answers as it did.
- An instruction ID is opaque past the extractors, and the findings no longer
  read one's text. `Argus.Sites` is where an instruction is looked up: a
  module's table (`Argus.Sites.table/2`: each function and how many
  instructions it holds), a program's (`routed/2`, which sends an ID to the
  tables whose least and greatest ID bracket it), or, for rows with no
  program behind them, the ID's own spelling (`spelled/0`). The query graph
  keeps a table for each module (`site_table`, with `site_fences` for the
  program; `Argus.Graph.Sites`), holding no line, and a `findings` query
  anchors by them. `Argus.Findings.build/3` and
  `Argus.Findings.Build.build/3` take the table as their last argument;
  `build/2` reads each ID as it is spelled, as before, which is what an
  embedder that solved rows itself has to go by.
  `Argus.Findings.Anchor.at_instr/2` anchors by a table given to it, and
  `at_instr/1`, `elsewhere/2` and a relation's `earliest:` column read the
  table of the build they run in (`Argus.Findings.Scope`).
  `Argus.Lines.from_facts/2` takes a table too, and a line table holds the
  one it was built with (`:sites`). A function ID is still read as it is
  spelled.
- New fact relation `instr_at(id, func, index)`: where each call instruction
  (each `local_call`, `remote_call` and `bif_call`) stands in its function.
  A rule that orders two sites of one function compares their `index`.

- A relation can be declared demanded: `relation site_request(func: func_id,
  site: instr_id), demand: site_demand(func)` derives `site_request` only for
  the functions `site_demand` holds (`Herbrand.IR.Relation`'s `demand`). It
  means every rule of the relation read with the demand relation's atom in
  its body, over the head's values in the key columns; a head's value that
  is neither a variable nor a constant is asked for through a variable and an
  equality, and a fact holds where its key is asked for. The demand relation
  is an ordinary relation of the same scope (the top level, or one
  component, where each instance has its own), and nothing is asked for that
  no rule asks for: no rule is made for it. The checker, the reference
  engine and everything else that reads a program's names
  (`Herbrand.Program.instantiate/1`, `manifest/1`) read the rules with their
  guards; lowered for FlowLog the atom is written ahead of each rule's body
  (`Herbrand.Pass.Demand`, feature `:demand`, the first pass), which is the
  rule an author wrote by hand. New diagnostics: `H170` a demand relation
  that is not declared in the relation's scope; `H171` a key that is not the
  demand relation's (a column the relation does not have, the wrong number,
  another kind of value); `H172` a demanded input, a relation that demands
  itself, a lattice or witness key, a demand relation with such a column or a
  preference, and a demanded member that an instance gives a relation; `H173` a rule that cannot be read with its guard (several
  heads that take different guards, a component's rule of a relation the
  component does not declare); and the warning `H174`, a rule that writes
  its relation's guard itself beside other literals. A demand relation may be
  inline. A rule module's own checks leave a key's
  variable to the guard: a head variable that only a key column names is
  neither unbound nor used once. `Herbrand.Program.instantiate/1` answers
  two more things: each relation's `demand`, and `unguarded`.
- `Herbrand.Lint.copies/1` names the relations of a linked program that only
  copy another's rows: each could be declared `inline: true` with no reader
  the wiser, where as declared an engine computes and keeps it. A project's
  lint, or a report, starts from it. Nothing is made inline unasked: an
  inline relation cannot be asked for by name, which is its author's to
  choose.
- `Herbrand.Values.encode/2` computes a value's id once for each different
  value of a type the inputs hold, where it hashed the value again in every
  row it stood in. The answer is the same, byte for byte; an input of 550
  thousand rows over 26 thousand function-like values encodes in about two
  fifths of the time. `encode/3` takes `memo: false`, which computes every
  id where the value stands and is what the memo is held to.
- The `:herbrand` compiler reports a relation name that two rule modules of
  a project declare at their top level (`H160`), at the later declaration
  with the first as a label, even where no program includes both modules and
  so no link sees the two together. `Herbrand.Program.check_project/1` runs
  the check, which is `Herbrand.Program.declared_twice/1` over the rule
  modules the project's programs are linked from. A component's members are
  not counted.
- A rule module can declare a closed type: `type restart ::
  one_of("permanent", "transient", "temporary")`, a subtype of `symbol` that
  lists its members (`Herbrand.IR.TypeDecl`'s `members`). The checker holds
  every string a program writes where the type is held to the members, and
  names the nearest one: `H150`, in an atom, a head, a fact, a term, a
  record, under a cast to the type, or compared with a value of it. `H151`
  is a closed type that is not declared whole. Nothing changes after the
  check: lowered for FlowLog the type is declared without its members
  (`Herbrand.Pass.Closed`, feature `:closed`), which is `.type restart <:
  symbol` in the text, so the lowered program is the one its text spells, no
  row changes, and an input's rows are not held to the members. A plain `symbol` variable reaches a column of the type
  through `as`, as for any subtype.
- A positive atom of a rule's body takes a record pattern where its relation
  holds a record: `decides_write(row: {table, _, key})`, nested too. It is
  the variable and the equality an author wrote before (`decides_write(row:
  row)` and `row = {table, _, key}`), made by `Herbrand.Rules` with a name
  the rule has not used, so the IR and every pass are as they were. A negated
  atom and a counted one only test, and still take none.
- A rule can say a value is not of a constructor. `s != {:param, _}` holds
  where `s` is none the term spells: of another constructor, or of the
  term's own with a field that is not what the term gives it
  (`s != {:part, site, _}`). The term is a constructor's, its `_` stand as
  fields of constructors and components of records at any depth, and the
  other side holds none; `H033` is still a `_` beside `!=` anywhere else (in
  a list, on both sides) and now says so. The reference engine reads the
  test from that definition; lowered for FlowLog it is the disjunction of
  the matches that say it (a union is closed), so nothing is negated and the
  test stands inside a recursion (`docs/herbrand/semantics.md`, "Terms").
  A variable is of another constructor where its id says so ("an id says
  its value's constructor", above), so a rule is not written out once for
  each other constructor: a rule holding three values apart from a type of
  twelve constructors was 1,331 rules lowered and is one, of three tests.
- An instance of a component can be given relations for its members where it
  is made: `instance walk = Reach, edge: calls, seed: entry`
  (`Herbrand.Rules.instance/2`, `Herbrand.IR.Init`'s `bindings`). A binding
  is the rule `walk.edge(from, to) :- calls(from, to)`, a variable for each
  of the member's columns, and is checked as that rule; what is wrong with
  the binding itself is said at the instance (`H140` a member the component
  does not declare, `H141` a relation that is not declared, `H142` the two of
  different widths, `H143` a member the component derives itself).
  `Herbrand.Program.binding_rules/2` answers the rules an instance's bindings
  stand for, from the component's statements as
  `Herbrand.Program.component_members/1` lists them. A new pass,
  `Herbrand.Pass.Bind` (feature `:bindings`), leaves each binding as its rule
  for an engine that keeps components as written; where a pass instantiates
  the components, a member that a binding alone fills is read as the relation
  it is given, and is no relation of the lowered program: nothing can ask for
  it by name.
- A relation with a preference may be derived inside a recursion where what
  decides each group is below the recursion (`Herbrand.Pass.Decided`): each
  earlier tier's rule is literals of the later rule's body and a condition
  that reads no relation of the recursion and shares only grouping columns
  with the rest. Such a relation is read as the negation an author would
  write by hand (`not r__decided<n>(group)` in the later rule), which is its
  meaning there (`docs/herbrand/semantics.md`, "Preference"). `H074` is now
  only a preference in a recursion that does not fit, and says which two
  tiers are in the way and why. Programs whose earlier tier reads no
  recursion at all, which `H074` refused, are accepted. A relation
  `r__decided<n>` declared beside such an `r` is `H090`.
- The calls argus knows by name are tables of facts, and what they mean of a
  call is rules. `Argus.Extractors.ApiCalls` and `Argus.Extractors.Sockets` are
  gone. In their place `Argus.Extractors.Arguments` writes what each call is
  handed and nothing about what is interesting: `arg_term`, `arg_param`,
  `arg_result` and `arg_cells` for every argument of every call, `apply_site`,
  the terms taken apart (`term_element`, `term_size`, `term_tail`, `term_fun`,
  `atom_name`, `integer_text`) and a closure's captured parameters
  (`closure_param`, `closure_param_origin`). The tables are the facts of
  `Argus.Rules.Clientlib.ApiTables` and `Argus.Rules.Clientlib.SocketTables`,
  which a package extends by stating facts of the same relations, and the arguments stage
  joins the two (`Argus.Rules.Clientlib.ApiCalls`,
  `Argus.Rules.Clientlib.SocketCalls`). The relations the two extractors wrote
  keep their names, columns and rows, and are now outputs of the arguments stage, not
  facts: `sync_call`, `sync_call_timeout`, `sync_call_site`, `async_cast`,
  `async_cast_site`, `supervisor_call`, `unsafe_atom_creation`,
  `unsafe_deserialization`, `unsafe_decompression`, `code_execution`,
  `rpc_call`, `rpc_target`, `rpc_timeout_param`, `rpc_arity`, `rpc_callee`,
  `rpc_mfa_param`, `global_register`, `global_operation`, `node_operation`,
  `distributed_store_operation`, `socket_active`, `socket_options_arg` and
  `socket_wait`. A facts directory read by a program of your own needs the arguments stage
  derived before it reads one of them (`Argus.Analysis.derive_arguments/2`), and
  an `extractors:` list that named either extractor names
  `Argus.Extractors.Arguments` and `Argus.Extractors.CallVerdicts` instead. A
  directory built by hand that states one of these relations itself keeps what
  it states: `Argus.Analysis.run_rules/3` derives only the stage's relations
  the directory has no file for (`derive_arguments/2` with `keep: true`).
  Three things differ:
  - Where one of these relations says `dynamic` or leaves a value unknown, the
    `imprecision` row it recorded is a row of `call_imprecision`, which the arguments stage
    publishes with the same columns. The coverage analysis reads both.
  - `socket_options_arg` has a row only where the last deciding element of the
    list is an `:active` entry of a known value. The extractor also wrote a
    `dynamic` row for a list ending in an unknown part, in a function that
    held an `:active` literal anywhere; no rule read such a row as anything.
  - Two verdicts stay host code and are facts of their own
    (`Argus.Extractors.CallVerdicts`): `command_static`, a `System.cmd` whose
    program its arguments cannot turn into code, and `node_list_arg`, which
    nodes a `:global` node list names.
  Host code asks the tables through `Argus.Apis`, generated from the same
  facts (`sink?/1`, `atom_sink?/1`, `process_call_kind/1`, `element_call/1`),
  and the command walk is `Argus.Extractor.Commands`.
- What a call hands its callee is derived by the arguments stage from the argument facts.
  `Argus.Extractors.CallArgs` is gone; `call_arg`, `call_arg_forward`,
  `call_arg_field`, `call_arg_element`, `call_arg_tuple`, `infinity_arg` and
  `mfa_arg` keep their names, columns and rows and are outputs of the arguments stage
  (`Argus.Rules.Clientlib.CallArguments`), not facts: an `extractors:` list
  that named the extractor names `Argus.Extractors.Arguments`, and a facts
  directory read by a program of your own needs the arguments stage derived first.
  `Argus.Extractors.Arguments` writes five more relations for it, by call
  instruction and for every position: `arg_field` (the argument was read from a
  map under a literal key), `arg_element` (it is an element of the caller's
  parameter), `arg_tuple` (what the first two elements of a tuple argument
  are), `arg_row_key` (it is the key matched out of a row a read found, and the
  read was asked for a literal) and `runtime_module` (a called module that
  belongs to ERTS, Kernel, STDLIB, Elixir or Logger). In `arg_term` and
  `term_element` a binary is now its whole spelling, as an atom and a number
  are, where a long one was a name cut short with a digest. That `call_arg`
  and its siblings answer for the first four positions of a call only is now
  the table `tracked_position` of the rules.
- The effect model is a table of facts, and classifying a call by it is rules.
  `Argus.Extractors.Purity` is gone. The model's entries are the facts of
  `Argus.Rules.Clientlib.EffectTables` (`impure_module`, `impure_function`,
  `pure_function`, `pure_module`, `pure_arity`, `read_function`,
  `dispatch_function`, `protocol_function`, `protocol_module`), which a package
  extends by stating facts of the same relations, and the arguments stage classifies every
  remote call, BIF, apply of a known function and function handed to a
  higher-order call with them (`Argus.Rules.Clientlib.EffectCalls`).
  `impure_call`, `unknown_call` and `protocol_dispatch` keep their names,
  columns and rows and are outputs of the arguments stage, not facts.
  `Argus.EffectModel.classify/2,3` and `mode/2` answer as before, from the same
  facts, read when argus is compiled. One relation is split: `dynamic_call`
  holds only the emitter's rows (`call_fun`, `apply`), and the rows of kind
  `dot_dispatch` the extractor added are `dispatch_call(id, caller, api)`,
  which the arguments stage publishes. A rule of your own that read `dynamic_call` for any
  kind reads both; an `extractors:` list that named the extractor names
  `Argus.Extractors.Arguments`.
- The calls that act on a process are tables and rules too. `trap_exit`,
  `untrap_exit`, `trap_flag_unread`, `exit_call` and `exit_reason`
  (`Argus.Extractors.ErrorHandling` wrote them) and `process_link` and
  `started_as` (`Argus.Extractors.OTP`) keep their names, columns and rows and
  are outputs of the arguments stage (`Argus.Rules.Clientlib.ProcessCalls`), read off the
  argument facts and four new tables of `Argus.Rules.Clientlib.ApiTables`:
  `process_flag_api`, `exit_api`, `link_api`, and `start_api` with
  `gen_start_api` and `gen_start_behaviour`. `monitor_call` and `monitor_type`
  (`Argus.Extractors.Monitor`) follow, from `monitor_api`. Their `imprecision`
  rows are rows of `call_imprecision`. A facts directory that reads one of them
  needs
  `Argus.Extractors.Arguments` among its extractors and the arguments stage derived.
  `Argus.Extractor.GenStarts` reads its starts from the same facts.
- `Argus.Tables` reads a rule module's facts for host code that generates a
  predicate from them at compile time (`rows/1`, `module/1`, `call/1`,
  `call_pattern/1`); `Argus.Apis` and `Argus.EffectModel` are generated
  through it. `Argus.Apis.process_signal?/1` and `monitor_target/1` are new.
- The relations derived from the argument facts are a stage of their own, the
  arguments stage (`Argus.Rules.Arguments`, `arguments.dl`; its relations are
  declared in `Argus.Rules.Staged.Arguments`), and stage 0 is the call graph
  alone again, with the inputs and the plan it had before it took them. The
  two read none of each other's outputs, and share only the calls among their
  inputs: an edit that moves the inputs of one alone solves that one alone.
  `Argus.Analysis.derive_arguments/2`, `arguments_rules_path/0` and
  `arguments_relations/0` are new; `Argus.Analysis.run_rules/3` derives the
  stage when a directory lacks it; a debug bundle's `:restage` derives it from
  the bundle's `rules/arguments.dl`.
- The calls that raise instead of returning are one table of facts,
  `raising_call` (`Argus.Rules.Clientlib.RaiseTables`), where eleven walks of
  the host each held a list. The lists differed, so each walk is a reader with
  a name and three relations say what it counts: `raising_call_reader` (the
  classes of raise it asks about), `raising_call_uncounted` (calls of those
  classes its list left out) and `raising_call_assumed` (names it takes for a
  raise at any arity, `erlang:exit/2` among them). `Argus.Raises.counted?/2`
  and `spelled?/4` are generated from the facts. No walk answers differently
  than it did.
- The decoders of the external term format are read from the facts by every
  walk that asks. `Argus.Apis.raw_decoder?/1` (the rows of
  `deserialization_api` that validate nothing) replaces the lists
  `DecodedOrigin` and `VerificationGate` held, and
  `Argus.Apis.allocation_decoders/0` reads the new table
  `allocation_decoder_api`, which `EtfAllocation`'s list became. That list and
  `deserialization_api` differ (`Ash.Helpers.non_executable_binary_to_term` is
  a row of the first alone), and the difference is kept and stated in the
  table's doc.
- Which reads answer rows that hold what they were asked for is a table of
  facts, `row_read_api` (`Argus.Rules.Clientlib.RowReads`): `:ets.lookup/2`
  and `:mnesia.dirty_read/1,2`, each with the element of a row and the
  argument it is. `Argus.Extractor.Identity` held it as three clauses and
  reads it through `row_read/2`, generated from the facts.
  `Argus.Kernels.Arguments.tables/0` names the table: `arg_row_key`, and an
  answer of `arg_field`, `arg_element` or `arg_tuple` that passes through
  such a read, is the host's verdict from it.
- `Argus.Apis.monitor?/1` answers whether a call takes a monitor, from
  `monitor_api` and a new table beside it, `monitor_options_api`: the same
  calls handed options (`Process.monitor/2`, `:erlang.monitor/3`). The
  LiveView extractor's list of monitors held both and reads the two tables.
  The options arities are not rows of `monitor_api`, so a monitor taken with
  options still has no `monitor_call` row; the table's doc says so.
- The remote procedure calls whose result the host follows (`rpc_result`,
  `result_tested`) are the facts of `rpc_result_api`, read through
  `Argus.Apis.rpc_result?/1`, where `ErrorHandling` held a list. The list and
  `rpc_api` differ and both are kept: nine calls of `rpc_api` have no
  `rpc_result` row, and `:rpc.multicall/2`, which `rpc` does not have, is a
  row of the new table alone.
- Two more lists of synchronous calls are facts beside `sync_call_api`:
  `reply_call_api` (the calls whose result is what `handle_call/3` replies,
  which `TermFlow` follows) and `guarded_call_api` (the calls recorded under a
  `try` as `try_call`, which `ErrorHandling` listed), read through
  `Argus.Apis.reply_call?/1` and `guarded_call?/1`. Every row of either is a
  row of `sync_call_api` or `rpc_api`; each table's doc says which rows of
  those are not in it.
- What the host's walks know of the calls that start a process is facts
  (`Argus.Rules.Clientlib.StartTables`), read through `Argus.Starts`: what a
  start answers and where its name sits (`start_result_api`, `start_name_api`,
  beside `start_api`, which still says the callback module's argument), what a
  spawn runs (`spawn_api`), a start through a supervisor (`child_start_api`),
  the results to check (`checked_result_api`), the process modules and the
  class a failing call into each raises (`process_api_module`, `process_bif`,
  `start_function_name`), and the behaviours a child spec starts through
  (`starting_behaviour`). `TermFlow`, `ErrorHandling` and `Supervision` held
  them as lists of their own. The starts `TermFlow` follows are a part of
  `start_api`'s, and a map child spec reads one behaviour fewer than a tuple
  spec: both differences are kept and stated in the tables' docs.
- Which calls read a map, a keyword list, a set or a table by a key, where the
  container and the key sit and how the call answers, is one table of facts,
  `keyed_read_api` (`Argus.Rules.Clientlib.KeyedReads`), with the calls that
  set a field in `keyed_write_api`. `ErrorHandling`, `OptionValues`,
  `ParamFlow.Bounded`, `ParamFlow.Cookies`, `TermFlow`, `StateGate.Absent` and
  `SecurityValues` each held a list, with the positions in an order of its
  own; each is a reader of the table now (`keyed_read_reader`, read through
  `Argus.KeyedReads.reads/1`). The asks of absence did not hold
  `Enum.__in__/2` or `Map.has_key?/2`: `keyed_read_uncounted` keeps that.
- The callbacks of a server behaviour that host code reads by name and arity
  are a table of facts, `callback_api` (`Argus.Rules.Clientlib.CallbackTables`):
  each with the parameter holding the state and its role. `CallbackTag`,
  `Reply` and `StateGate` each held a list and are readers of it
  (`callback_reader`, through `Argus.CallbackTable.callbacks/1`);
  `GenStatem`'s names that are no state function are `statem_callback_name`.
- The calls whose result is made of their arguments are facts
  (`Argus.Rules.Clientlib.PropagatorTables`), read through
  `Argus.PropagatorTable`: `ParamFlow`'s propagators (`propagator_api`,
  `propagator_bif`, `counted_call_api`), the higher-order calls whose result
  is their fun's returns (`fun_result_api`, beside `element_call_api`, which
  says where the collection and the fun sit), the calls a bound passes
  through (`argument_only_module`, `bounded_call_api`), and the lists of
  `SqlInjection`, `VerificationGate`, `DecodedOrigin` and `StateGate`
  (`text_conversion_api`, `digest_encoding_api`, `byte_transform_api`,
  `selection_api`, `nonatom_call_api`). The narrower lists hold calls the
  propagators do not; each table's doc names them and a test holds them.
  `Argus.Extractors.ParamFlow.Propagators.entries/0` answers one entry for
  each module, function and arity.
- What the host's walks know of the calls that act on a process or a
  registered name is facts (`Argus.Rules.Clientlib.ProcessTables`), read
  through `Argus.ProcessTable`: how a call fails on a `nil` process
  (`nil_target_api`, four lists of `ProcessRegistry`), the name sites and
  lookups (`name_site_api`, `name_lookup_api`, `remote_answer_api`,
  `remote_registry`, `resolver_registration_api`), the probes, the task
  operations, the calls that are never `nil` and the calls whose failure is a
  peer's state (`process_probe_api`, `task_operation_api`,
  `never_nil_call_api`, `boundary_call_api`). `TermFlow`'s signals are no
  list of their own: they are the calls of `exit_api`, `monitor_api`,
  `monitor_options_api` and `link_api`, with the stops and unlinks those do
  not hold (`process_stop_api`, `unlink_api`).
- The calls that open a handle, use it and release it are facts
  (`Argus.Rules.Clientlib.HandleTables`: `handle_open_api`, `handle_use_api`,
  `release_api`, `release_name`), which `Handles` and `ErrorHandling.Release`
  read when argus is compiled. `Argus.Tables.calls/2` and `by_call/2` read a
  relation's facts as calls.
- The calls that take TLS options and the calls that build an option list are
  facts (`Argus.Rules.Clientlib.TlsTables`: `tls_api`, `option_merge_api`),
  which `TLS` and `TLS.Options` read when argus is compiled. The two walks'
  lists of merges were one list but for `Map.put_new/3`, which `TLS` did not
  hold: `option_merge_unfollowed` keeps that.
- The calls that read a file, a build artifact or a build directory, and the
  `File` calls that act on a path with where the path sits, are facts
  (`Argus.Rules.Clientlib.FileTables`: `file_read_api`, `artifact_read_api`,
  `build_dir_api`, `path_argument_api`), which `DecodedOrigin` and
  `PathTraversal` read when argus is compiled. `PathTraversal` held the last
  as five clauses.
- The lookups of configuration and of the node's own state are one table of
  facts, `config_read_api` (`Argus.Rules.Clientlib.ConfigTables`), with the
  store each reads and its default's argument; `Dependence` and `ParamFlow`
  each held a list and are readers of it (`config_read_reader`).
  `Dependence`'s did not hold `:application.get_all_env/0`:
  `config_read_uncounted` keeps that. The same module states `quiet_effect`
  and `existing_atom_api`, and `OptionValues` reads the calls that create an
  atom from `atom_creation_api`.
- The calls that write a mailbox are facts
  (`Argus.Rules.Clientlib.MessageTables`), read through `Argus.MessageTable`:
  the sends and timers with where the message and its process sit
  (`message_send_api`, read by `ErrorHandling` and `ClauseCall`, which each
  held the positions), the timer cancels, the subscriptions (`pubsub_api`,
  read by `ErrorHandling` and `LiveView`, with `endpoint_subscription` and
  `live_view_ask_api`). The tasks whose reply arrives are no list of their
  own: they are `spawn_api`'s rows that answer a task. `LiveView`'s
  subscriptions did not hold `Registry.register/3`, `:pg2.join/2` or
  `:gen_event.add_handler/3`: `pubsub_uncounted` keeps that.
- The modules and functions that log or print are facts
  (`Argus.Rules.Clientlib.LogTables`: `reporter_module`, `log_level`,
  `log_emit_function`, `log_gate_api`), which `ErrorHandling.Boundary` and
  `CallbackTag.MessageClauses` read when argus is compiled.
- Which functions of a database driver take a SQL statement, in which
  argument, and the dialect each driver speaks, are facts
  (`Argus.Rules.Clientlib.SqlTables`: `sql_query_function`, `sql_dialect`).
  `SqlInjection` held two lists and a condition for the named prepares.
- The comparisons and MACs of a hand-rolled verification are facts
  (`Argus.Rules.Clientlib.CryptoTables`: `secure_compare_api`, `mac_api`),
  and `VerificationGate` reads the signature verifications from the rules'
  `verification_boolean_api`, which it held a second list of.
- The types a child spec states and the strategies a supervisor's flags state
  are facts (`Argus.Rules.Clientlib.SupervisorOptions`), and `Supervision`
  reads a child spec's restarts from the rules' `known_restart`, which it
  held a second list of.
- The shapes of what a `gen_statem` callback takes and returns, and the gen
  behaviours' message envelopes, are facts
  (`Argus.Rules.Clientlib.StatemTables`: `statem_event_type`, `statem_return`,
  `statem_flow_head`, `gen_envelope`). `GenStatem` and its `CallClauses` held
  three lists of the return tags, which are one relation with the form and
  the data's place as columns.
- Three small lists of the store walks are facts
  (`Argus.Rules.Clientlib.StoreTables`): the Mnesia activity contexts that
  take no lock (`mnesia_dirty_context`), the operations of a modeled cache
  (`shared_store_api`, which `SharedStore.site?/1` is generated from) and the
  operations on the process dictionary (`dictionary_api`).
- What the host knows of build tools and generated code by name is facts
  (`Argus.Rules.Clientlib.ToolingTables`: `build_behaviour`, `compiler_hook`,
  `reflection_function`, `test_helper_module`, `nested_source_dir`,
  `inspect_renderer_api`, `ecto_schema_key`), which `Tooling`,
  `DerivedInspect` and `EctoSchema` read when argus is compiled.
  `CodeInjection` reads the calls that evaluate a template from
  `code_execution_api`, which it named in two clauses.
- The programs that run what their arguments say, the Mix tasks that run code,
  the POSIX shells, the shell builtins, and the calls that find an executable
  or append lists are facts (`Argus.Rules.Clientlib.CommandTables`), which
  `Argus.Extractor.Commands`, `Argv` and `ShellScript` read when argus is
  compiled.
- `ParamFlow.Bounded`'s calls that run a fun on each element for what it does
  are `each_call_api` (`Argus.Rules.Clientlib.PropagatorTables`), with the
  positions read from `element_call_api`.
- The tests and guard BIFs that compare for equality are facts of the
  instruction table, `sem_equality` (`Argus.Relations.Semantics`), read
  through `Argus.Instr.equality_tests/0` and `equality_bifs/0`. The walks
  each wrote the four tests out, and two of them the four BIFs.
- Three more lists of the calls that raise read `raising_call`: the models of
  `TermFlow.Library`, the raises `TermValidation.Proof` allows a validator,
  and the calls `ErrorHandling.CatchClauses` takes for raising again. Each
  is a reader of the table (`Argus.Raises.calls/1`, `counted?/2`), and what
  it leaves out of its classes is a row of `raising_call_uncounted`.
- A handler that raises again what it caught with `erlang:error/3` is no
  catch of its class: `ErrorHandling.CatchClauses` counted `error/1,2` so
  and not `error/3`, and reads the table's calls now. Such a handler has no
  `catch_class` or `catch_total` row.
- `erlang:error/3` and `erlang:nif_error/2` raise to every walk that asks:
  `Argus.Instr.raising_tail_call?/1` and `Argus.Extractor.Argv` did not count
  them, and `GenStatem` and `ParamFlow.Bounded` did not count `nif_error`.
  Elixir compiles a `raise` to `erlang:error/3`, so a function ending in one
  read as returning what the raise was handed: `answers_call` and
  `returns_from` lose those rows, and `statem_returns_call` the rows of a
  state function's clause that ends in a NIF stub.
- `erlang:exit/2` is a raise to no walk. `ClauseCall`, `Monitor`,
  `ErrorHandling` and the derivation of `conditional_call` compared a call's
  name and not its arity, so `exit(pid, reason)`, which sends a signal and
  returns, ended the path it was on. They compare the arity now, and
  `raising_call_assumed` is gone. A call on a path that ends in `exit/2` in
  tail position is no longer conditional for that, and a call on another path
  of the same function is no longer unconditional for it.
- `Ash.Helpers.non_executable_binary_to_term/1,2` is a decoder
  (`deserialization_api`, `validated`): Ash's copy of Plug.Crypto's decoder
  that refuses what would run. It was a decoder to `EtfAllocation` alone;
  it has an `unsafe_deserialization` row of safety `validated` now, is a sink
  to `ParamFlow` and a decoder to `TermValidation`, as Plug.Crypto's is.
- A monitor taken with options (`Process.monitor/2`, `:erlang.monitor/3`) is a
  monitor: the two calls are rows of `monitor_api`, so each has a
  `monitor_call` and a `monitor_type` row and the Monitor extractor follows
  what becomes of its ref. `monitor_options_api` is gone, and
  `ProcessRegistry` reads the calls that take a monitor from `monitor_api`
  instead of a list of its own.
- `rpc_result_api` no longer names `:rpc.multicall/2`, which OTP's `rpc` does
  not have.
- The result of every remote procedure call is followed (`rpc_result`): of
  `:erpc.call/2,3`, `:erpc.multicall/2..5`, `:erpc.receive_response/1..3` and
  `:rpc.nb_yield/2` as of the calls `ErrorHandling` listed. The list is
  `rpc_api` now and `rpc_result_api` is gone.
- A `try` around any synchronous call or remote procedure call is recorded
  (`try_call`): around an Agent's or a GenStage's call, a `multi_call`, and
  every rpc, as around the calls `ErrorHandling` listed. The list is
  `sync_call_api` and `rpc_api` now and `guarded_call_api` is gone.
- What a `GenStage.call/2,3` answers is the stage's reply: `TermFlow` follows
  it to the call's result as it follows a `GenServer.call`'s
  (`reply_call_api`). A `multi_call` is still not followed: it answers a list
  of each node's reply, not a reply.
- A `GenStage.call` handed a `nil` process exits and a `GenStage.cast` drops
  its message, to `ProcessRegistry` as the other behaviours' do (`nil_use`).
  The walk reads the synchronous calls and the casts from `sync_call_api` and
  `async_cast_api`, and `nil_target_api` states only what those tables do not:
  the BIFs, the stops, `:gen.call`, the `:sys` calls and `Agent.cast`.
- `StateGate.Absent` asks `Enum.__in__/2`, which Elixir compiles `x in list`
  to from 1.20, as it asks `Enum.member?/2`: a monitor taken only where a
  list lacks its pid has its `acquired_if_absent` rows on either compiler.
- `mksh` and `yash` are programs that run what their arguments say: the two
  POSIX shells were shells to `Argus.Extractor.Commands` and no
  interpreters, so `System.cmd("mksh", ["-c", script])` read as a fixed
  command.
- A handler raises again only where it raises what it caught: the caught
  value (the reason, a part taken out of it, or the exception Elixir makes of
  it), under the class it was caught as. `ErrorHandling.CatchClauses` asked
  only which call the handler ended in, so `catch :exit, reason -> raise
  MyError, inspect(reason)` and a `rescue` that raises a clearer exception
  read as passing on what they caught, and had no `catch_class` or
  `catch_total` row. They have one now, for `error/1,2,3`, `exit/1`,
  `throw/1` and `raise/3` alike: the handler took what it caught and fails in
  a way of its own. A handler that raises the same value under the same
  class is still no catch.
- A monitor's options are read. `monitor_api` has a sixth column, the
  argument holding the options (-1 where the call takes none), and the Monitor
  extractor writes `monitor_option(id, func, option, value)`: `tag` and the
  atom the monitor's end is tagged with, `alias` and how the alias ends, or
  `unknown` where the options are not one literal list. With `tag: t` the
  message `{t, ref, …}` is the monitor's `:DOWN` to `matches_down`,
  `receive_takes_down`, `receive_down` and `monitor_released_after`, to the
  clause `monitor_leak` takes for the monitor's own end, and to
  `unhandled_info`, which asks for a clause for `t` and no longer for one for
  `:DOWN`. With `alias: :reply_demonitor` a receive clause that takes a
  message carrying the ref releases the monitor, and `monitor_leak` reports no
  `wait` where the wait is not in the function that took it. A monitor whose
  options are unknown is reported by neither analysis.
- A clause that drops a monitor's record releases the monitor when a closure
  it hands to a call demonitors (`for {ref, _} <- waiting, do:
  Process.demonitor(ref)` before the list is emptied), as when a helper it
  calls does: `monitor_leak` reported such a clause as `ended`.
- The values stage no longer publishes `values_mode`. No program read it and
  nothing in argus did: which of the stage's two programs ran is what the
  stage's log line says, and a run of the unknown one publishes no row in any
  of the stage's relations.
- The values stage no longer publishes `arg_complete`. No program read it and
  nothing in argus did; `param_complete` says of a parameter what it said of
  one caller's argument.
- `branch` has two columns, `id` and `fail`. Its third, `reserved`, was always
  0 and nothing read it. The relation is read in process only, so no facts
  file changes.
- `Argus.FlowLog.solve/3` runs a Herbrand program on FlowLog in one call and
  answers as the program was written, in the shape
  `Herbrand.Reference.solve/3` answers in: `{:ok, rows}` with every output's
  rows typed and sorted, `{:limit, %{relation:, limit:, rows:}}`,
  `{:bound, type}`, `{:collision, type}`, or the engine's error. Its inputs are
  rows by relation, or `{:facts, dir}`. It is three functions that need no
  engine around one `run/3`: `Herbrand.FlowLog.prepare/2` (the lowered text and
  its manifest), `inputs/2` (the inputs' rows as the files the engine reads)
  and `answer/2` (the engine's files as the program's answer).
  `Herbrand.Conformance.answer/1` turns such an answer into a conformance
  case's.
- The `:herbrand` compiler reports a relation no output depends on (`H051`)
  only where one of the project's own modules declares it. A project that
  includes another application's rule modules is no longer warned of the
  relations of theirs it does not read.
- Herbrand's modules are in three tiers, listed in the new `Herbrand` module's
  documentation, which is the place to start: stable; documented and not
  promised (`Herbrand.IR`, `Herbrand.Pass`, `Herbrand.Values`,
  `Herbrand.FlowLog.Emit`, the `.dl` reader and printer, `Herbrand.Conformance`,
  `Herbrand.Nominal`), each of which says so; and internal, which are no longer
  documented (the checker's parts, the passes, the reference engine's plan and
  values, `Herbrand.FlowLog.Names`, `Herbrand.Dl.Lexer`, `Herbrand.Link.Origins`,
  `Herbrand.Values.Schema`, and the helpers of `Herbrand.Pass` that only a pass
  calls). Nothing behaves differently.
- An input relation of a rule module may hold union values and lists. The
  checker no longer refuses one for an engine that holds ids (`H106` is now
  only an input whose values reach a constructor with a boolean field, as
  `H023` is for an output). Lowered for FlowLog, each constructor such an
  input's types reach has an input of its own, `type__constructor__given`, and
  `Herbrand.Values.encode/2` writes a program's inputs for it: every value as
  its id, and a row of its constructor for it and for every value inside it.
  A given value and one a rule builds from the same contents share an id; a
  collision among given values, or with a built one, is the solve's answer as
  one among built values is; given values count toward a type's `limit:`, and
  a given list past its type's `max:` is the answer `{:bound, type}`.
  `Herbrand.Values.Boundary` gains `inputs`, `given`, `salt` and `bits`.
- Fixed, found by translating the Nx tensor package's Soufflé rules to rule
  modules and holding their rows to Soufflé's: a program with a component
  beside an inline relation or a range could not be solved on FlowLog (its
  instances' relations were written out under dotted names, which FlowLog's
  text does not declare; they are now `walk__reaches` there, and
  `Herbrand.Pass.flat_name/1` is that name); an inline rule that takes apart
  a value only its reader binds was refused (`H102`); and
  `Herbrand.Program.manifest/1` named an output, and the inputs behind it,
  that FlowLog drops because a comparison of constants makes every rule of it
  impossible. `Herbrand.Pass.boundary/3` says how a lowered program's ids
  read back as values, from the program the constructor pass is given.
- Fixed: after a struct of `lib/herbrand/ir.ex` changed shape, an incremental
  build left every rule module holding statements of the old shape, and the
  embedded rules failed to compile until `mix compile --force`.
  `Herbrand.Rules` now depends on the IR as it compiles.
- `Herbrand.Values.souffle/4` spells a value as Soufflé prints it by its
  type's declaration: a record written in a list's declaration is laid in the
  list's cell, a named record is held whole (`souffle/1` lays both flat), and
  a map names the constructors a rule module had to rename.
- `docs/herbrand/porting-from-souffle.md` gains the spellings the translation
  needed: a rule whose body only tests, an atom that only tests and reads a
  computed value, a plain record as an atom's argument, and how the two
  engines read a facts file.
- Known in the FlowLog fork, pinned by a conformance case: a comparison of two
  truth values (`True = False`) in a rule's body stops FlowLog's parser with
  an internal error.

- A rule module can say the rest of what a Soufflé rule package says.
  `relation r(...), inline: true` is a relation that is its rules: a rule
  that reads it reads them written in its place, and its own rules may leave
  their heads' variables to the reader (`H130` to `H132` say what cannot be
  inline). `x = range(a, b)` gives `x` each whole number from `a` toward
  `b`, in either direction, as Soufflé's does (`H120` where it stands
  anywhere else). Floats are held by the reference engine and spelled in
  rules (`1.5`), with one zero and one NaN; `min(a, b)`, `max(a, b)`,
  `to_float(v)` and `ftoi(x)` are functions; `/`, `**`, `div`, `rem`, the bit
  operators and `-x` are spelled; and `count`, `sum`, `min` and `max` range
  over several atoms and comparisons (`min(w, over: e(k, w) and w > v)`).
  All of it is defined in `docs/herbrand/semantics.md` ("Ranges", "Inline
  relations", "Floats", "Numbers of two types") and held by conformance
  cases on both engines. `Herbrand.Pass.Inline` and `Herbrand.Pass.Range`
  lower the first two for FlowLog, whose fork gains `min`, `max`, `to_float`
  and `ftoi`. `docs/herbrand/porting-from-souffle.md` says how each Soufflé
  construct is spelled and where the same text means something else, and a
  test holds the table to Soufflé's own rows. No rule argus ships uses any
  of it.
- Fixed in the FlowLog fork: a compiled engine wrote `to_string` of a float
  `-0.0` as `-0` and divided by it toward the other infinity, where the
  generic engine answered `0` and `inf`. The two zeros are one value to
  both.
- Fixed: an input that only an aggregate in a rule's head read
  (`degree(x, count : { edge(x, _) }) :- node(x).`) was left out of the
  program's manifest, so an engine was never given its rows.
- The reference engine's `Herbrand.Reference.Value.to_string/1` takes the
  value's type as a second argument where it is a float.

- A type can bound its values. `type factors :: list(symbol, max: 6)` bounds
  a list's length and `limit: 1_000_000` after a union or list type limits
  how many distinct values of it a solve builds. A solve that would pass
  either answers that the bound was reached and names the type; it answers no
  rows, and no row is ever dropped at a bound. A recursion that would build
  values for ever ends there. The checker warns of a recursion that builds a
  value around one it reads where no type of the cycle bounds anything
  (`H110`), and refuses a bound that bounds nothing (`H105`). Defined in
  `docs/herbrand/semantics.md` ("Bounds"); for the engine a bounded list
  carries its length in its id (`Herbrand.Values`) and a type's limit is a
  limit on a relation that counts its values, read back as the type by
  `Herbrand.Pass.refusal/4`. No rule argus ships declares one.
- Fixed: a limit on a relation with witness columns was lost for the engine
  when every rule that read the relation ignored its witnesses, and a limit
  on a relation was lost when its only rules matched a value nothing builds.
  Both now hold as the semantics say.
- The checker refuses a relation of two columns named `match` or `contains`
  (`H062`): FlowLog's text reads an atom of one as its string test.
- A rule module can hold values that hold values. `type context ::
  canonical(function: symbol) | called(site: symbol, caller: context)`
  declares a union of constructors and `type names :: list(symbol)` a list,
  either of which may hold its own type, and a record may hold both. In a
  rule a union value is a tuple that opens with its constructor
  (`{:called, site, caller}`) and a list is a list (`[head | tail]`, `[]`):
  such a term is built where it stands in a head, and matched where it
  stands as an atom's argument or beside `=`, with `_` for a field that may
  be anything. Values compare with `=` and `!=` only. They are defined in
  `docs/herbrand/semantics.md` ("Values", "Terms", "Identity"), checked as
  written (`H100` to `H104`, `H106`, `H111`), and lowered for the engine by
  `Herbrand.Pass.Constructors`: a value is a 64-bit id of its contents
  (FlowLog's `hash`, which `Herbrand.Values` computes alike) and each
  constructor a relation of the values built with it, so a solve stays
  incremental. Two values under one id are found by the solve itself, which
  then answers the collision and no rows. An input cannot hold a value yet
  (`H106`). No rule argus ships uses any of this, the tree of rules is the
  files it was, and no finding changes.
- A rule module can say two things that took a rule or more each before.
  `prefer: [by: [...]]` on a relation, with `tier: n` on its fallback rules,
  keeps a later tier's rows only in the groups no earlier tier derives a row
  of, in place of a negation of the better relation in every fallback. A
  column typed `witness(type)` beside a `min` or `max` column keeps the row a
  least or greatest value came from: the one whose witnesses are least where
  several rows tie, whichever is found first. Both are defined in
  `docs/herbrand/semantics.md`, checked as written (`H070` to `H074`, `H080`
  to `H082`, `H090`), and lowered for the engine by `Herbrand.Pass`, which the
  tree of rules argus ships is now written through. No rule argus ships uses
  either yet, the tree is the files it was, and no finding changes.
- Integer arithmetic in a rule is exact. `+`, `-`, `*`, `^`, a left shift,
  the least integer divided by -1, a `sum`, and a `count` written into a type
  too narrow for it have no value where the result leaves the column's type,
  and the rule derives no row from that binding, where the number used to
  wrap (`2147483647 + 1` was `-2147483648`). A `sum` is held to its type
  once, as a whole. Five more things a custom program could meet are fixed in
  the engine: a binding nothing in its rule reads must still have a value
  (`n = 10 / v` derives no row for a zero `v`, as it does when `n` is read); a
  rule no longer loses rows because another rule over the same atoms computes
  a `to_number`, a `substr` or a quotient that has no value; a rule that
  joins one relation three times beside a count of it plans, and so do two
  rules that each join a relation with itself, one reading the other's
  relation; and a `min` or `max` relation holding exactly its `.limitsize` is
  within it. No rule argus ships divides, overflows, or leaves a binding
  unread, and no finding changes. The engines are built from new sources, so
  the first run after upgrading solves everything again.
- The rule checker refuses two more things a custom program could hold, both
  of which failed later or never ended before. A `min` or `max` value read
  inside the recursion that derives it must be read monotonically (`H042`): it
  may flow into a column of the same kind (`d`, `d + 1`), be tested by a
  comparison that stays true as it improves (`d < 5` of a `min`), or be left
  unread; a join on its exact value, a copy into a plain column of the
  recursion and a test a better value fails are errors, where the engine
  accepted them and could loop for ever. And a name the engine cannot take is
  an error where it is written (`H060`, `H061`): a relation, column, type or
  variable named with a word of FlowLog's (`count`, `min`, `max`, `sum`,
  `mean`, `as`, `static`, `append`, `mutable`, `overridable`), an output
  relation named with a Rust keyword (`loop`, `type`, `match`), and inputs or
  outputs whose names differ only by underscores. No rule argus ships is
  affected, and no finding changes.
- `mix argus.corpus diff` compares whole findings: one whose detail, help
  or related frames changed is listed (`~`) with the lines that went and
  came; a degraded analysis or a missing baseline is listed as not verified
  and fails the task (`--allow-degraded`); `--base REV` compares with the
  baseline a clean checkout of that commit recorded, shared by every
  worktree; and `ARGUS_CORPUS_SETS` adds beam sets to `tally`, `diff` and
  `accept`.
- The Datalog rules are Elixir modules (`Argus.Rules`, under
  `lib/argus/rules/`), linked and checked on every compile, and the `.dl`
  files an engine reads are written from them: no finding changes. The
  package no longer holds `priv/dl`; a custom program that includes one of
  argus's files names it with `Argus.Dl.path/1`. `mix argus.gen.dl` is
  `mix argus.gen.rules`.
- A fact column the schema says holds a function's ID, an instruction's ID
  or a label is declared `func_id`, `instr_id` or `label` (`types.dl`,
  included by every layer), and so are the derived columns only one of them
  reaches: the same values and the same findings, and a rule that joins one
  kind against another no longer compiles. A custom program's own `symbol`
  columns still join them, but a rule that fills one of argus's typed
  columns from a `symbol` column, as a program seeding a component does,
  declares that column `func_id` or `instr_id`;
  `mix compile --warnings-as-errors` now fails on a rule checker warning.
- Every fact column that always holds a function's ID or an instruction's ID
  is typed so in `Argus.Schema` (`:func_id`, `:instr_id`), where many were
  `:symbol`, and the derived columns those reach follow: the same rows on
  disk and the same findings. `Argus.Facts.decode/1` (and
  `Argus.Pipeline.extract/2` with `format: :typed`) now gives an
  `Argus.InstrId` struct, not a string, for a column that became `:instr_id`;
  a column that can also hold a sentinel (`dynamic`, an empty string, a
  label) stays `:symbol`. The programs' declarations change, so a kept solve
  is made again once; kept extractions are not.
- A relation a stage hands to later programs is declared once
  (`shared: true`, under `Argus.Rules.Staged`) and what each stage publishes
  is computed from its program (`Argus.Staged`): no finding changes. A
  program that reads an input which is neither a fact relation nor one a
  stage publishes now fails with `Argus.MissingRelationError` on the query
  graph, as it does over a facts directory, where it used to read an empty
  relation; `clientlib/staged_values.dl` is `staged/values.dl`.

- **A sealed subtype takes a rule's constant from its makers alone
  (breaking).** `rule name("*")` passed the seal that refuses
  `as(text, name)`. A constant a rule writes where a sealed type is held
  (a head's column, a field of a term or a record built there) is `H180`
  unless the head's relation is one the type's `made_by:` names. A fact
  states a constant of the type freely, whatever its relation: it is a
  row the author wrote out, as an input's row is, and derives nothing,
  so a table of constants is no maker and gains no licence to cast.
  A cast to a record or a list type that holds a sealed type is a cast
  to it too, a cast and `made_by:` in a component are scoped to the
  instance, and a maker that is no relation is said in the fault.
- **`Herbrand.FlowLog.inputs/2` takes an instance's input by the name
  the program gives it, and refuses rows for no input (breaking).**
  Rows given as `walk.edge` were dropped where lowering names the
  relation `walk__edge`; rows for a name that is no input of the program
  raise `ArgumentError` where they were ignored. A limit is answered by
  the written name (`walk.reach`), and `Prepared` gains `inputs`.
- **A pass refuses a program by `Herbrand.Pass.Error`.** The passes
  raised `ArgumentError`, and whatever rescued it reported a pass's own
  fault as the caller's program. `FlowLog.prepare/2` answers
  `{:unlowered, message}` for the named exception alone, whichever step
  meets it; `bits:` and `salt:` are validated where they are read; a
  lowered program that would declare a relation twice is refused.
- **`Herbrand.Reference.solve/3` has a budget of rounds and validates
  what it is given.** `:max_rounds` ends a recursion with no last round
  as `{:error, %Error{kind: :no_fixpoint}}`; an option it does not have
  raises; an input named by no string, rows that are no list, one
  relation given twice by case and a string that is not UTF-8 are
  `:bad_input`. A float is one term inside a union value or a list too,
  arithmetic over float constants is computed in floats, a value's tag
  is its constructor as declared, and an unsigned `1 ^ n` returns.
- **The checker refuses names lowering would make twice.** `H111` now
  covers a constructor named `ids` or with two underscores, a relation
  with a preference or a witness column under a union or list type's
  name, and a relation named as a gate's are; `H090` covers a relation
  named as an instance's is once its component is instantiated
  (`walk__near`).
- **A negated inline test is written in only where its values always
  exist.** `not small(x, y)` with `small(x, y) :- x + y < 10.` held
  nowhere the sum leaves its width, against its definition. Such a
  relation is read as a relation (`H132` where its rules do not stand
  alone); `%` and `/` by a constant above zero stay predicates.
- **New codes: `H009`, `H161`.** A rule module of a stale build is
  `H009` where `Program.check/1` died on a `KeyError`; a lint a program
  names that cannot be loaded or defines no callback is `H161` where it
  was skipped. `use Herbrand.Program` refuses an option it does not
  have.
- **The `:herbrand` compiler checks a program again when its options or
  Herbrand itself change.** The manifest kept the last check's findings
  across `closed: true` to `closed: false` and across an upgrade, until
  `--force`.
- **`Herbrand.Program.given/2` holds rows to their columns.** A number
  outside its type's width, a string that is no member of a closed
  type, a list past its type's `max:`, a relation given twice by case
  and rows that are no list raise `ArgumentError`.
- **Smaller fixes in the checker and the DSL.** A rule that only states
  a union value or a list is a fact, as one of a number is (`H032`
  before); a rule of an inline or demanded relation another module
  declares may leave a head variable to its reader or its guard; a
  recursive relation with a witness and no lattice column is `H080`
  and no crash; `-w` of a float says to write `0.0 - w`; a dependency's
  rule module is found from the project that includes it;
  `Values.handed/2` refuses two programs that bound a list type apart.
- **Herbrand refuses a string that is not UTF-8 where it computes an id
  or writes a row.** `Herbrand.Values.id/2`, `encode/2` and
  `Herbrand.FlowLog.text/1` hashed and wrote the bytes, and an engine
  holds text: the id given for a value was one no rule computes for it,
  so the value joined nothing a solve built (or was answered as a
  collision). They raise `ArgumentError`, as the reference engine
  answers `:bad_input` for the row. argus's own facts, which do hold
  such bytes, are written by `Argus.Values` and hashed as its engine
  holds them (`Argus.Tsv.held/1`).
- **An inline relation's column that an aggregate computes has a value
  only where the aggregate has one.** A reader that left the column
  unread (`least(k, _)`) was written in without it, and held for a key
  whose `min` or `max` is over no match, or whose sum leaves its type's
  width. The aggregate is now kept, given to a variable of the rule's
  own; a count, which always has a value, is still left out.
- **`Herbrand.Values.encode/2` takes a float that a value holds.** A
  union's field or a list's element of `f32` or `f64` was refused as no
  value of its type, so a program the checker accepts and FlowLog is
  prepared for could not be given its inputs. The float is held as its
  type holds it, as a column's is.
- **The checker refuses three rules it accepted and nothing could
  run.** A range whose ends read a variable only a range gives
  (`y = range(y, 4)`, or two ranges that read each other's) is `H031`
  where the range pass raised; an aggregate whose body or target reads
  its own value (`m = max q : { f(p, q), m <= p }`) is `H034` where
  the reference engine answered `:unsafe`; and a rule that reads an
  inline relation whose own rule reads an undeclared relation is said
  once, at that rule, where the checker raised `KeyError`.

## 0.25.0 — 2026-10-22

### Upgrading

- The fact relations, their columns and the points-to stage's vocabulary
  are renamed, with no aliases: this touches a custom Datalog program
  (`{:custom, path}`) and code reading the rows of `Argus.analyze/3`.
  The report, its JSON, finding titles and the configuration are
  unchanged. `docs/glossary.md` defines the new words.
  - Abbreviations are spelled out in relation and column names: `recv`,
    `dep`, `op`, `dict`, `sup`, `opts`, `msg`, `sel` and `alloc` are
    `receive`, `dependency`, `operation`, `dictionary`, `supervisor`,
    `options`, `message`, `selector` and `allocation` (`ets_op` is
    `ets_operation`, `table_alloc` `table_allocation`, `send_msg`
    `send_message`); columns `proc`, `src`, `obj`, `lit`, `cnt` and `n`
    are `process`, `source`, `term`, `literal` and `count`. Layer 1's
    columns, and `func`, `mod`, `id`, `pos`, `arg` and `param`, stay.
  - Points-to uses the literature's words: a source is a variable and a
    leaf an object. `source_pts`, `field_pts`, `param_pts` and
    `returns_pts` are `var_points_to`, `field_points_to`,
    `param_points_to` and `return_points_to`; `process_*_source` and
    `task_op_source` are `process_*_var` and `task_operation_var`;
    `value_object`, `value_field`, `value_load`, `value_base`,
    `value_sets`, `value_arg`, `value_return`, `value_result` and
    `value_escape` are `term_allocation`, `field_store`, `field_load`,
    `term_update_base`, `term_update_overwrites`, `call_arg_var`,
    `return_var`, `call_result_var` and `unmodeled_use`. A variable's
    kind `obj` is `term`, `proc` `process` and `dict` `dictionary`; the
    columns `src_kind` and `src` are `var_kind` and `var`.
  - The stage's modes are `full`, `selective` and `field_insensitive`
    (were exact, bounded and coarse); `points_to_bounded.dl` is
    `points_to_selective.dl`; a pervasive leaf is a hub object
    (`hub_object`, `clientlib/hub_objects.dl`).
  - The races findings `ets_check_act` and `mnesia_check_act` are
    `ets_check_then_act` and `mnesia_check_then_act`.
  - calls.dl's `resolved_arg` is gone: read the values stage's
    `param_value`.
- The first run after upgrading extracts the modules again: their producers
  and relations changed.

### Added

- `ignore: [findings: [{analysis, module_or_mfa}]]` leaves one analysis's
  findings in a module or a function out of the report (a set names its
  members, as in `severity:`), covering the funs and comprehensions
  written in the function; the module's facts still feed every analysis.
  Every finding ends with the entry that ignores it, spelled for mix.exs
  or rebar.config, and a run warns of an entry that matched none of its
  analysis's findings (unless that analysis, or one of a set's, did not
  run or degraded).
- `shutdown` reports an external program a killed task leaves running
  (`orphaned_os_process`): a task running `System.cmd`, `:os.cmd` or a
  port, killed with `Task.shutdown` or an exit signal. Closing the port
  does not stop the program. An exit signal of reason `:normal`, which
  stops no process that does not trap exits, kills nothing here, nor in
  `failure`'s orphaned processes and `races`' deletes after a kill.
- A values stage (`priv/dl/values.dl`): which literals each parameter may
  hold through any chain of callers, which call spells each
  (`param_origin`), and whether the set is complete. Timer messages, ETS
  and Mnesia table names, a wrapper's call target, a state machine
  helper's target state, a stored timer's message and an `:infinity`
  socket timeout's caller read it, so each follows any depth of wrappers
  and every argument position, not the first four. Past its budget it
  publishes no value, and a notice says so.
- A third points-to program, `points_to_field_insensitive.dl`, for a
  program that outgrows even the selective stage: it resolves every
  object field-insensitively, and the notice says any finding about a
  process may be a false alarm.
- `unsafe_input`:
  - `Code.eval_quoted`, `compile_quoted` and `:erl_eval` are code sinks,
    and a code sink a caller's data decides is "Dynamic code execution of
    a caller's input", an error, listing the exports that feed it
    (`code_caller_export`).
  - A process reading an active raw TCP, UDP or SSL socket in
    `handle_info/2`, or an acceptor pool's handler, takes an outside
    party's bytes (libcluster's gossip strategy).
  - A sink run on each element (`Enum.map(names, &String.to_atom/1)`) is
    a call of it; so is any function handed by name to such a call, for
    every analysis that reads call sites.
  - A message sent to a server reaches its `handle_info/2`, and a
    client's call reaches the server that call reaches, not every server
    the function names.
  - A decode reached only past a constant-time compare of a MAC digest
    the function computes is `secret_gated_decode`, a warning, not the
    error; a checksum or a CSRF token compared so is no gate.
  - A decode of a file at a literal path is `fixed_file_decode`, at the
    deserialization's own severity, naming who can write that path
    (`/tmp` and other shared directories are called out).
- `races` follows `GenServer.whereis/1` as a name lookup, and takes a
  `Registry.lookup` compared with `[]` for a check.
- `Argus.analyze/3` and its kin take `dependencies: [module]`, and `mix
  argus` with `include_deps` says which analyzed modules are a fetched
  dependency's (layer 4 of the schema, `dependency_module`). An umbrella
  child's siblings are the program's own.
- `docs/glossary.md` defines the terms the code, rules and docs use.
- New layer-2 relations (schema shape change): `call_arg_untracked`,
  `error_branch_call`, `exit_reason`, `field_load_match`, `option_value`, `release_function`,
  `rescue_returns_error`, `send_arg_param`, `statem_enter_stops`,
  `statem_target_param`, `try_pure_runtime`, `try_release_call`,
  `try_releases` and `verification_gated`. `decoded_origin` gains a
  `path` column and a `file` origin; `socket_active`'s mode may be
  `dynamic_active`.

### Fixed

- `shutdown` no longer reports a LiveView, LiveComponent or channel
  handing work to a pool of an application of the program's own, an
  umbrella's other children included, nor misses an application whose
  `start/2` lists its children itself. A pool no application roots, or a
  fetched library's application's, is still reported, once per start with
  every process making it as a related frame.
- `mailbox`:
  - A target the selective stage resolves field-insensitively is a
    server a message reaches only when every process it may be is one of
    that module's servers (ex_mcp: 659 findings to 26). A send reaches a
    spawned loop only when every target is that loop.
  - An unanswered `{:call, from}` in a gen_statem is placed at the clause
    that takes the call (a catch-all included), one finding per clause.
    A state whose every enter call stops is not reported, unless the
    stop depends on a map key the data may lack.
  - A periodic timer loop that re-arms only while it has work is
    reported again where another callback arms it beside the running
    one (sequin#371's producer, re-armed only while demand remains),
    which 0.24.0 missed. A re-arm reached only once a value matched
    `:error` or `{:error, _}` is a retry, not a loop; a second arm whose
    helper does nothing while the loop's timer is held (`when
    is_reference(ref)`) arms no second loop; and a shared arming helper
    arms, on each path, the message that path hands it.
- Points-to holds its budget on more programs, and so more analyses
  report: a term a helper builds is each keeping call's own; a match's
  shape filters the tuples an element read or a later read takes in; a
  keyword or map lookup under a literal key reads that key alone; an
  update copies fields only from a base of its own kind; a literal name
  points to the process registered under it, kept in a field, in state
  or in the process dictionary. On ex_mcp the full stage holds 120,000
  field rows and solves in 4 seconds (2.3 million and a minute before);
  on Phoenix LiveView 102,000 (566,000, over budget).
- `unsafe_input` no longer reports:
  - a value a raising validator accepted (`validate!(role);
    String.to_atom(role)`);
  - a callback the build runs (template engines, Mix SCMs, tasks and
    compilers, `@on_definition` and `__after_compile__` hooks), and such
    a module is tooling for every analysis;
  - a request starting tasks under a `Task.Supervisor` whose child spec
    caps them;
  - a map's field as an option's value.
- `effects` counts a task a transaction waits on, by its handle, as part
  of the transaction, and no other task started beside it.
- `state_machine` follows a helper building `{:next_state, target, ...}`
  from its parameter, so one such helper no longer turns
  `unreachable_state` off for the module.
- `failure`: a catch-all around a runtime call handed a fun is not taken
  for one around pure runtime calls.
- `coupling` calls a pid cached only where `init` keeps a lookup's answer
  in the field the call reads.
- `tls`: a comparison against `:verify_none`, or one naming both modes,
  sets no verify mode.
- A timer armed through an exported helper may carry any message, so a
  flush waiting for another is not reported as hanging.
- In an umbrella, a child's findings come under its `==> app` header.

### Changed

- `failure` reports a catch-all at info where its `try` only releases a
  resource (a runtime close, delete or cancel, or a function named for
  one whose heads cannot fail) or its handler returns an error value
  around pure runtime calls alone.
- `unsafe_input` reports an atom made of an option's value (a
  `{key, value}` entry matched by key, or a `proplists` or `Keyword`
  lookup under a literal key) at info, its source `option`.
- The points-to notices call hubs objects: "hub objects (processes or
  tables)".

## 0.24.0 — 2026-10-15

### Removed

- The `@pure` purity contracts: `use Argus.Purity`, `@pure true`, and the
  verified, violated and unprovable checks with their findings
  (`purity_verified`, `purity_unprovable`, `impure_closure_to_pure`, and
  `effect_in_context` with `context=pure_contract`). They were an
  experiment: on argus itself they made 21 of 58 findings, none a real
  violation. The `effects` analysis and the `:effects` set remain, and
  check only effects inside transactions.
- Upgrade: delete `use Argus.Purity` and every `@pure true`; `use
  Argus.Purity` no longer compiles. A configuration naming `:purity`,
  `:purity_verified`, `:purity_unprovable`, `:purity_violated` or
  `:impure_closure_to_pure` fails, saying the checks were removed.
- The `pure_contract` and `port_open` relations. `effect_in_context` keeps
  its columns; its `context` is always `transaction`.
  `Argus.Purity.Effects` is `Argus.EffectModel`, with the same functions.

### Added

- `races` reports a delete by key that takes rows other processes made for
  themselves (`ets_broad_delete`): after reading the key's rows, or after
  killing the process they were for, where another process inserts a row
  holding its own `self()` under the key. Found roux's lost wakeup and its
  cancellation's deletes of a newer claim. New layer-2 relation
  `ets_table_field` (schema shape change).
- `Argus.Graph.Pack.inline_limit/0`: the stored size up to which a
  producer's segment is held in its module's pack.
- `--fail-on error|warning|info` on the `argus` escript and `mix argus`:
  exit 1 (raise, for the task) on a finding at that severity or above, as
  the configuration sets it, where `--fail-above` counts every finding.

### Fixed

- beam_spy `~> 0.2.2`: on OTP 29, a module an OTP 27 or 28 compiler built
  whose type table holds a union of an atom and a bitstring is extracted,
  its operands' types as `any`, instead of failing whole (OTP 29.1
  converts such an entry to a bitstring of unit 0 and then refuses it).
- `String.to_atom(Atom.to_string(a))`, and other reads of an atom's own
  name back, are no longer reported as atom creation.
- An exported decoder the program only ever hands literals (an `@payload`
  built at compile time) is no longer reported.
- A deserialization without `:safe` is reported once per call, its
  finding covering the compressed-ETF form too.
- `receive_in_callback` reads a receive's timeout from the callback that
  passes it: an `after` whose parameter a callback passes as `:infinity`
  is untimed, a warning, rather than "timed, so it cannot hang" (new
  `timeout` column).
- `races` tells apart the tables one `:ets.new/2` site makes per element
  (in a closure or a comprehension) by the struct field each is read
  from, so a read of one table no longer pairs with writes to another:
  on roux, three of nine race findings were such pairs. Such a table is
  named "the table kept under :field".
- `races` counts no `:ets.setopts/2` or `:ets.give_away/3` as a rival
  write: they write no rows.
- An engine whose memory report (`Argus.FlowLog.Engine.usage/1`, which
  `mix argus.flowlog bench` reads) times out stops, rather than reading
  that late reply as the answer to its next request.

### Changed

- `System.cmd`, `:os.cmd` and `System.shell` are their own sink,
  "Subprocess execution", reported only where a request or an exported
  function's caller hands in what runs: a constant program with constant
  arguments (`rustc -vV`) is not. A quoted positional parameter of a
  literal `sh -c` script is data, not code.
- `binary_to_term` of a BEAM file's chunks, or of a file under the build
  directories, is its own finding (`artifact_decode`), at info, with the
  advice to analyze untrusted code in a short-lived VM: such bytes hold
  atoms and funs `:safe` refuses.
- An unsafe_input finding's frame says whether an export's caller's
  argument reaches the sink or the export only calls into it (`via`
  column of `sink_export`).
- New facts `command_data_args` and `decoded_origin`
  (`Argus.Extractors.DecodedOrigin`), a schema shape change.
- High synchronous fan-in counts the modules that call a server directly
  (a client module's wrapper is one caller, not its callers), and only a
  server its callers share and that answers in its own handler: a
  process per start (unnamed, or one per key) or one that hands each
  request to another is not a bottleneck. `sync_call_fan_in` gains a
  `waits` column; where every call waits `:infinity`, the finding no
  longer says callers start timing out.
- A `:global.trans` over the local node alone is no longer reported as a
  lock without a retry bound: it releases the lock when its function
  returns, raises or dies, so retries would only turn waiting into a
  spurious `:aborted`. A local `:global.set_lock` still is.
- `yield_linked` is reported only where the code expects a crash from
  the yield (an `{:exit, _}` match in the yielding function, its callees
  or its callers): `Task.yield(t, ms) || Task.shutdown(t)` is the
  timeout idiom, not this bug. A library task's exit names `Task.yield`
  beside `Task.await`.
- New layer-2 relations `recv_timeout_param` and `compares_exit` (schema
  shape change).
- A run writes about half the files it did: a module's per-producer fact
  segments up to 4 KB stored are held in its pack rather than as files of
  their own, and module traces join the module's trace pack (a cold run
  over roux, 82 modules: 2,271 files and some 7,000 file-system events
  before, 1,050 and 3,400 after). Relation digests, kept solves and
  finding identities are unchanged, and packs written before still read.
- Contributors: the test suite keeps its blob store under
  `$XDG_CACHE_HOME/argus/test/<checkout>/store`, out of the working tree
  editors watch, rather than in `_build/test/argus/store`
  (`ARGUS_TEST_STORE` names another); the daily collection removes the
  stores of checkouts whose build is gone. Remove an old
  `_build/test/argus/store` by hand. Where a checkout has no `tmp/` yet,
  the suite links it into the same directory, so `@tag :tmp_dir` tests'
  files stay out of the tree too; remove an existing `tmp/` to have it
  linked.
- roux `~> 0.3.6`: the blob store's collection drops a root not retained
  for 30 days, and the entries only it named, though its manifest is
  still there (a project nobody has built since: another checkout, an old
  worktree), and removes trace directories left empty, which a store
  gathered by the hundred thousand. A user's store stayed at 63 GB after
  collections; the first collection after upgrading removes what those
  kept.
- roux `~> 0.3.5`: a demand waiting on a query another process computes is
  woken also when the key's previous claimant failed meanwhile, and
  cancelling a task leaves a newer claim of its key alone; both could
  leave a long-lived caller (planchette's LSP, an IEx session) waiting for
  good.

## 0.23.1 — 2026-10-13

### Fixed

- A system without CA certificates (a slim container) no longer crashes the
  run that downloads the prebuilt engines: the download fails, saying so
  and how to install them, and is tried again an hour later.
- A remembered failed download names the file that keeps it, so the
  escript's and the rebar3 plugin's users, who have no `mix argus.flowlog
  build`, can try again at once by removing it.
- The `:argus` compiler says `:noop` for a run that found nothing new
  though it rewrote its manifest: a beam merely touched, or read again
  (with roux 0.3.4) because it was written too soon before the last run
  to trust its stamp, which every compile after an edit did once.

### Changed

- The rebar3 plugin, `rebar3_argus` 0.1.1, carries 0.23.0's `--offline`: it
  downloads no escript, and passes `ARGUS_OFFLINE=1` to the one it runs.
- roux `~> 0.3.4`, which reads a file again when its stamp was taken
  within the timestamp's granularity of its write, where an edit in that
  window could go unseen.

## 0.23.0 — 2026-10-13

### Added

- Offline mode: `ARGUS_OFFLINE=1`, or `--offline` on `mix argus`,
  `mix argus.flowlog`, the `argus` escript and `rebar3 argus`, makes no
  network call (`Argus.Offline`). argus downloads no prebuilt engines (one
  already downloaded is used), Cargo builds with `--offline`, and
  `priors: :live` answers from the cache alone, as `:cached_only` does.
  The rebar3 plugin downloads no escript, and passes `ARGUS_OFFLINE=1` to
  the one it runs. The `:argus` compiler reads `ARGUS_OFFLINE`.

### Changed

- The prebuilt engines for Linux are built for musl and linked static
  (`x86_64-unknown-linux-musl`, `aarch64-unknown-linux-musl`), and every
  Linux of the architecture uses them. 0.22.0's, linked against glibc 2.34,
  did not run on NixOS without nix-ld, on Alpine, or on Debian 11, Ubuntu
  20.04, RHEL 8 and Amazon Linux 2, which needed Rust instead. A release's
  CI checks each Linux bundle is static, and that its tool runs on Alpine,
  NixOS and Debian 11. `mix argus.flowlog bundle` on Linux needs
  `ARGUS_FLOWLOG_TARGET` set to the musl target, which every build then
  uses. A glibc Linux still takes a glibc bundle when a package offers no
  static one (0.22.0's).

### Fixed

- A machine without Rust runs the analyses on the release's prebuilt engines,
  as 0.22.0 meant it to (#12). `mix compile`, `mix argus` and the escript
  asked only whether Rust was installed, and skipped every analysis when it
  was not, or when `rustc -vV` failed (a version manager's shim with no
  version set) or named a release older than 1.88. When neither Rust nor
  the bundle can be used, the message gives both reasons.
- Prebuilt engines that do not run on the machine are no longer used. Their
  executables are linked for a generic system, which NixOS cannot load
  without nix-ld: `mix argus.flowlog build` failed there with
  `{:flowlog_tool, 127, ""}`, even with Rust installed. argus now runs the
  bundle's tool before using the bundle; with Rust it builds the toolchain
  and engines instead, and without it says why the bundle cannot help. A
  tool already installed from such a bundle, which does not run, is replaced
  along with the engines beside it.
- A failing `argus-flowlog-tool` is described by its exit status and output,
  not as a raw `{:flowlog_tool, status, output}` term.
- A failed download of the prebuilt engines is not tried again for an hour.
  A machine without Rust or a network tried at every compile, waiting out
  the connection each time. `mix argus.flowlog build` tries again at once.
- A no-op `mix compile` is several times faster than on 0.21 and 0.22 (the
  argus compiler over a 268-module project: about 0.5s, where it took 2.5s
  with a fresh manifest and 5.5s with one grown by edits), and the
  compiler's manifest no longer grows (#11). Since 0.21 the manifest kept
  every per-function extraction entry, about 360 per module, under keys that
  move with the compiler's generated function names. It grew with every
  edit and every switch between argus versions, and every run restored all
  of it. Those entries now live only in memory for the session: content
  traces in the blob store already carry their rows across runs. A manifest
  written by 0.21 or 0.22 shrinks on the first run after the upgrade. Needs
  roux 0.3.3, which drops the entries a run restores outdated and never
  demands; before it, they were kept forever and rewrote the manifest on
  every run.
- argus checks that its FlowLog cache directory is the user's own before
  downloading a prebuilt bundle into it or running the bundle's tool, as it
  already did before building or running an engine there.
- When the prebuilt engines could not be used (a failed download, offline, a
  bundle that does not run here), the message leads with that, and names Rust
  as the other way, rather than opening with "install Rust". A failed
  download is said in words ("cannot connect to github.com:443: non-existing
  domain"), its URL once.
- A tool that does not run says why: the dynamic loader it names is not on
  the system (NixOS), the system's glibc is older than the one it needs, or
  (permission denied) the cache is on a filesystem mounted noexec.
- A build of the FlowLog toolchain that fails is tried once per run, not once
  per analysis, and its error leads with the cause: without a C compiler,
  "linker `cc` not found" and how to install one, not a "could not compile"
  line per crate.
- `mix argus.flowlog build`, `status` and `clean` no longer compile the
  project, which ran its analyses first. `status` says whether the prebuilt
  bundle is downloaded, and why it is not used.
- Without a home directory (`HOME` unset), argus keeps its caches under the
  system's temporary directory, in a directory of the user's own, rather
  than failing. A cache directory argus cannot create says so and names the
  variable to set: for the engines, rather than calling it untrusted, and for
  the blob store, a run goes on with a temporary store (a Nix build's
  sandbox). An empty `XDG_CACHE_HOME` is ignored, as the specification says,
  rather than putting the store in a relative path.
- A download of the prebuilt engines stopped part way (a VM killed) no longer
  leaves its partial file behind for good: the next download or
  `mix argus.flowlog clean` removes it an hour on. The next engine build
  removes the crates a killed build generated.
- `mix argus` in a project with the `:argus` compiler reports each finding
  once; the compile it runs printed them too.
- An engine that stops reading before it answers (one that fails as it
  starts, on a busy machine) is reported as its exit, with what it logged,
  rather than as `:epipe`.
- The escript's error when it cannot run its analyses no longer says it was
  "configured with engine: :require".

## 0.22.0 — 2026-10-08

### Changed

- Argus solves its rules with [FlowLog](https://github.com/flowlog-rs/flowlog)
  instead of Soufflé, on Differential Dataflow. A program runs in the generic
  engine, which plans it as it starts and needs no build, or in an engine
  compiled for it, a native executable cached under `~/.cache/argus/flowlog`
  (`ARGUS_FLOWLOG_DIR`) once built (`ARGUS_FLOWLOG_ENGINE` chooses). The
  query graph keeps an engine running between solves, for as long as its
  database is open, and sends it only the rows that changed, so a rerun
  after a small edit in the same VM (an editor's session, `iex -S mix`) costs
  in proportion to the edit. Building the toolchain, or an engine, needs Rust
  1.88 or newer (`cargo` on `PATH`, in `~/.cargo/bin`, or named by
  `ARGUS_CARGO`); a release's prebuilt bundle carries the toolchain and
  argus's own engines. Soufflé is no longer used.
- Rename the `souffle:` configuration key to `engine:`, the
  `:souffle_missing` notice to `:engine_unavailable`, and
  `Argus.Driver.Result.souffle_missing?/1` to `engine_unavailable?/1`. The old
  key is rejected with a message naming the new one.
- Remove the `:souffle_bin` and `:souffle_timeout` options; use `:timeout`
  and `:workers` (engine threads, `ARGUS_FLOWLOG_WORKERS`). A solve that
  runs out of time fails as `:flowlog_timeout`.
- Rename `Argus.Schema.souffle_decls/0` to `datalog_decls/0`. Input
  declarations end in `mutable`; a custom rules file's inputs must too.
- Custom rules use FlowLog's dialect: no ADTs, `inline` relations,
  subsumption, body aggregates or `.plan`. `.limitsize` stops a solve as a
  relation grows past its limit, and a program that declares one runs in the
  generic engine. The [rule guide](docs/design/rule-style.md#the-dialect)
  lists the differences.
- The points-to stage still stops its exact program at the row budget
  (`.limitsize`) and falls back to the bounded one. The stage chosen depends
  only on the facts.
- `.facts` files escape a byte that is not part of valid UTF-8 as `\xHH`
  (`Argus.Tsv`), because engines hold symbols as UTF-8 text. `Argus.Tsv.decode/1`
  restores the bytes.

### Added

- `mix argus.flowlog build`, `status`, `solve` and `clean`: build engines
  ahead of time, show the toolchain and what is built, run a program over a
  facts directory, and remove the toolchains this argus no longer uses.
- Releases ship prebuilt engines for macOS and Linux on arm64 and x86_64
  (`Argus.FlowLog.Prebuilt`): argus downloads its platform's bundle once,
  checks it against the SHA-256 the package names, and runs its own
  analyses without Rust. `ARGUS_FLOWLOG_PREBUILT=0` turns it off. `mix
  argus.flowlog bundle` and `prebuilt` make a release's bundles.
- Engines missing from the cache are built in one Cargo build that compiles
  them side by side (`ARGUS_FLOWLOG_BUILD_JOBS`), and so are the engines
  asked for while another build runs, whoever asks for them
  (`Argus.FlowLog.Builder`).
- The generic engine (`argus-flowlog-tool serve`) runs any program argus can
  host without compiling it: argus's own, an edited copy, or a rules file of
  your own, at once and without Rust where a release's bundle supplies the
  toolchain. On a 544-module project it gives the compiled engines' results
  on every built-in program, its first solve within 1 to 2.4 times theirs
  and a one-row edit as fast. It keeps each program's plan by digest, so it
  starts again in milliseconds. `ARGUS_FLOWLOG_ENGINE=compiled` (or
  `Argus.FlowLog.engine/2`'s `:engine`) builds an engine for every program
  instead; the generic engine has no averages,
  user-defined functions, or columns other than symbols, numbers, booleans
  and tuples of them, and a program using one is built.
- An engine keeps no copy of its inputs' files: a commit names the file each
  changed input was last committed from (`Argus.FlowLog.Engine.commit/6`
  takes `{path, previous}`), which the engine checks against a digest and
  diffs. A held input whose file the store has collected is loaded by a new
  engine. On Ash's dependencies each analysis's engine holds 8 to 24 per cent
  less.
- A run that ends with its session (a compile, `mix argus`, an escript,
  `Argus.Run`) stops each engine as its solve returns, rather than holding
  every one until the run ends (`Argus.FlowLog.Pool.keep/2`): on a
  544-module project its engines peak at 400 to 590 MB together instead of
  1.2 GB. A session kept open (an editor's) keeps them.
- An engine runs a worker thread per 8 MB of its program's input, from one to
  four (`Argus.FlowLog.workers/2`), instead of always four: every worker
  holds its own copy of the dataflow's operators, about 60 MB of the largest
  analysis's over no rows at all. Over 96 modules the engines of every
  analysis keep 1.15 GB instead of 2.1 GB; over 18, 490 MB instead of 1.66 GB.
  `ARGUS_FLOWLOG_WORKERS` and `:workers` still name a count.
- Argus reads its rules, a solve's facts and outputs, the beams it
  disassembles and its priors cache directly (`Argus.RawFile`) rather than
  through the VM's file server, the one process that otherwise serves every
  file read of the VM in turn. Runs side by side in one VM (an editor's, a
  test suite's) queued there; a beam is read once instead of three times, and
  `mix argus.debug` copies a bundle's rules and facts directly.
  The `rustc` and `cargo` found for a `PATH` are kept for the VM, as the
  toolchain already was, so a run no longer searches the `PATH` and runs
  `rustc -vV` to learn whether it can solve.
- Finding the built-in analyses loads only the modules named
  `Argus.Analyses.<Name>`, not every module of the application: a fresh VM's
  first query, such as each `mix compile`'s, no longer loads all of argus
  first. Under the test build, whose fixtures are compiled into it, that was
  2,900 modules and three seconds of every peer's first graph.
- `mix argus.flowlog solve PROGRAM FACTS_DIR --profile` (and
  `Argus.FlowLog.run/3`'s `:profile`) reports where a solve's memory and
  time went: the arrangements holding the most updates and the operators
  that ran the longest, each named by its relation or rule expression
  (`σ(call_edge by 0)`, `(σ(a by 1) ⋈ σ(b by 0))`). It reports a solve a
  `.limitsize` stopped too, as far as it got.
- Engines report their starts and commits as telemetry
  (`[:argus, :flowlog, :engine, :start]` and `:commit`, with durations).
- `ARGUS_FLOWLOG_BUILD_PROFILE=quick` builds the engine of a program argus
  does not ship (a rules file of your own) unoptimized: about three times
  faster to build, and about three and a half times slower to solve. argus's
  own programs are always built optimized. argus's test suite builds its
  tests' programs so.
- `mix argus.flowlog bench FACTS_DIR` measures each program over a facts
  directory in fresh engines: its time from scratch, its one-row edits' commits,
  the engine's peak memory and what it kept, and a digest of every output.
  `--save` keeps a run and `--against` compares with one, naming each output
  whose rows moved (`Argus.FlowLog.Bench`). `mix argus.flowlog facts OUT_DIR`
  extracts the facts it reads from a corpus checkout or from beams.
- `Argus.FlowLog.Engine.usage/1` reports the memory an engine holds now and has
  held at most: its footprint on macOS, its resident set elsewhere.
- `mix argus.corpus diff` lists every finding a change added or removed
  across the corpus's checkouts since their baselines, by title, with each
  checkout's function and line; `mix argus.corpus accept` takes the findings
  as they are as the new baseline. The first run of a checkout records its
  baseline, and the corpus test says in brief what moved after each run.
  `ARGUS_CORPUS_ONLY` narrows `fetch`, `tally`, `diff` and `accept` as it
  does the test. An analysis that degraded in a run (a solve that timed out
  on a loaded machine) is named, and its findings are neither compared nor
  taken.

- Extractors `Argus.Extractors.Docs` (`doc_hidden`: the functions that
  `@doc false`, a default argument's extra arities or a `@moduledoc false`
  module hide) and `Argus.Extractors.Quoted` (`quoted_call`: the calls a
  macro's quoted code makes, and whether each runs in a function the quote
  defines or where the macro expands). New relations `call_tag_arity` and
  `fun_built` (stage 0), `raise_source`, `command_fixed`,
  `call_arg_config`, `sink_arg_config`, `decoded_bytes_value`,
  `ets_key_element`, `ets_written_when_found` and
  `mnesia_written_when_found`. Extractor helpers `Argus.Extractor.AnswerSides`,
  `Argus.Extractor.Argv`, `Argus.Extractor.NeverReturns`,
  `Argus.Extractors.ErrorHandling.RaiseSources` and
  `Argus.Extractors.ParamFlow.Counters`, and the functions
  `Argus.Extractor.Helpers.beam_source/1`,
  `Argus.Extractor.Identity.key_elements/4` and `tuple_element_elements/5`,
  `Argus.Extractors.ApiCalls.deserialization_sink?/1` and
  `fixed_command?/3`, `Argus.Extractors.ProcessRegistry.returns_to/2`, and
  `Argus.Extractors.ParamFlow.Propagators.element_call/1` and
  `counted_call/1`.

### Removed

- `Argus.Extractor.Helpers`'s deprecated delegates (`add_fact/3`,
  `resolve_register/3`, `spell/1` and the rest moved by concern in 0.20):
  call `Argus.Extractor.Facts`, `Resolve`, `Identity`, `Terms` and `Shapes`
  directly. `Argus.Extractor.Helpers.register/1` went too: it is
  `Argus.Instr.register/1`. `Argus.Extractor.Dispatch.labels/1` is
  `Argus.Instr.labels/1`.
- `Argus.Pipeline.Emit.emit_module/6`'s imports and attributes, which it
  ignored: it is `emit_module/4`, and `Argus.Pipeline.Emit.emit/1` emits a
  module's disassembly.
- `Argus.Pipeline.Normalize.func_id/3`, a delegate: call
  `Argus.InstrId.func_id/3`.
- `Argus.Analysis.concerns/0` and `Argus.Analysis.Sets.concerns/0`, a list
  kept by hand of the built-in analyses' names: call
  `Argus.Analysis.builtin_analyses/0`.
- `Argus.Report.Notice.config_renamed/2`: only `Argus.ConfigError` used it,
  and it says the same.
- `Argus.Config.all_analyses/0`: pass `analyses: :all`, or read
  `Argus.Analysis.set(:all)`.
- `Argus.Report.severity_rank/1`: it is `Argus.Findings.severity_rank/1`.
- `Argus.Analysis.Catalog.priv_dl/1`, which forwarded to `Argus.Dl.path/1`.
- Functions nothing called: `Argus.Pipeline.rows_iodata/1` (use
  `Argus.Tsv.encode/1`), `Argus.Pipeline.Writer.append/2`,
  `Argus.Priors.derive/2` and `read_facts/2`, `Argus.Specs.shapes/2`,
  `Argus.Cfg.Function.region/2`, `Argus.Instr.Reaching.prepare/2`,
  `Argus.Purity.Effects.protocol_modules/0` and `pure_modules/0`,
  `Argus.FlowLog.Pool.discard/1`, `Argus.FlowLog.Engine.manifest/1`,
  `Argus.FlowLog.Toolchain.available?/0` (use `Argus.FlowLog.available?/0`)
  and `min_rustc/0`, `Argus.Dl.Embedded.size/0`, `Argus.Driver.cache_dir/0`,
  `Argus.Extractors.ParamFlow.Bounded.literal_lists/4`, and
  `Argus.Extractors.ParamFlow.Propagators.bif?/1` (use `bif_positions/2`).

### Other changes

- False-positive fixes from a triage of 53 Hex packages' findings:
  - `unsafe_input`: an export hidden from the docs that the program itself
    calls is not a way in (its callers decide), nor is a `__name__` hook
    only a macro's expansion calls; a command whose arguments are literal
    on every path (through joins, `++` and private helpers) is fixed, and
    so is `mix` with a literal task that runs no code its arguments name;
    bytes an authenticated decryption or MAC check (`Plug.Crypto`,
    `Phoenix.Token`, `MessageEncryptor`, `MessageVerifier`) returned are
    the server's; a sink only the application's config reaches is not the
    request's; and a helper only Mix tasks or test support reach is
    tooling.
  - Bounded sinks: a bound survives any call on bounded values that reads
    no state, dispatches no protocol and runs no code of its choosing
    (String, Integer, Atom, Base and the like), though no longer a bound
    that describes a fun; a key found in a literal map is bounded to its
    keys; and the counter `Enum.with_index`, `Stream.with_index` or
    `:lists.enumerate` pairs an element with is no caller's data.
  - `mailbox`: a timer loop's rearm is followed only along calls made on
    every path, so a retry armed behind a `case` is not periodic; a
    clause open to a request's shape (`cmd when is_atom(cmd)`) takes the
    module's own requests of that shape; and a yielded linked task is
    reported only when its body can fail.
  - `shutdown`: a stop reached only from `terminate/2` does not pair with
    a monitor, nor does one a function hands to a spawned process after
    it demonitors;
    a dynamic child of a tree member is a member, with its own lifetime;
    a server trapping exits needs an `{:EXIT, ...}` clause only beside a
    link other than its parent's; and a `start_link` into code argus does
    not analyze starts a process of its own.
  - `startup` and `coupling`: DETS is local, not distributed; a stored
    local capture is a fun, not a call; a start that compares
    `:already_started` adopts its running child; a caller that makes its
    registrations again on the keeper's restart loses none; and a task
    started under a `Task.Supervisor` in `init/1` acknowledges first.
  - `failure`: the level gate Elixir's `Logger` compiles is part of its log
    call; a `whereis` a private function returns is judged at its
    callers, a cast of it is no use that can fail, and a comparison with
    a value that is never nil decides it; and a call to a local function
    that never returns raises.
  - `races` and `exposure`: ETS tuple keys of another arity or literal
    are another row; a write that only the read finding the row decides
    is an overwrite, not a claim; and a secret's name followed by a word
    about it (`_jti`, `_id`, `_prefix`, `_last4`, ...) is metadata.
- Extraction precision fixes: an init/1 that spawns on another node is a remote
  wait at startup (Elixir compiles `Node.spawn` to the `:erlang` spawns that
  take a node, which were not read); `:rpc.multicall/4` is told
  `multicall(Nodes, M, F, A)` from `multicall(M, F, A, Timeout)` by any
  argument that says which, and a call that says neither names no parameter
  its timeout; a task held under a literal key of a map that `Map.update/4`
  or `Map.update!/3` updates by a key it does not know stays in the map,
  and is reported when the map is dropped, rather than escaping into the
  update's fun; a gen_statem's `{:ok, state, data}` and a gen_event handler's
  `{:ok, reply, state}` arm no idle timeout; and `length/1` of a list built
  onto a tail nothing resolved is unknown, not its cells' count.
- Add a Breeze terminal explorer with `mix argus.debug explore`: search relations,
  filter and page through rows, inspect column and producer descriptions, follow
  IDs and rule references to source, and browse retained successful solves.
  Save each new solve's metadata for accurate historical inspection. Breeze is
  an optional dependency for projects using Argus.
- Add `mix argus.debug` and `Argus.Debug` for retaining editable analysis bundles,
  inspecting relations by named columns, probing intermediate rules, resolving
  IDs to source, and rerunning solves. Add executable contributor walkthroughs.
- Separate CFG-derived extraction from pipeline lifecycle management and organize
  shutdown rules by defect family. Share named-column row selection between
  debugging and fixture assertions.
- Create empty fact files for declared custom extractor outputs, including when
  the extractor emits no rows.
- `shared_store_site_lift` derives only the sites and values a claim asks
  about. On large projects it had enumerated every pairing, which made the
  `races` analysis take minutes and gigabytes.

## 0.21.0 — 2026-10-06

### Added

- Detect unenforced cryptographic verification, compressed ETF allocation,
  runtime template evaluation, SQL injection, unescaped HTML, upload filename
  traversal, and non-atomic shared-store claims. Real EEF CNA advisory revisions
  join the corpus, with fixed revisions checked where the vulnerable path is removed.
- Follow actual same-module helper and callback returns when tracking input.
  Security facts retain exact value/field identities, guards and verification-result
  uses, so unrelated checks cannot suppress a finding.
- Extraction now uses the function query graph and reverse dependency tracking
  by default. Unchanged functions reuse their facts and prepared data; unrelated
  input edits skip validation. Packed traces reduce small-file storage overhead.
  Fact assembly merges only requested relations and deduplicates rows in one pass.
- Returning to a cached module version reuses the finished fact pack after
  checking its code, schema and specs, avoiding function validation and merging.
- Restored module queries check their completed trace before visiting function
  queries. Fact assembly caches a small pack descriptor instead of another copy
  of the rows, and name-specific extractors skip functions that cannot emit facts.
- Cold extraction shares the specs source context and discovers packed traces
  once per module. Handle, socket, TLS and process-registry extractors skip
  functions whose instructions cannot produce their facts.

### Changed

- Rename `Argus.Extractors.PidFlow` to `TermFlow`.
  General `pid_{arg,return,result,object,field,base,sets,load}` relations become
  `value_*`; process `pid_{call,message,register,send,signal,remote,probe}`
  relations become `process_*_source`. Update custom extractors and fact consumers;
  the old module and relation names are removed.

### Removed

- `Argus.Schema.version/0` and the schema version number. Nothing in argus
  read it; schema changes are recorded here instead.

### Fixed

- On Elixir 1.20, Ecto's generated `Repo.query/1,2` (the default-argument
  versions of `query/3`) were no longer recognized as generated: argus reported
  them as SQL injection and stopped checking the SQL their callers build, such
  as `MyRepo.query!("SELECT ... '#{name}'")`. A module's own default-argument
  functions also looked macro-generated. Both are fixed, on 1.19 and 1.20.
- "Async task never awaited" now follows each task itself, not the function that
  starts it (#10). Awaited tasks started in a comprehension or an `Enum`
  callback, such as `tasks = for a <- as, b <- bs, do: Task.async(...)` followed
  by `Task.await_many(tasks)`, are no longer reported; dropped ones are now
  caught, such as `_ = Enum.map(urls, fn url -> Task.async(...) end)`, or tasks
  started beside another task the function does await. A task handed somewhere
  argus cannot follow (a send, an unmodeled call, a public function's return) is
  not reported.
- A task stored in a map under a literal key and read back with a dynamic one,
  such as `Map.get(jobs, key)` after `Map.put(jobs, :a, Task.async(...))`, is no
  longer reported as never awaited. argus cannot tell which value such a read
  returns, so it treats the task as handed somewhere it cannot follow.
- An `async_nolink` task's reply and `:DOWN` are reported as unhandled only when
  that task is not collected: collecting it in a helper, or after `Enum.map`, no
  longer triggers "No handle_info/2 clause", and collecting a different task no
  longer hides it. `Task.Supervisor.async/3` and `async_nolink/3` are now
  recognized.
- Deadlock and startup checks treat a function as waiting on exactly the tasks
  it awaits, wherever they were started: `init/1` awaiting tasks a comprehension
  started now waits on their work, and awaiting one task no longer counts as
  waiting on another.
- "Task.async in library code" is noted only when the program collects that
  task, not any task.
- Monitors taken in an `Enum.map` callback, such as `refs = Enum.map(pids, fn
  pid -> Process.monitor(pid) end)`, and released by a later `Enum.each` that
  receives each ref's `:DOWN` (or demonitors it), are no longer reported as
  "Monitor left live". A wait that may give up (a receive with a timeout), or a
  call that may stop early (`Enum.find/2`), still is.
- A socket handed to another process by a helper (`defp give(sock, pid), do:
  :gen_tcp.controlling_process(sock, pid)`), from around a closure, or through a
  captured `&:gen_tcp.controlling_process/2`, now counts as handed off: its
  close messages are no longer reported as unhandled. Ports handed off with
  `port_connect` likewise.
- Start results thrown away are reported as "Start result ignored" (and a capped
  `Task.Supervisor.start_child` as unchecked) wherever they are discarded: in an
  `Enum.each` or `Enum.any?` callback, or in a list from `Enum.map`, a
  comprehension (any number of generators, or a filter) or a fold that the
  caller, or a helper's caller, drops, such as `_ = for a <- as, b <- bs, do:
  Agent.start_link(...)`. A list whose elements are matched, or that a public
  function returns, is the caller's to check.
- A monitor ref thrown away by any library call that ignores its callback's
  result, such as `Enum.filter(pids, fn pid -> Process.monitor(pid) end)`, is
  now reported as dropped, not only one thrown away by `Enum.each` or
  `:lists.foreach`.
- Processes spawned in an `Enum.map` callback and monitored afterwards, as in
  `Enum.each(pids, &Process.monitor/1)`, are no longer reported as "Unlinked
  process spawned".
- Count a `trap_exit` set by a function a `proc_lib` start runs when that
  function goes on to enter its own module's loop
  (`gen_server:enter_loop(?MODULE, ...)` or `gen_statem:enter_loop/4,5,6`):
  the process becomes that module's server, so its trap is the server's.
  Servers started this way (the pattern ranch documents for protocols) were
  reported as never trapping exits, and their `terminate/2` cleanup as skipped
  on shutdown.
- Accept `--color always` and `--color never` in the escript. Both crashed with
  "not an already existing atom", which broke `rebar3 argus` in a terminal,
  since the plugin passes `--color always` there.
- Preserve map/access defaults, send results and fields of dictionary-held
  containers in value provenance. Recognize compound literal map keys and
  reject cyclic positional list summaries. Intraprocedural value
  flow converges without a fixed iteration cutoff; explicit solver budgets
  fail visibly rather than returning incomplete facts.
- Recognize finite atom values passed through private helpers, recursive
  non-executable term validation, and context-specific HTML escaping. Unknown
  callers, incomplete validation, and unchecked alternatives remain reportable.
  A validated compiler copy no longer stands in for an unchecked sibling.
  Finite lists retain their bounds through reversal; custom protocol output is
  not assumed finite merely because its input is fixed.
  Character bounds survive recursive helpers and tuple returns, and numeric
  equality preserves the distinct values that can produce different atom names.
- Treat generated Ecto Repo query wrappers as SQL APIs and check statement
  construction at their callers, including default-argument calls. Bound query
  values do not count as statement construction. SQL joins retain caller-supplied
  separators independently of escaping in their mapping callbacks.
- Keep captured ETF decoders reportable when direct callers reject compression.
- Exclude known boolean schema policy flags from secret-exposure findings.
  Hash-named secrets retain a lower severity redaction warning without being
  described as reusable credentials.
- Exclude fully literal shell commands from unsafe-input findings. Deserialization
  warnings now state when custom recursive validators are unproven.
- Refresh cached specs when a transitive remote type changes, including recent
  equal-size BEAM replacements with the same modification timestamp.
- Recognize exception data returned as maps, closures or the exception class,
  avoiding false reports that a catch handler swallows the exception.
- Follow tuple values to actual returns when classifying callbacks. Overwritten
  tuples and call arguments no longer count as callback return values.
- Recognize `from` retained in the callback state or used after constructing a
  `:noreply` tuple, avoiding false reports of missing replies.
- Silence Souffle warnings during analysis and fix singleton-variable warnings
  in the shipped rules. A separate compile check keeps warnings visible in CI.
- Follow process starts through wrappers when checking monitor lifetimes.
  Monitoring a process the caller just started no longer looks like a repeated
  monitor leak. A wrapper must return the start's result on every path.
- Recognize task factories that return their task after doing other work, so
  `task = Task.async(fun); log(task); task` is not reported as an unawaited task.
- Distinguish gen_statem clauses by both event type and content. Separate
  `:internal` events no longer share state updates, and `:info` clauses handling
  `:DOWN` are recognized correctly.
- Tie a monitor's bookkeeping to the fields, ETS writes, or returned values
  that actually keep its ref or pid. Resetting an unrelated counter or buffer
  no longer looks like dropping the monitor's record.
- For monitors created only when a lookup fails, check whether the store used
  by that lookup loses the entry. Removing a separate record no longer implies
  that the next lookup will create another monitor.
- Detect monitor leaks when a state reset discards the only retained reference.
  Resetting one field remains safe when another still holds the ref.
- Keep unread options unknown instead of treating them as absent defaults.
  This applies to child restart/type settings, DynamicSupervisor limits,
  exit trapping, ETS options, and GenServer registration. Child-spec options
  and overrides are resolved from the arguments supplied at each start.

### Schema changes

Custom Datalog consumers must account for:

- New TermFlow relations: `element_fun` (the program's fun a library call runs
  on each element), `task_op_source` (what a Task operation is handed) and
  `value_escape` (a value handed where value flow cannot follow it). TermFlow
  now follows every value through the standard library's collection calls
  (`Argus.Extractors.TermFlow.Library`), emitting `element` `value_arg`s,
  `value_result`s naming the fun a call runs, and objects for what calls answer.
  Enumerating a map yields `{key, value}` pairs (`pair <map>` in points-to), a
  map key that is not a literal is held under `@key`, and `**` reads any field.
- `element_fun`'s `answers` column says whether the library call keeps or drops
  what the fun answers.
- `result_lost` (ErrorHandling): a call to an ok/error API (or
  `Task.Supervisor.start_child`) whose result is never read, in place or
  wherever it is handed back (`Argus.Extractor.ResultFate`).
- The points-to stage stages `task_handled` (which Task operation is handed
  which task) and `task_escapes` (tasks whose handle goes where value flow
  stops), from `clientlib/task_handles.dl`.
- `answers_call` and the replacement of `monitor_started` with
  `monitor_answer`, which follows results through wrappers.
- `clause_event`, the `statem_insert.content` column, and gen_statem clause tags
  that include the event content.
- `child_spec_option`, `shorthand_arg`, `shorthand_option`, and explicit `own`
  or `dynamic` values in child specifications.
- `trap_flag_unread` for exit-trapping settings that cannot be resolved.
- `returned_field_from`, `returns_from`, and `monitor_kept`, replacing
  `monitor_clause`. The final `monitor_kept` column, `holds`, distinguishes
  retained refs from retained pids.
- `acquired_if_absent`, which links an acquisition to the store it checked.
- `call_arg_param` and `call_arg_runtime` for parameter and runtime-callback origins.
- `security_arg_*`, `security_value_*` and `security_result*` for exact argument
  identities, field provenance, safety/limit proofs and checked or discarded results.
- `etf_decode_site`, `etf_compression_rejected`, `code_template_site`, `code_call`,
  `code_arg_identity`, `code_site_gate`, `sql_input`, `sql_input_safe`,
  `html_output_site`, `html_input_escaped`, `upload_path_use`, and
  `upload_path_leaf_safe` for operation-specific security evidence.
- `shared_store_*` relations for store/key identities, conditional claims,
  locks and callback returns.
- `decoded_term_validated` for a recursive validation proof tied to the exact
  decode result, and `sql_call_input` / `sql_call_input_safe` for SQL construction
  at callers of generated query APIs. The unsafe-input analysis consumes these
  relations; compressed ETF allocation remains a separate check.

## 0.20.1 — 2026-09-29

### Changed

- Require Elixir `~> 1.19`, up from `~> 1.18`. OTP 28 remains required.
- Upgrade roux to `~> 0.2.3` for concurrent cache access and dependency-tracking
  fixes.

### Fixed

- Restore finding locations on OTP 29, whose disassembler returns resolved
  line locations. Correct function-boundary detection on OTP 29 and for the
  first function in each module on OTP 28.
- Read OTP 29 native-record instructions and Elixir 1.20's membership and
  `Process.send_after` calls correctly.
- Sort analysis results consistently across Souffle versions.
- Re-extract modules when cached blobs disappear, instead of repeatedly
  failing the run or losing finding locations.
- Skip corpus pairs whose pinned toolchain is missing or whose repository
  cannot be fetched, with the reason shown. Existing checkouts remain usable,
  and Git no longer waits for interactive credentials.

## 0.20.0 — 2026-09-27

### Upgrade notes

- **Package and application rename:** replace `{:panoptes, ...}` with
  `{:argus_beam, "~> 0.20"}` and application references or configuration for
  `:panoptes` with `:argus_beam`. Modules remain under `Argus`. Install the
  escript with `mix escript.install hex argus_beam`; its command, the Mix
  compiler, `mix argus`, and the `argus:` project setting keep their names.
- **One analysis backend:** Scry's incremental query graph is now part of
  Argus. `Argus.run_analyses/2`, `Argus.analyze/3`,
  `Argus.Analysis.extract_facts/3`, and `Argus.Findings.run/2` use it. The old
  batch options now raise `ArgumentError`:

  | Removed option | Replacement |
  |---|---|
  | `backend:` | There is one backend. |
  | `cache:` | `store:` for the blob store; `manifest:` to retain the graph between calls. |
  | `solve_cache:` | Solves are cached in the store automatically. |
  | `facts_dir:` | Use `Argus.Analysis.run_rules/3` to solve an existing extraction. |
  | `extractors:` | Remove the override; use `Argus.Pipeline.extract/2` for a custom extraction. |
  | `relations:` | The Datalog program determines its inputs. |

- `Argus.Souffle.run/3` also rejects `solve_cache:`, and
  `Argus.Souffle.input_relations/2` no longer accepts `programs:`.
- Removed the batch cache APIs (`Argus.Cache` and its submodules,
  `Argus.Souffle.Cache`), `Argus.Findings.Runner`, `Argus.BeamDigest`,
  `Argus.Symbols`, and interned facts (`Argus.Facts.intern/2`,
  `materialize/2`, `decode/2`). `Argus.Facts.decode/1` remains. Use
  `Roux.Code.beam_digest/2` for BEAM digests, `Argus.Graph.Code.closure/1` for
  code dependencies, and `Argus.Graph.Reads` for graph schema reads.
- Removed `Argus.Pipeline.Shards`, `run_shards/3`, `extract_shards/3`, and
  `Argus.Pipeline.Writer.digests/1`. Use `Argus.Pipeline.extract_module/2`
  for per-producer extraction. `Argus.Specs.interface_digest/2` replaces
  `environment_digest/1`.
- Removed the analysis aliases introduced in 0.17 and `mix argus.migrate`.
  Upgrade from 0.16 or earlier through 0.19, or use the name mapping below.
  A finding's `analysis` and `concern` now always match.
- Replace `mix argus.corpus prune` with `argus gc` or `mix argus gc`.
  Old `<checkout>/.argus-facts` stores are unused and can be removed.
- Cache roots must belong to the current user and must not be writable by
  other users. For an older cache rejected with `Roux.Blob.TrustError`, run
  `chmod go-w <root> <root>/FORMAT`, or remove it and let Argus recreate it.
- Fact schema advances to 154, with positional changes to facts and analysis
  outputs. Regenerate facts and update custom consumers against the schema
  declarations. Removed bytecode relations `move`, `allocate`, `deallocate`,
  `try_end`, and `module_attribute` must be read from disassembly instead.
  Fact fields now escape backslashes, tabs, newlines, and
  carriage returns; use `Argus.Tsv` when reading or writing them. Missing
  relation files raise `Argus.MissingRelationError` instead of meaning an
  empty relation. Relations used only by in-process passes are exported only
  when a selected custom program reads them.

### Added

- Incremental extraction, solving, and finding construction backed by roux.
  Unchanged inputs reuse cached results; extractor edits invalidate the affected
  producer. Standalone rule comments and blank lines do not invalidate solves.
  The store uses `ARGUS_CACHE_DIR`, then `$XDG_CACHE_HOME/argus/store`, then
  `~/.cache/argus/store`; `ARGUS_NO_CACHE` uses a temporary store.
- The `rebar3_argus` plugin is available on Hex.
- Process and ETS identity tracking through parameters, return values, state,
  closures, messages, registrations, and the process dictionary. A bounded
  fallback prevents large points-to analyses from exhausting their budget.
- A `races` concern for registry, ETS, and Mnesia check-then-act races, including
  lost updates, missing-row crashes, stale refills, uniqueness checks, and
  publishing an index before the referenced row exists. Findings identify the
  competing operation and the harm it can cause, including across helpers.
- Mailbox findings for messages a server or spawned process cannot handle,
  repeated timer loops and subscriptions, and message registrations during a
  LiveView's static render. Sources include timers, monitors, sockets, ports,
  node events, linked exits, task results, and late replies to timed receives.
- Findings for local-only BIFs applied to potentially remote pids, RPCs to
  unexported functions, and files, sockets, or ports dropped without closing.
- Findings for named ETS tables created in a server's `start_link`, socket
  calls without timeouts inside callbacks, synchronous calls to self, and
  Broadway producers that keep fetching while draining.
- Unsafe decompression checks and request entries for Phoenix controller
  actions, WebSock handlers, and ThousandIsland handlers. Input tracking now
  follows regex results, template assigns, helper returns, and more conversions.
- Optional priors for a value's source, whether a peer answers locally, and
  whether code is used only by tools or tests. Findings retain their structural
  evidence and label any heuristic severity adjustment.
- `Argus.Driver` and `Argus.Located` provide shared project execution and
  source locations for frontends. Findings and related frames carry `file`,
  `line`, and `end_line`.
- Corpus support for pinned OTP/Elixir versions, project subdirectories,
  umbrella apps, and Git submodules.

### Changed

- Coupling findings now identify state or registrations lost when a sibling
  restarts. Calls between siblings alone no longer imply restart coupling.
  ETS restart checks ask whether the reader outlives the owner; owner-lifetime
  uncertainty stays at `:info`.
- Monitor findings are unified as `mailbox.monitor_leak`, with evidence that
  repeated execution leaves a previous monitor live. `unconsumed_monitor` and
  `monitored_entry_removal` are removed. Timed-wait leaks are now warnings.
- Retire `mailbox.partial_handler`: a missing catch-all alone is no finding.
  `unhandled_info` reports concrete message sources, and `unhandled_timeout`
  reports gen_statem timeouts with no matching clause.
- Code execution reachable from a request is at least a warning; proven input
  flow remains an error. Recognized tooling and test-support code is graded
  one severity lower, subject to that floor.
- `reply_defect` kinds `self_call`/`self_cast` become
  `unhandled_call`/`unhandled_cast`. In
  `coupling.rest_for_one_orphaned_children`, `confidence` becomes `basis`,
  and its `named` value becomes `resolved`.
- Shared models distinguish process ownership, code that runs once or repeats,
  startup before acknowledgement, exit trapping at a call site, and named or
  unnamed ETS tables. Analyses use these definitions consistently.

### Fixed

- Supervision extraction handles more Erlang and Elixir child-spec forms,
  runtime list construction, helpers, overrides, and shorthand restart/type
  settings. OTP starts also identify callback behaviours when an attribute is
  absent.
- Startup and blocking checks distinguish local locks from cluster locks,
  finite retries from unbounded retries, and a caller's work from spawned work.
  Awaited tasks still contribute dependencies; acknowledged startup work does
  not hold the parent. Call cycles may contain more than two servers.
- Shutdown checks follow the supervisor's `:shutdown` reason through helpers,
  respect stop order, and require the relevant call to be protected by its
  exception handler. Cleanup of an owned ETS table that dies automatically is
  not reported as lost cleanup.
- Task and monitor checks account for the actual reply handler, release path,
  process, and ref. An unrelated handler or demonitor no longer suppresses a
  leak. Ignored Task.Supervisor starts matter only when a child limit may apply.
- gen_statem extraction follows event redispatch and helper transitions;
  self-loops no longer hide terminal or unreachable states. Only returned
  timeout actions count as armed.
- Unsafe-input checks respect finite allowlists while preserving findings for
  input that escapes them. Literal commands found on `PATH` stay safe, while
  dynamic shell or interpreter arguments remain code-execution sinks.
- Effects checks recognize `Repo.transact`, more network and broadcast APIs,
  and effectful BIFs. They associate each transaction with its own closure and
  report spawned work at the spawn, rather than duplicating its later effects.
- Secret classification distinguishes secret values from public keys and
  references to secrets. TLS checks use each connection's options instead of
  an unrelated `:verify_peer` elsewhere in the module.
- Findings and evidence point to the relevant call, clause, field, or module
  declaration. One malformed result row degrades that row without discarding
  the rest of its analysis.
- Extraction handles improper literals, register lifetimes, exception paths,
  and binary construction consistently. A failed extractor preserves the
  module's other facts and reports the failure. Facts are deterministic across
  VMs and do not invoke the analyzed code's `Inspect` implementations.
- Souffle processes stop when their caller dies or their deadline expires.
  Concurrent derivations no longer overwrite or remove one another's outputs.

## 0.19.0 — 2026-09-22

### Added

- Track request data into unsafe operations through `call_arg_derived` and
  `sink_arg_derived`. Proven flow is an error at any call depth; unproven paths
  retain their distance-based severity.
- Detect process API calls that differ from the program's prevailing result
  or exception handling (`failure.inconsistent_handling`).
- Detect registry and ETS check-then-act races. Atomic updates and handled
  `{:error, {:already_started, pid}}` outcomes avoid the corresponding finding.
- Optional model priors for secret fields, input sources, and process roles.
  `priors: :off` is the default; `:cached_only` is offline and deterministic,
  while `:live` requires `TYPESAFE_API_KEY`. `mix argus.priors` manages cached
  answers. Priors may add findings or adjust severity, never remove structural
  findings. Results gain `provenance` and `confidence` fields.

### Changed

- Fact schema advances to 42. `name_lookup` replaces `whereis_call`; new facts
  cover data flow, result handling, guarded creates/writes, and priors.
  `sink_reachable` gains `source` and `permille`; `sibling_dependency` gains
  `basis` and `permille`.

### Fixed

- Preserve dataflow through binary construction and matching.

## 0.18.1 — 2026-09-21

### Fixed

- Remove compiler warnings from interleaved callback clauses and misplaced
  function documentation.

## 0.18.0 — 2026-09-21

### Changed

- Consolidate output relations by defect, using columns to distinguish
  variants. Custom consumers must update to these relation names:

  | Concern | Previous relations | Replacement |
  |---|---|---|
  | `coupling` | `one_for_one_coupling`, `suspect_nonpermanent_dependency`, `cached_sibling_pid` | `sibling_dependency` |
  | `effects` | `purity_violated`, `effect_in_transaction` | `effect_in_context` |
  | `failure` | `swallowed_error`, `erpc_transport_unhandled`, `rpc_result_unhandled` | `unhandled_failure` |
  | `failure` | `unchecked_start_child`, `whereis_race` | `unchecked_result` |
  | `failure` | `unlinked_spawn`, `exit_in_callback` | `orphan_process` |
  | `shutdown` | `cleanup_never_runs`, `cleanup_unclear`, `terminate_may_be_truncated` | `cleanup_defect` |
  | `shutdown` | `trap_exit_without_handler`, `trap_exit_without_exit_clause` | `unhandled_exit_signal` |
  | `shutdown` | `terminate_calls_sibling`, `callback_stops_sibling` | `teardown_touches_sibling` |
  | `shutdown` | `deliberate_termination_while_monitored` | `kills_monitored_child` |
  | `mailbox` | `handle_info_without_catchall`, `handle_info_partial`, `nolink_messages_unhandled`, `statem_timeout_unhandled`, `state_missing_info_catchall` | `partial_handler` |
  | `mailbox` | `leaked_monitor`, `monitor_never_released`, `monitor_ref_discarded` | `unconsumed_monitor` |
  | `mailbox` | `leaked_async_task`, `yield_on_linked_task`, `linked_task_in_library` | `task_result_defect` |
  | `mailbox` | `unhandled_self_message`, `never_replies`, `call_never_replied` | `reply_defect` |
  | `blocking` | `timeout_chain_risk`, `blocking_cast_handler`, `timeout_insufficient` | `call_chain` |
  | `blocking` | `infinity_timeout_in_chain`, `rpc_without_timeout`, `rpc_in_genserver_callback`, `global_blocking_op` | `unbounded_wait` |
  | `blocking` | `blocking_receive_in_callback`, `receive_in_callback` | `receive_in_callback` |
  | `startup` | startup dependencies, ordering, supervisor calls, locks, and remote operations | `blocks_on_peer` |
  | `startup` | `blocking_recv_in_init`, `connect_in_init_without_backoff` | `unbounded_effect_in_init` |
  | `startup` | `init_timeout_deferral`, `continue_crash_loop_risk` | `deferral_defect` |
  | `startup` → `blocking` | `mutual_continue_deadlock` | `call_cycle`, with `phase = continue` |

- An init call to a later sibling produces one deadlock finding, with the
  supervision tree as evidence, instead of separate deadlock and order findings.
- Call-cycle edges, bottleneck callers, and sink endpoints become related
  evidence rather than standalone findings. Use `Argus.Findings.build/2` to
  attach them and `Argus.Analysis.finding_relations/1` to list finding outputs.
- Support per-variant deduplication keys and empty leading/trailing CSV columns.

## 0.17.2 — 2026-09-21

### Fixed

- Preserve Unicode and comments when `mix argus.migrate encore` rewrites pinned
  counts. Zero counts spanning multiple concerns now migrate to each concern.
  `--analyzer` limits which analyzer maps are changed.

## 0.17.1 — 2026-09-21

### Fixed

- Include `mix argus.migrate` and `Argus.Migrate`, omitted from the 0.17.0 tag.

## 0.17.0 — 2026-09-21

### Changed

- Group analyses by the defect they report. Old names remain aliases for two
  minor releases, and findings gain a `concern` field. The migration is:

  | Previous analysis | Concern |
  |---|---|
  | `atom_safety`, `request_surface`, `unbounded_dynamic_children` | `unsafe_input` |
  | `secret_exposure`, `tls_verification` | `exposure` |
  | `purity`, `transaction_safety` | `effects` |
  | `timeout_chain`, `call_cycle`, `process_bottleneck`, `callback_receive` | `blocking` |
  | `one_for_one_coupling` | `coupling` |
  | `sync_call_in_init`, `deferred_startup_deadlock` | `startup` |
  | `shutdown_safety` | `shutdown` |
  | `unlinked_spawn` | `failure` |
  | `message_contract`, `reply_contract` | `mailbox` |
  | `unsafe_task` | `failure` for ignored starts; `mailbox` for task lifetime/replies |
  | `monitor_leak` | `shutdown` for deliberate termination; `mailbox` for leaks |
  | `process_registry` | `structure` for duplicate names; `failure` for unchecked lookups |
  | `gen_statem` | `state_machine` for state structure; `mailbox` for replies/messages |
  | `supervision` | `coupling`, `structure`, `startup`, `shutdown` |
  | `distributed` | `blocking`, `structure`, `startup`, `failure` |
  | `error_handling` | `blocking`, `startup`, `shutdown`, `failure`, `mailbox` |

- Add named analysis sets: `:all`, `:default`, `:security`, `:effects`, `:otp`.
- Add `mix argus.migrate encore MANIFEST` to migrate pinned counts and identify
  counts that require review because their old analysis spans several concerns.

## 0.16.0 — 2026-09-21

### Changed

- Consolidate shared call-reachability, closure, receive, exception, effect,
  process, supervision, and startup definitions in the Datalog client library.
  Finding behavior is unchanged.

## 0.15.0 — 2026-09-16

### Changed

- Match timer cancellation to the timer's actual state field, including helper
  functions. A flush must accept that timer's message. Findings name the field
  and message, with separate verdicts for distinct timers.
- Schema 36 adds `timer_ref`, `timer_cancel`, `timer_store`, `returns_call`,
  `recv_pattern`, and `call_arg_field`; `timer_arm` gains `literal`.

## 0.14.1 — 2026-09-16

### Fixed

- Recognize blocking receives as timer flushes, including a receive used only
  when `cancel_timer` returns `false`.

## 0.14.0 — 2026-09-16

### Added

- Findings for unchecked RPC failure results, timer cancellation without a
  flush, unhandled `async_nolink` task messages, startup connects without a
  deferral path, callbacks stopping supervised siblings, and cached sibling
  pids under `one_for_one`.
- Schema 35 adds `rpc_result`, `callback_ref_head`, and `timer_arm`.

### Fixed

- Recognize gen_statem generic timeouts built at runtime or returned as a
  single action. Match their event type correctly and count them as a
  reconnect path.

## 0.13.2 — 2026-09-16

### Fixed

- Count a gen_statem timeout as armed only when the action reaches the
  callback's return.
- Require dual-restart-authority findings to monitor the child that was
  started, and resolve the correct argument of `:erlang.monitor/2`.
- Classify monotonic-time calls as time effects, avoiding cleanup warnings for
  terminate callbacks that only timestamp and log.

## 0.13.1 — 2026-09-16

### Fixed

- Read callback catch-alls across clause heads and shared tests without
  mistaking state patterns or body fallbacks for message coverage.
- Count Elixir's `send/2`, as well as Erlang's send instruction, as a source of
  self-messages.

## 0.13.0 — 2026-09-16

### Added

- A corpus of before/after bug-fix pairs, with `mix argus.corpus fetch|tally`
  and `mix argus.pins` for maintaining corpus inputs.

### Changed

- Schema 34 records catch tags per clause and exception class; `catch_tag`
  gains `class`, and unused `catch_handler` is removed.
- Missing-catch-all findings require an identifiable mailbox source. Catch-all
  detection asks whether every message is accepted, independent of state shape.
- Follow ETS table names through helper parameters and attribute work to the
  process whose callbacks run it.
- Startup checks include bare receives; foreign-child checks include
  Task.Supervisor. Calls protected by a matching `:noproc` catch stay quiet.
- Resolve dynamic process targets more conservatively from message tags.
  Cycle-edge and timeout-chain outputs gain an inference column (`tag` or
  `static`), and findings identify inferred edges.

### Fixed

- Preserve gen_statem caller/event aliases when revisiting control-flow blocks.

## 0.12.1 — 2026-09-16

### Fixed

- Attribute foreign children and ETS reads to the process running the code,
  including work in helper modules.
- Recognize gen_statem replies deferred by retaining `from` in a tuple or a
  saved event register.

## 0.12.0 — 2026-09-16

### Added

- Resolve dynamic process-call targets from unambiguous message tags, staged
  in `call_tag.facts`.
- Findings for partial message handlers, terminate callbacks calling siblings,
  foreign dynamic children, permanent ConsumerSupervisor children, competing
  restart authorities, and shared state initialized after children start.
- Findings for incomplete `:noproc` catches, unhandled erpc transport errors,
  ETS reads during owner restarts, unbounded socket/receive waits in init,
  gen_statem calls with no reply, and linked-task lifetime mistakes.
- Schemas 32–33 add unreplied gen_statem calls, child restart policies,
  post-start calls, `:DOWN` matching, and exception-handler facts.

### Changed

- Call-chain and message analyses read staged tags instead of positional
  bytecode relations, reducing unnecessary recomputation.

### Fixed

- Do not treat a dynamic call handled by another module as a self-message.

## 0.11.0 — 2026-09-16

### Upgrade notes

- The package and OTP application become `panoptes`; update dependencies and
  application references from `:argus` to `:panoptes`. The `Argus` namespace
  stays the same. This rename is superseded by `argus_beam` in 0.20.
- Remove `mix argus`, `scripts/analyze_project.exs`, and `Argus.Report`.
  At this release, Scry provides project integration and Argus provides the
  engine API. `mix argus.gen.dl` remains a maintainer task.

## 0.10.0 — 2026-09-16

### Added

- Interned fact storage through `Argus.Symbols`, a pluggable symbol store, and
  `format: :interned` in `Argus.Pipeline.extract/2`. `Argus.Facts.intern/2`,
  `materialize/2`, and `decode/2` convert between fact representations.

## 0.9.1 — 2026-09-16

### Fixed

- Report unchecked `Process.whereis/1` results rather than every lookup.
  Schema 31 adds the `whereis_call.checked` column.
- Treat literal commands with dynamic argv as safe from shell injection.
  Shells and interpreters with dynamic arguments remain sinks.

## 0.9.0 — 2026-09-12

### Changed

- Stream extracted facts per module instead of holding the whole program's
  facts in memory. Stage only relations used by the selected analyses.
- Replace full call-graph closures in built-in analyses with searches seeded
  by the operations each rule needs. `call_reachable` remains available to
  custom programs; `same_process_reaches` is removed.
- Limit concurrent Souffle solves to four by default; `:concurrency` overrides it.

### Fixed

- Remove `mix argus` work directories after a run.

## 0.8.1 — 2026-09-12

### Changed

- Fail before extraction when Souffle is missing and show installation guidance.

## 0.8.0 — 2026-09-12

### Changed

- Consolidate shared Datalog definitions, call-site indexing, and API extraction.
  Extractors declare their relations through `relations/0`.
- Schemas 29–30 move `tuple_literal` to layer 1 and standardize `rpc_call`
  timeouts: `-1` for infinity, `0` for unknown.
- Return only declared analysis outputs and clean up generated directories.
  `Argus.Findings.run/2` accepts an existing `:facts_dir`.

### Fixed

- Recognize Erlang application-owned ETS tables and resolve gen_statem state
  function IDs correctly. Do not treat unresolved via targets as modules.

### Removed

- Autoresearch tooling and batch harness scripts.
- `Argus.Origins`, `Argus.Resolution`, `Argus.Pipeline.read_facts/1`,
  `Argus.Facts.canonicalize/1`, the report `:facts` option, and
  `Argus.Schema.fetch!/1`, `arity/1`, `field_names/1`, `souffle_decl/1`.
- Souffle's `:fallback_rules` option and `_argus_mode` result key.
- The unused CFG client library and relations `module_info`, `import_ref`,
  `recv_end`, `make_fun`, `tuple_field_access`, `unhandled_op`,
  `deferred_reply`, `delayed_message`, `sync_call_via`, `via_tuple`,
  `registry_op`, and `gen_event_handler`.

## 0.7.3 — 2026-09-11

### Changed

- Lower the Elixir requirement to `~> 1.18`; OTP 28 remains required.

## 0.7.2 — 2026-09-11

### Changed

- Startup waits on a running server require an unbounded operation in its
  handler; starting a child alone no longer qualifies.
- Grade deliberate normal stops of permanent children as `:info`.
  Orphaned-child findings are warnings for resolved holders and informational
  when the holder is inferred.

## 0.7.1 — 2026-09-11

### Added

- Detect discarded monitor refs through schema 28's `monitor_ref_dropped` fact.

### Changed

- Follow monitor-lifetime helpers through closures and recognize bookkeeping
  removal outside callbacks.

## 0.7.0 — 2026-09-11

### Added

- Schema 27 records supervisor management calls, callback stop reasons and
  timeouts, gen_statem event clauses, and `handle_info` message coverage.
- Recognize calls/casts through gen_statem, GenStateMachine, and GenStage, and
  callback behaviours used by Connection and Postgrex wrappers.
- Findings for trapped exits without a handler, permanent children stopping
  normally, interruptible init timeouts, monitor lifetime mistakes, growing ETS
  tables, orphaned dynamic children, startup waits on supervisors, and
  unhandled gen_statem timeout events.

### Fixed

- Preserve child-spec order when literal and runtime elements are mixed,
  resolve default child modules from options, and form valid state-function IDs.

## 0.6.1 — 2026-09-11

### Changed

- Extract supervision trees outside Supervisor modules, follow child specs
  through helpers and comprehensions, and read runtime-built strategy options.
- Resolve callback modules in explicit start specs and reject unrelated tuples
  or behaviour modules mistaken for children.

## 0.6.0 — 2026-09-11

### Changed

- Schema 26 adds `conditional_call`; stage 0 adds `unconditional_call_edge`.
  Consumers projecting fact directories must supply the new stage output.
- `sync_call_in_init` gains `kind` (`conditional` or `unconditional`) and
  distinguishes optional blocking paths in its wording.

## 0.5.1 — 2026-09-11

### Changed

- Distinguish call and cast coupling. Cast-only dependencies are informational,
  and findings point to the coupling call.
- Startup calls with unknown ordering are informational; proven deadlocks
  remain errors. Modules with a `handle_info/2` are treated as task consumers.
- Omit embedded `file`/`line` metadata from literals to avoid invalidating
  semantic facts after source-only edits.

## 0.5.0 — 2026-09-11

### Added

- Structured findings through `Argus.run_analyses/2`, with source anchors,
  related locations, anchor labels, remediation help, and deterministic
  deduplication.
- Purity contracts through `Argus.Purity`, with verified, violated, and
  unprovable outcomes; callback-receive checks; and unsafe-operation checks
  rooted at request handlers.
- Generated Souffle declarations through `mix argus.gen.dl`, instruction-ID
  helpers, and line resolution through `Argus.Lines`.
- In-memory BEAM extraction, public `Argus.Pipeline.write_facts/2`, and
  `Argus.Analysis.run_rules/3` for consumers managing their own facts.
- Port extraction, broader DynamicSupervisor/via-name support, and
  post-dominators/control dependence in `Argus.Cfg`.
- Autoresearch commands for measuring and comparing corpus results.

### Changed

- Split positional data from stable facts: `function_entry` replaces the
  entry column of `function_def`; `supervisor_site` holds the tree location;
  `call_arg` loses its site and gains a separate `call_arg_forward` relation.
- Call and receive facts carry their enclosing function. Stage 0 materializes
  `call_edge` and `call_site`; built-in analyses no longer read `instruction`.
- Analysis outputs gain call-site and witness columns. Custom row consumers
  must update their positional readers, including the leading `id` in atom
  safety and `whereis_race` outputs.
- `line_info` resolves actual source lines for each instruction, including
  OTP 28 debug markers. `statem_state` gains `site`; `global_register` gains
  arity; `spawn_call` and other call facts carry more context.
- Extraction order and finding deduplication are deterministic.
- Use the workspace beam_spy dependency for its Line-chunk fixes.

### Fixed

- Do not verify purity through unknown protocol dispatch. Classify Path
  operations individually, honor local purity contracts, and resolve literal
  `apply` targets.
- Preserve dataflow through call arguments and results; handle improper lists
  and unknown values without crashing or emitting false literal identities.
- Avoid Souffle partial string conversions whose safety depended on evaluation
  order. Remove unused CFG materialization from ordinary solves.
- Recover supervisor children from runtime-built lists and keep same-module
  children with distinct registered names separate.
- Correct state discovery and initial-state extraction, avoid false synchronous
  chains through pure helpers, recognize propagated/re-raised exceptions, and
  require actual process interaction for startup ordering findings.
- Detect ignored start results and dependencies on temporary children. Do not
  report equal default timeouts as insufficient or global registration with a
  conflict resolver as lacking one.
- Give concurrent VMs separate temporary directories so runs cannot overwrite
  one another's facts.

### Removed

- Duplicate coupling/order findings, unused state-machine coverage output, and
  `Argus.Schema.Pin`. Schema versioning remains available to consumers.

## 0.4.0 — Unreleased

### Added

- Opt-in `coverage` analysis for unresolved extraction and missing detail:
  supervisors without children, servers or registered names without traffic,
  unused ETS tables, and state machines without transitions.
- `imprecision` facts and tracing helpers record where extractors fall back to
  unknown values. Tracing is disabled for ordinary analysis runs.

## 0.3.0 — Unreleased

### Added

- Deferred-startup checks for `handle_continue` cycles, later-sibling calls,
  parent-supervisor calls, and caught deadlocks that can become restart loops.
- gen_event calls, DynamicSupervisor children, PartitionSupervisor child specs,
  closure call edges, via names, delayed messages, and deferred replies.
- Better parameter, destructuring, and pure-BIF resolution. `:global` lock
  checks distinguish retrying operations from zero-retry attempts.

### Changed

- Include deferred-startup checks in the default correctness set.
- Remove the unused `process_monitor` relation.

## 0.2.0 — Unreleased

### Upgrade notes

- Rename `Argus.Extract`, `Argus.Normalize`, and `Argus.Emitter` to
  `Argus.Pipeline`, `Argus.Pipeline.Normalize`, and `Argus.Pipeline.Emit`.
- Remove the generic dataflow analyses (`cfg`, `callgraph`, `callgraph_ctx`,
  `reachability`, `reaching_def`, `liveness`, `dominators`, `loops`,
  `tail_call`, `constant_propagation`, `function_summary`, `message_flow`),
  plus `phoenix_security` and `resource_lifecycle`. Custom rules can still
  use the shared Datalog library.
- Inline `Argus.Souffle.CLI` into `Argus.Souffle` and remove DOT output.

### Fixed

- Discover dependencies through Mix's project paths and skip stale BEAMs for
  unloaded modules instead of crashing.

## 0.1.0

Initial research release with 28 analyses covering dataflow, BEAM/OTP defects,
and framework checks.
