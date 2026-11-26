# Working on Argus

Argus extracts facts from compiled BEAM files and runs Datalog analyses on
FlowLog engines (`Argus.FlowLog`): Differential Dataflow programs that the query
graph keeps between solves and feeds only the rows that changed. A program runs
in the generic engine (the toolchain's tool, `serve`), which plans it as it
starts, or in an engine compiled for it, once built.
The Hex package and OTP application are `argus_beam`; modules use `Argus`.

## Setup and checks

Use Elixir 1.19 with OTP 28 or Elixir 1.20 with OTP 29 (CI uses
1.19.4 / 28.3 and 1.20.4 / 29.1), and Rust 1.88 or newer
(`cargo` on `PATH`, in `~/.cargo/bin`, or named by `ARGUS_CARGO`). Released
prebuilt engines are fetched automatically when available. If neither Rust nor
a usable prebuilt bundle is available, `mix test` excludes the tests tagged
`:flowlog` locally; under `CI` a missing toolchain is an error. Tag a new test
that solves with `@tag :flowlog`,
or its `describe` or module with `@describetag`/`@moduletag`; where most of a
module or `describe` solves, tag it and opt the rest out with `flowlog: false`.

`mix test` prepares the toolchain before the first test, building it with Rust
or fetching a released prebuilt bundle when Rust is unavailable. A source build
takes minutes the first time and after an edit under `native/flowlog`; a cached
toolchain needs no rebuild. Programs use an installed compiled engine when
available, otherwise the generic engine. With the generic engine, a rule edit
needs no build: an edited rule runs on the next solve. `mix argus.flowlog build`
compiles argus's own programs' engines (`ARGUS_FLOWLOG_ENGINE=generic` keeps
the generic engine; `compiled` builds every program's engine, minutes each).

```sh
mix deps.get
mix format --check-formatted && mix compile --warnings-as-errors && mix credo --strict && mix dialyzer
mix test
bin/argus
```

Three checks, in order of how often they run:

- **The fast check, before every commit**: format, compile with warnings as
  errors, credo and dialyzer (the second line above; well under a minute once
  the PLT is built), and the test files the change touches.
- **The suite, once, at the tip of a branch**: `mix test`, with the rows of
  the table below that apply. Do not rerun it for each commit.
- **The milestone report, once a milestone that changed extractors, tables or
  rules is done**: `mix argus.corpus milestone --base REV` and
  `mix argus.changes --base REV`. Both print what moved for a person to
  judge; neither fails because something moved.

A test should say what argus reports, not how the tree is spelled: this
pattern is reported as this kind of finding, here; this near-identical one is
not. Tests that fail on any change and are fixed by recording them again are
not wanted. Goldens are kept where the text is the product (rendered
reports, diagnostics) or stands in for a service (priors cassettes).

`bin/argus` runs argus's analyses over argus itself (`argus.config`) with a
pinned, released escript rather than the code under analysis, so an edit that
breaks an analysis cannot hide its own findings. Bump `version` and `sha256`
in it after a release.

Run checks relevant to the change; documentation-only edits need no tests. Start
with the affected test files. Plain `mix test` leaves out the closed-issue corpus,
which fetches and compiles external projects: `mix test --only corpus` runs it.

Use `ARGUS_ROUX_PATH=../roux` with Mix commands when testing unreleased Roux
changes. The locked Roux release already includes the query deadlines, packed
traces and reverse dependency tracking needed for extraction.

| Change | Additional checks |
|---|---|
| Analysis rules | A fixture module that is reported beside the nearest one that is not, under `test/fixtures/kinds/`, and a test in `test/kinds/` that names the finding's kind (`Argus.Test.Kinds`: `assert_reports found, Module, {:fun, 1}, "relation/kind"`, `refute_reports found, Neighbour`); add a corpus pair for a new bug class. |
| A table of calls (`lib/argus/rules/clientlib/*_tables.ex`) | `mix test test/clientlib/api_forms_test.exs` asks argus about every form of each call a table names (each exported arity, what the compiler emits for it, the module it is also listed under) and fails on a form the table does not cover: add the row, or list the form with its reason in `test/clientlib/api_forms_exceptions.exs`. |
| Schema, cache keys or producer dependencies | `mix test --include identity_verify`; use `ARGUS_NO_CACHE=1` to compare fresh results when needed. |
| Query graph or incrementality, or a rule that reads across modules | `mix test --only parity`: incremental against batch, and each kinds fixture family alone against the family among the others (`test/kinds/isolation_test.exs`). |
| Frontends or packaging | `mix test --include escript --include rebar3 --include gleam` with the relevant tools installed. |
| FlowLog toolchain (`native/flowlog`) | `mix test test/argus/flowlog` (and the suite) runs the tool crate's unit tests, `cargo fmt --check` and `cargo clippy -D warnings`, once per version of the sources; `test/argus/flowlog_test.exs` checks both engine kinds. |
| A rule or engine change meant to be faster | `mix argus.flowlog bench FACTS_DIR --save before.json` before, `--against before.json` after: every output must be the same rows. `mix argus.flowlog facts DIR --checkout NAME` extracts a corpus project's facts. |

For a focused corpus run, use `ARGUS_CORPUS_ONLY=redix#334 mix test --only corpus`
with an ID from `test/corpus/pairs.exs`. A rule's reach is every other finding in
the corpus, not only its pairs'. `mix argus.corpus milestone` compares the
checkouts that between them hold every kind of finding the corpus holds
(`test/corpus/milestone.exs`), which is the run to read at a milestone;
`mix argus.corpus diff` compares every checkout, and is for hunting a rule's
false positives while writing it, not a step of every change. Either lists each finding added
(`+`), removed (`-`) or changed (`~`: the same analysis, title, severity, function
and line, with another detail, help or related frames; the lines that went and
came are shown) since the checkouts' baselines, and `mix argus.corpus accept`
takes the current findings once the moves are intended. Do not update expected
output merely to make a failure disappear.

- **Which baseline.** A plain `diff` compares with this worktree's own baseline
  (recorded by a checkout's first run, or by `accept`; the corpus test prints the
  same comparison in brief). `accept` and a first run from a clean tree also record
  the baseline for the argus commit, under
  `~/.cache/argus/corpus/.baselines/<commit>/<elixir, otp and mix env>/`, shared by
  every worktree. In a fresh worktree, compare with the commit you branched from
  and skip the accept: `MIX_ENV=test mix argus.corpus diff --base main`. If no clean
  run recorded that commit, the command fails at once and says how to record it
  (`mix argus.corpus accept` in a clean checkout of it, same `MIX_ENV`). A tree with
  uncommitted changes never writes a commit's baseline.
- **Not verified.** A degraded analysis reports nothing, so its findings are
  compared on neither side; `diff` lists every such checkout and analysis under
  `not verified`, with any checkout that could not be analyzed or has no baseline,
  and exits non-zero. `--allow-degraded` lets degraded analyses pass; rerun rather
  than reach for it. Only a run that prints `no finding moved` verified everything.
- **More projects.** `ARGUS_CORPUS_SETS=/path/to/sets.exs` adds beam sets no pair
  pins (an OTP application, a local clone) to `tally`, `diff` and `accept`; the
  file evaluates to `[{"name", ["/path/Elixir.Mod.beam", ...]}]` and stays on your
  machine. Each set is a checkout with its own baselines.
- `ARGUS_CORPUS_ONLY` narrows all of it (pairs by issue, sets by name), and
  `ARGUS_CORPUS_JOBS` sets how many checkouts run at once (four by default; after
  a rule edit, when only solves run, `ARGUS_CORPUS_JOBS=8` is about a tenth
  faster on a ten-core machine); a warm diff over a few checkouts takes seconds.

## Where to edit

- `lib/argus/pipeline/` and `extractors/`: bytecode facts and domain extraction.
  `Argus.Instr`, `Instr.Reaching` and `Extractor.Resolve` provide instruction and
  register-flow semantics; do not duplicate their instruction tables.
- `lib/argus/schema/`: relation declarations. Regenerate the rule modules
  that declare them (`lib/argus/rules/{base,layer2,priors,project}.ex`, and
  `types.ex` for their columns' types) with `mix argus.gen.rules`; do not
  edit generated modules directly. Schema shape changes require a changelog
  entry. A field's kind is its type in the rules: `:instr_id`, `:label` and
  `:module_name` (a module's name and no word for none; sealed, so a rule
  reads text as one only through `module_named`)
  are nominal types, so after typing a field run `mix herbrand.nominal` to
  see which derived columns follow (`--write` declares them) and which now
  mix two kinds; `:func_id` is the value `mfa(mod, name, arity)`, which an
  extractor writes and a reader is given as the function's ID
  (`"Mod:name/arity"`) and a fact file holds as the value's id. A column
  whose words an extractor chooses among literals of its own, whatever the
  analyzed code says, is `{:one_of, type}` of a closed type
  (`Argus.Schema.Types.closed/0`): a row with any other word is refused
  where it is handed, and a rule that compares the column with a word the
  type does not list does not compile. A word added to an extractor is
  added to its type in the same change.
- `lib/argus/rules/`: the Datalog rules, as Elixir modules (`Herbrand.Rules`);
  `docs/design/rule-style.md` describes the language. An atom names its fields
  (`spawn_call(caller: f, kind: "spawn_link")`), and may be read by position
  only when its relation has at most three columns. Fact inputs are declared `input
  name(field: type, ...)` (generated by `mix argus.gen.rules`), and a relation one program
  derives and others read is declared once, `shared: true`; there are no ADTs, `inline`
  relations or subsumption; an aggregate is a body value
  (`n = count(r(x: x))`), and a relation keeping its best row per group has a
  lattice column (`depth: min(number)`); an atom's arguments are variables,
  constants or `_` (bind an expression with `v = expr`), and a negated atom
  reads columns, not values taken apart from a tuple. A column holding a
  function is a `func_id`, the value `{:mfa, mod, name, arity}` that a rule
  builds and matches by its parts and never as text; an instruction's ID is an
  `instr_id` (`symbol` underneath). The two never join, and a `symbol` does
  not fill a column of either, so declare a new relation's columns with the
  types of what they hold. No rule module depends on another at compile time:
  `include` names a module and reads nothing of it. A relation only its own
  module names is declared `private: true`, and no other module's statement
  links against it (`H0110`): take the word off when a second module, a
  test's own program among them, comes to read it. A program names a
  private relation with its module (`argus_rules_x__name` in the FlowLog
  text), so its name is free for whoever includes the module.
- `Argus.Rules` lists each program's entry module; `Argus.Programs` declares
  the programs, and the `:herbrand` compiler links and checks them on every
  compile, reporting a fault at the rule's line, and runs argus's lints over
  the linked programs (`Argus.Lints`, `Argus.Lints.Closure`: codes `A001` to
  `A006`). Its warnings fail `mix
  compile --warnings-as-errors`; a relation kept for tests and custom
  programs is declared `library: true` (a whole module of them, `use
  Herbrand.Rules, library: true`) and keeps its declared types, and a rule
  that means to add rows to an input says `derives_input: true`. FlowLog reads `.dl` files, so
  a build writes each program as one, whole (`Argus.Rules.tree/0`), and ships the
  tree (`Argus.Dl.root/0`); nothing there is edited by hand, and nothing there is
  a library to include: a program that uses the library is a rule module
  (`{:rules, Module}`, `Argus.FlowLog.write/3`).
  `mix argus.flowlog solve PROGRAM FACTS_DIR` runs a program over a facts
  directory, a shipped one by its path in that tree (`analyses/blocking.dl`).
- `mix argus.changes` reports the programs whose plan, inputs or outputs
  moved since an earlier commit (`Argus.Changes`). A rule respelled without
  changing its meaning moves no plan, and neither does a declaration moved.
  It is a report to read, not a check: run it before and after a change
  whose reach you want to see.
- `lib/argus/flowlog/` and `native/flowlog/`: the engine toolchain. The tool
  (`argus-flowlog-tool`) inspects and generates programs; the engine host speaks
  the port protocol. Both pin FlowLog to one revision (a fork carrying fixes,
  `.dep-sovereignty/manifest.json`) with their lockfiles.
- `lib/argus/rules/clientlib/`: shared rule concepts.
  `lib/argus/rules/analyses/` detects defects; `lib/argus/analyses/` declares
  outputs and builds findings.
- `lib/argus/rules/stage0.ex`, `points_to.ex` and `values.ex`: shared
  whole-program stages (`Argus.Rules.stages/0`). A relation a stage hands to
  later programs is declared once, `shared: true`, in the stage's module
  under `lib/argus/rules/staged/`, which the stage and its readers include:
  the stage derives it and writes it (`output name, file: "name.facts"`), and
  in every other program the linker makes it an input. Nothing else lists it.
  What each stage publishes is computed from its program (`Argus.Staged`),
  and the build fails when a program reads an input that neither the schema
  nor an earlier stage provides (`Argus.Lints.Closure`). Where a declaration
  stands in its module moves no row and no plan.
- `lib/argus/graph/`: incremental extraction and solving. `Driver`, `Project`,
  `Config` and `Report` serve the Mix compiler, CLI, escript and rebar3 integration.
  Keep rendering out of queries and analyzed projects' ebins off the VM code path.
- `docs/bug-classes.md`: finding guides. Read the
  [shared model](docs/design/analysis-model.md) and
  [rule guidance](docs/design/rule-style.md) when changing analysis behavior.

## Correctness constraints

- Facts must be deterministic across VMs. Use `Argus.Extractor.Terms.spell/1` for literal values
  and sort rows derived from atom-keyed maps or sets.
- A missing relation file is an error, not an empty relation, and so is an
  input nothing writes on the query graph (`Argus.MissingRelationError`). Writers must create
  empty files for empty outputs. Stages write into private scratch directories and
  atomically install outputs; never delete files from a caller's shared facts directory.
- Keep uncertainty explicit. A suppression must establish safety for the relevant
  operation and paths; preserve a nearby defect it must still report.
- Points-to fallback must be deterministic and a superset of the full stage's
  results. Use row budgets, not elapsed time; keep the corresponding
  field-insensitive relations in `Argus.Rules.Clientlib.HubObjects` when
  extending the full stage (`Argus.Rules.Clientlib.Processes`).
- Keep shared fixpoints in stages rather than recomputing them in each analysis.
  Factor large disjunctive joins into helper relations to avoid multiplying work.
- Extractors using decoded facts must be listed in `Pipeline.typed_readers/0`, and
  their required relations in `Pipeline.typed_relations/0`.

## Cache and query constraints

- Read schema through its accessors inside the query. Do not cache returned values
  across queries. Record reads from spawned processes back in the caller with
  `Schema.Reads.record_all/1`.
- Code identity follows import closures. Dynamic dispatch needs an explicit tracked
  value or code root in `Argus.Graph.Code`. A producer's rows must not depend on
  which other producers run alongside it.
- Query values must serialize without PIDs or ETS tables. Hold referenced blobs
  with `Roux.Runtime.hold/1`; treat vanished blobs as cache misses and failures as
  transient. Do not use `:low` durability in the input-to-facts chain.
- Preserve warm-run shortcuts and the two-second guard against trusting fresh file
  timestamps. Cache-key changes must preserve incremental/fresh parity.

## Test and commit conventions

Use `Argus.Test.Memo` for shared solves, `Argus.Test.Batch` for disjoint fixture
sets, and `Argus.Test.BatchProperty` for a property's generated cases. Tests are
normally `async: true`; isolate VM-wide state with `Argus.Test.Peer` or explain why
a test must be synchronous. Deliberate rendering changes can update goldens with
`ARGUS_RECORD_GOLDENS=1`; review the resulting diff. Hold no test to a number of
seconds: a busy machine misses it. A finding's `kind` (its output relation, and
what the analysis's `kind/2` reads off the row) is what a test names; its title
and detail are prose and may be reworded.

The kinds fixtures are also the seed corpus of the metamorphic relations
(`test/kinds/metamorphic_test.exs`, `Argus.Test.Metamorphic.Relations`): each
rewrites the fixtures' program (`Argus.Test.Morph`: renamed, reordered, with dead
code, without debug information, a helper's parameters swapped, calls moved into
helpers, beside a copy of itself) and holds that argus reports it alike by kind
and place, naming no finding. A fixture module a relation does not hold of is
listed with the reason in `test/kinds/metamorphic_exceptions.exs`. A listed
module that stops differing fails the test, and its line is removed; a module
that starts to differ is a finding about the change that made it differ, to
read before it is listed. `ARGUS_PROPERTY_RUNS` sets the runs of every property
over solved programs (a handful by default). Such a property's failure prints
the knobs that reproduce it, and they are kept in the regressions file beside
the property, which every run checks first (`ARGUS_RECORD_REGRESSIONS=1` writes
them there).

A check that reruns extraction per producer should run over
`Argus.Test.FixtureSpread.spread/0`, and one that runs it once over everything over
`all/0`, rather than keeping a list of its own. Count calls with `Roux.Code.Verify`
sessions over `Argus.Test.CallCount.code/0`, in a peer from
`Argus.Test.Peer.start!(code_path: :this)`, and run peer code as closures, not
evaluated strings. Before running a second configuration, look for an equality that
makes it redundant. For example, a producer over a kept base is handed the data it
is handed afresh (`Argus.Pipeline.BaseTest`), so checking one of the two is enough.

Commit subjects use `[component] brief description`; `.presubmit.exs` defines the
checks. Keep user-facing release notes in `CHANGELOG.md`, with implementation detail
in code and commit descriptions.
