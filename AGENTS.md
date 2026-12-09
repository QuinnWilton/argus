# Working on argus

Argus extracts facts from compiled BEAM files and runs Datalog analyses over
them. The rules are Elixir modules written in Herbrand, a typed Datalog
library that lives in this tree (`lib/herbrand`) and is exported as a package
of its own by `pkg/herbrand/export.sh`, which takes the tip commit's
`lib/herbrand`, the `:herbrand` compiler, `mix herbrand.nominal`,
`test/herbrand` and `docs/herbrand`, and lays the package's own files
(`pkg/herbrand/template`) over them. argus ships the same modules itself, so
a project depends on `argus_beam` or on `herbrand`, never both. Herbrand
checks every program when argus compiles and lowers it to FlowLog, the
incremental engine argus builds and keeps (`Argus.FlowLog`, `native/flowlog`). The Hex package and OTP application are `argus_beam`; the
modules are `Argus.*` and `Herbrand.*`.

Read first, by what you are changing:

- A rule, a fact or their tests: [docs/guides/rule-author.md](docs/guides/rule-author.md),
  then [docs/design/rule-style.md](docs/design/rule-style.md).
- The rule language: [docs/herbrand/reference.md](docs/herbrand/reference.md)
  (every statement and code) and [docs/herbrand/semantics.md](docs/herbrand/semantics.md)
  (what a program means).
- What an analysis claims: [docs/bug-classes.md](docs/bug-classes.md) and
  [docs/design/analysis-model.md](docs/design/analysis-model.md).
- Code that reads facts or findings: [docs/guides/reading-facts.md](docs/guides/reading-facts.md).

## Setup

Elixir 1.19 on OTP 28, or Elixir 1.20 on OTP 29, and Rust 1.88 or newer
(`cargo` on `PATH`, in `~/.cargo/bin`, or named by `ARGUS_CARGO`). `mix test`
prepares the FlowLog toolchain before the first test: built from source
(minutes, the first time and after an edit under `native/flowlog`), or a
released prebuilt bundle where there is no Rust. With neither, tests tagged
`:flowlog` are excluded locally, and under `CI` a missing toolchain is an
error.

A rule edit needs no engine build. Programs run in the generic engine, which
plans a program as it starts, unless a compiled engine is installed
(`mix argus.flowlog build`; `ARGUS_FLOWLOG_ENGINE=generic` keeps the generic
one).

## The gates

Three, in order of how often they run. `dev/gate.sh` runs all of them for a
commit: `dev/gate.sh --fast DIR` is the fast check with the generated rules
and the documentation, and `dev/gate.sh DIR` the gate at a tip: the fast
check, the suite, and what CI does not run (the scenarios' whole product,
the other toolchain's fixtures, Herbrand's export under its faults, the
milestone report). CI runs parity and the floor toolchain's suite on every
push and the export's seeds nightly; a step named runs here too. It refuses a tree that differs from its tip, changes nothing in it,
and writes each step's log and a `summary` line (the step, its exit status,
its seconds, the commit) to `DIR`, which is outside the checkout. A step
that failed is fixed, committed and run alone: `dev/gate.sh DIR suite`. CI
runs the same script (`.github/workflows`). What a machine needs set is
read from the environment, which the script's head lists.

**The fast check, before every commit**: well under a minute once the PLT is
built, with the test files the change touches.

```sh
mix format --check-formatted && mix compile --warnings-as-errors && mix credo --strict && mix dialyzer
```

`mix compile` is itself a gate for rules: the `:herbrand` compiler links and
checks every program (`Argus.Programs`) and runs argus's lints
(`Argus.Lints`, `Argus.Lints.Closure`), each fault at its rule's line with a
code. `Herbrand.explain("H0503")` says what a code means.

**The suite, once, at the tip of a branch**: `mix test`, with the rows below
that apply. Do not rerun it for each commit.

| Change | Also run |
|---|---|
| Analysis rules | The kinds test you added, `mix test test/kinds/scenarios_test.exs`, and `mix test --only parity` for a rule that reads across modules. |
| A table of calls (`lib/argus/rules/clientlib/*_tables.ex`) | `mix test test/clientlib/api_forms_test.exs`: it asks about every form of each call a table names. |
| The schema or an extractor | `mix argus.gen.rules --check`, `mix herbrand.nominal`, `mix test --include identity_verify`. |
| The query graph, stores or incrementality | `mix test --only parity` and `test/argus/graph/store_model_test.exs`. |
| Herbrand (`lib/herbrand`) | `mix test test/herbrand test/argus/herbrand`. The first tree is exported with the package and names nothing of argus (`test/argus/herbrand/boundary_test.exs`). |
| A document with examples | `mix test test/docs test/herbrand/reference_doc_test.exs`, and `mix docs` with no warning. The examples in `Herbrand.Rules`' own documentation are held by `test/herbrand/rules_doc_test.exs`: a new one needs its setting there. |
| Frontends or packaging | `mix test --include escript --include rebar3 --include gleam`. |
| The toolchain (`native/flowlog`) | `mix test test/argus/flowlog`, which also runs `cargo fmt --check` and `cargo clippy -D warnings`. |
| A rule or engine change meant to be faster | `mix argus.flowlog bench FACTS_DIR --save before.json`, then `--against before.json`: every output holds the same rows. |

**The milestone report, once a milestone that changed extractors, tables or
rules is done**: `mix argus.corpus milestone --base REV` and `mix
argus.changes --base REV`. Both print what moved for a person to judge;
neither fails because something moved. `mix test --only corpus` runs the
closed-issue corpus, which fetches and compiles external projects
(`ARGUS_CORPUS_ONLY=redix#334` narrows it); `mix argus.corpus diff` compares
every checkout and is for hunting a rule's false positives while writing it.
`mix argus.corpus accept` takes the current findings once the moves are
intended.

`bin/argus` runs argus's analyses over argus itself with a pinned, released
escript, so an edit that breaks an analysis cannot hide its own findings.

What only work on argus needs is under `dev/`, compiled here in `:dev` and
`:test` and never in a project that depends on argus: the corpus
(`Argus.Corpus`, `mix argus.corpus`), `mix argus.changes`, `mix
argus.coverage`, `mix argus.gen.rules` and the gate (`dev/gate.sh`). A module under `lib/` names nothing there: `MIX_ENV=prod mix
compile --warnings-as-errors` is the build a dependent project makes.

Nothing argus keeps is removed by a run: `mix argus.gc` collects the store
and the toolchain directory (`Argus.Store`). The suite's own store is
collected by the suite. Every environment variable `lib` reads is read in
`Argus.Env`, which is also the table of them.

## How to

**Add or change a rule.** Edit the rule module under `lib/argus/rules/`
(`analyses/` detects defects, `clientlib/` holds shared concepts,
`staged/` declares what a stage publishes). Declare a new helper relation
`private: true`, and its columns with the types of what they hold
(`func_id`, `instr_id`, `module_name`, a union). Add a fixture module that is
reported beside the nearest one that is not, under `test/fixtures/kinds/`,
and a test under `test/kinds/` that names the finding's kind
(`Argus.Test.Kinds`). A new bug class also gets a corpus pair
(`test/corpus/pairs.exs`) and an entry in `docs/bug-classes.md`.

**Add a fact.** Declare the relation in its schema module
(`lib/argus/schema/`), write the extractor, run `mix argus.gen.rules`, then
`mix herbrand.nominal` for a typed field. A field whose words the extractor
chooses is `{:one_of, type}` of a closed type (`Argus.Schema.Types.closed/0`).
An extractor that reads decoded facts is listed in
`Argus.Pipeline.typed_readers/0`. A schema shape change is a changelog entry.

**A helper read at its callers.** The analyses read a private function that
only forwards (places arguments, tail-calls another module) or only answers
(one straight line, no call, a return) as its callers' own code
(`Argus.Pipeline.Forwarders`): an extractor or a rule that reads a call's
place needs no case for such a helper, and a fixture whose subject is what
crosses a call needs a helper that does more (binds the answer and goes on,
branches; a scenario's `:helper_works` shape). `Argus.Pipeline.extract/2` reads a module as compiled unless
`inline_helpers: true` asks for the analyses' reading; the relation
`inlined` records the difference.

**Add a module.** It is internal unless a caller outside argus is meant
to rest on it (`Argus`, "What is the API"): it says `@moduledoc false` and
keeps its documentation as a comment under that line. A module that is API
is listed in `test/argus/tiers_test.exs` and grouped in `mix.exs`, and what
it documents names only types of documented modules.

**Add a scenario class.** In the analysis's module under
`test/support/scenarios/` (an `Argus.Test.Scenarios.Class`): the class in
`classes/0`, its shape knobs in `shapes/1` (plainest first), `expectation/1`,
and the planted and repaired module in `body/3`; `shape?/1` where some
combination of the knobs' values is no program of the class. The properties (planted, repaired, noise, once, quiet)
then hold of it with no expected value written anywhere.

**Retire a hand-written test.** When a scenario class or a property holds
what a fixture test held, the test goes, in a commit of its own that names
the fault and what fails on it now: plant the fault, or read the mutation
report (`ARGUS_MUTATE=<analysis> mix test --only mutation`: a rule "killed
by a scenario" is held by the generated layer, one "seen only in the
fixtures" by the modules listed). A fixture of a shape no generator writes
(which rescue covers a read, a row only its maker can take) stays, or
becomes a knob.

**Add a named exception.** Where argus is known to get a generated case
wrong, list it with its reason: `test/kinds/scenario_exceptions.exs`,
`test/kinds/metamorphic_exceptions.exs`, `test/kinds/duplicates_exceptions.exs`
or `test/clientlib/api_forms_exceptions.exs`. A listed case must still fail;
when it stops, the test fails and the entry goes. A case that starts to
differ is a finding about your change: read it before you list it.

**See what a rule change reaches.** `mix argus.changes` names the programs
whose plan, inputs or outputs moved since a commit; a rule respelled without
changing its meaning moves none. `ARGUS_MUTATE=<analysis> mix test --only
mutation` says which rules and literals no test holds, and `mix
argus.coverage DIR` reads the run's directory (`ARGUS_MUTATE_OUT`) back as
each analysis's whole rules: held by a scenario, by fixtures alone, or by
nothing, which is a rule to delete or a scenario to write.

**Reproduce a property's failure.** It prints the knobs that reproduce it.
`ARGUS_RECORD_REGRESSIONS=1` writes them to the regressions file beside the
property, which every run checks first. `ARGUS_PROPERTY_RUNS` (argus) and
`HERBRAND_PROPERTY_RUNS` (Herbrand) set the runs of every property; unset,
each runs its own default (`Argus.Test.Runs.runs/1`,
`Herbrand.Test.Property.runs/1`), which is what a property names instead of
a count.

## What not to do

- Do not edit generated modules (`lib/argus/rules/{base,layer2,priors,project,types}.ex`)
  or anything under the shipped FlowLog tree (`Argus.RuleTree.root/0`). Edit the
  schema or the rule module.
- Do not record a golden or list an exception to make a failure disappear.
  Goldens are kept where the text is the product (rendered reports,
  diagnostics) or stands in for a service (priors cassettes);
  `ARGUS_RECORD_GOLDENS=1` records one, and its diff is reviewed.
- Do not write a test that pins how rules are spelled, a count of facts, or
  a finding's prose. Name the kind and the place, and the severity where
  the test is about it: a kind names one title
  (`test/kinds/kind_title_test.exs`), and does not decide a severity.
- Do not hold a test to a number of seconds, and do not decide a result by
  elapsed time: budgets are of rows (`limit`, `bound:`).
- Do not join a function with text, cast into a sealed or closed type, or
  parse structure back out of a string (`to_number`, `substr`: a lint
  refuses both). Encode the structure as a column or a union.
- Do not read a missing relation as empty. A missing fact file, and an input
  nothing writes, is `Argus.MissingRelationError`; writers create empty
  files for empty outputs.
- Do not write a closure over the call graph in an analysis: seed a
  component of `Argus.Rules.Clientlib.Reach`.
- Do not recompute a shared fixpoint per analysis: put it in a stage.
- Do not let a suppression rest on a similar operation elsewhere: it must
  establish safety for this operation on these paths, and keep the nearest
  defect it must still report as a fixture.
- Do not name anything of argus in `lib/herbrand` or `test/herbrand`.

## Constraints that are easy to break

- **Facts are deterministic across VMs.** Spell literals with
  `Argus.Extractor.Terms.spell/1`; sort what comes from a map or a set. A
  producer's facts do not depend on which other producers run beside it.
- **Points-to fallbacks are deterministic supersets** of the full stage's
  results, cut by row budgets. A field-sensitive relation added to the full
  stage has its field-insensitive twin in `Argus.Rules.Clientlib.HubObjects`.
- **Queries read the schema through its accessors**, inside the query, and
  cache nothing across queries. Query values hold no PID and no ETS table. A
  vanished blob is a cache miss.
- **Code identity follows import closures** (`Argus.Graph.Code`): dynamic
  dispatch needs an explicit tracked value or code root.
- **Rendering stays out of queries**, and analyzed projects' ebins stay off
  the VM's code path.

## Tests and commits

Tests are `async: true` unless they say why not; isolate VM-wide state with
`Argus.Test.Peer`. A test that solves is tagged `:flowlog`. Share solves with
`Argus.Test.Memo`, and run a property's generated cases through
`Argus.Test.BatchProperty`.

Commit subjects are `[component] brief description`; `.presubmit.exs`
defines the checks. User-facing changes go in `CHANGELOG.md` under
"Unreleased", as what changed for a user; implementation detail goes in code
and commit messages. Documentation is sentence case and present tense, says
why, counts nothing by hand, and calls an extracted fact a fact.
