# Contributing to Argus

A good first change is a finding you can reproduce in a small module. This guide
walks through one, then shows how to experiment with an analysis of your own.
You can follow it knowing Elixir and OTP; the Datalog examples introduce the
pieces as you need them.

## Get started

Use Elixir 1.19 with OTP 28, or Elixir 1.20 with OTP 29; CI tests both pairs.
Install [Rust](https://rustup.rs) 1.88 or newer for developing the FlowLog toolchain
and compiling engines.
Argus evaluates its Datalog rules with [FlowLog](https://github.com/flowlog-rs/flowlog),
which compiles each program into an engine, a native executable. Argus builds and
caches the engines itself.

```sh
mix deps.get
mix test test/analyses/exposure_tls_test.exs
```

The test command runs a small set of TLS tests. Argus prepares the FlowLog
toolchain automatically and caches it; a first build can take several minutes.
Released prebuilt engines are fetched automatically when available. With the
generic engine, editing rules needs no engine build: the next solve uses them.
`mix argus.flowlog build` optionally compiles every shipped program's engine;
`mix argus.flowlog status` shows what is built and where. Locally, tests that
need FlowLog are skipped if neither Rust nor a usable prebuilt bundle is available.

If you are working with unreleased Roux changes, set
`ARGUS_ROUX_PATH=/path/to/roux` before running Mix commands.

## Follow a finding back to its rule

Open `test/fixtures/tls_fixture.ex`. The two modules to compare are:

- `ForcesNone`, which selects `verify_none` when TLS is enabled.
- `OffersChoice`, which also supports `verify_peer`.

Argus reports the first. The second is a useful counterexample: the presence of
`verify_none` alone should not be enough to report a defect.

Save an analysis of just these modules:

```sh
MIX_ENV=test mix argus.debug capture exposure tmp/tls-tour \
  --module Argus.Test.Fixtures.Tls.ForcesNone \
  --module Argus.Test.Fixtures.Tls.OffersChoice
```

`exposure` is the analysis name. `tmp/tls-tour` is a **bundle**: a directory
containing the facts extracted from the compiled modules, a copy of the rules,
and the solver's results. Choose a new directory if you have run this before.
`MIX_ENV=test` makes the test fixtures available to the command.

You can explore this bundle interactively:

```sh
mix argus.debug explore tmp/tls-tour
```

The [Breeze](https://github.com/Gazler/breeze) explorer opens with output relations
first. Press `/` to search for `disables_verification`, then Enter to open its
rows. Enter on a row shows its named fields; Enter on an instruction or function
ID opens the application's source. Press Escape to go back. `d` shows the
relation's description and producers; `r` shows rule references, which you can
also open with Enter. `f` accepts a filter such as `setting=peer`, and `n`/`N`
page through matching rows. Press `?` for the other keys and `q` to quit.

`b` shows the bundle manifest, including the solver, optional priors, application
sources and relation producers. `t` lists retained runs; newer captures save each
successful run's column definitions and rule copy for historical inspection.
The explorer reads existing bundles without building an engine. After editing rules
or running a solve in another terminal, press `R` to load its latest results.
If you use Argus as a dependency in another project, add
`{:breeze, "~> 0.5.5"}` to that project's dependencies to enable the explorer.
If Argus was already compiled without Breeze, recompile it once with
`mix deps.compile argus_beam --force`.

The commands below let you follow the same investigation from a shell.

Now look at the report's rows:

```sh
mix argus.debug rows tmp/tls-tour disables_verification
```

A **relation** is a table. Here, `disables_verification` has a `func` column naming
the function and an `id` column naming the instruction. There should be one row,
for `ForcesNone:opts/1`. The instruction ID ends in an index such as `#8`; that
index identifies an instruction in the compiled function, not a source line.
Copy the ID from your output to find its source location:

```sh
mix argus.debug locate tmp/tls-tour 'Argus.Test.Fixtures.Tls.ForcesNone:opts/1#8'
```

To find the rule that produced the report:

```sh
mix argus.debug source tmp/tls-tour disables_verification
```

This points into the bundle's copy of `analyses/exposure.dl`: the FlowLog text
the rule module `Argus.Rules.Analyses.Exposure` is written as, which is what an
engine reads. The report comes from `unverified_tls`, whose rule reads there:

```prolog
unverified_tls(func, setting) :-
  turns_off_verification(setting, func),
  !module_offers_verification(func),
  !server_setting(setting, func).
```

Read the commas as “and” and `!` as “there is no matching row.” This rule says
that the function turns verification off, its module offers no verified
alternative, and the setting is not exclusively for a server's TLS options.
Those conditions explain why the two fixtures differ.

### Look at the rows behind that decision

The report normally hides intermediate relations. Ask the debugger to save two
of them, then inspect the verified alternative:

```sh
mix argus.debug solve tmp/tls-tour --probe unverified_tls --probe module_can_verify
mix argus.debug rows tmp/tls-tour module_can_verify
```

`module_can_verify` should contain `OffersChoice`. To see the observations that
support it:

```sh
mix argus.debug describe tmp/tls-tour tls_verification
mix argus.debug rows tmp/tls-tour tls_verification
```

`describe` explains the columns and points to the extractor that creates these
facts. The rows show `none` for both fixtures and `peer` for `OffersChoice`.
An **extractor** is Elixir code that recognizes something in BEAM instructions;
in this case, it recognizes literal TLS settings.

For larger examples, narrow the output with `--where column=value` and
`--limit 10`. `mix argus.debug relations tmp/tls-tour` lists the available tables.
See `mix help argus.debug` for the other options.

### Change the rule and see what happens

Edit `tmp/tls-tour/rules/analyses/exposure.dl`. Remove this condition from the
rule above:

```prolog
  !module_offers_verification(func),
```

Then rerun it:

```sh
mix argus.debug solve tmp/tls-tour
mix argus.debug rows tmp/tls-tour disables_verification
```

Both fixtures should now be reported. Restore the condition and rerun: only
`ForcesNone` should remain. This gives you a small way to test your understanding
before changing the project's rules.

Each solve keeps a separate result under the bundle's `runs/` directory, so you
can compare attempts. If a solve fails, inspection still uses the last successful
result. Changes to Elixir code need a new capture; changes to shared stage rules
need `solve --restage`.

The rows are evidence about compiled code, not a recording of a running program.
When an expected row is absent, inspect the tables used by its rule, as we did
above. Also inspect `extraction_error` and `imprecision` for gaps in extraction.
Bundles leave optional classifier priors empty. Source lookup uses the original
source paths, which may not exist on another machine. Before sharing a bundle,
check its facts for sensitive literals.

## Turn an experiment into a fix

Once you understand the cause, change the corresponding rule module under
`lib/argus/rules/analyses/` and add a test. The bundle's `.dl` files are written
from those modules, one file each (`analyses/exposure.dl` from
`lib/argus/rules/analyses/exposure.ex`), so the rule you edited in the bundle
is there in Elixir:

```elixir
rule unverified_tls(func, setting) do
  turns_off_verification(setting, func)
  not module_offers_verification(func)
  not server_setting(setting, func)
end
```

[Writing and changing rules](docs/design/rule-style.md) describes the language.
The next compile checks the rule and ships it; a fault is reported at its line.
Keep both a module that should be reported and
a closely related module that should stay quiet. The TLS tests demonstrate why:
a rule that catches `ForcesNone` but also catches `OffersChoice` is too broad.

Put the fixture modules in `test/fixtures/kinds/` and the test in `test/kinds/`.
`test/kinds/transaction_effects_test.exs` is a small example to copy: it says
which function is reported as which kind of finding and which neighbour is not
(`Argus.Test.Kinds`), by the finding's `kind` and not by its title, so the test
breaks only when whether the pattern is reported changes. Add
`@moduletag :flowlog` to a test module that solves rules; tests normally use
`async: true`. Older tests under `test/analyses/` assert an analysis's rows.

Before each commit, run the fast check and the test files you touched:

```sh
mix format --check-formatted && mix compile --warnings-as-errors && mix credo --strict && mix dialyzer
```

Run `mix test`, the whole suite, once when the branch is done.

If your change makes a finding disappear, check the related tests under
`test/soundness/` too: they cover cases where similar-looking code is still
unsafe. The [rule guide](docs/design/rule-style.md) explains how to write the
conditions and evidence for a finding.

### See what your change did to real projects

The tests say your rule finds what you wrote it for. The corpus (`test/corpus/`,
real projects at the commits before and after a fix) says what else it now finds
or misses. Take a baseline before you edit, then compare after:

```sh
mix argus.corpus accept
# edit the rule
mix argus.corpus diff
```

`diff` lists every finding added (`+`) or removed (`-`) since the baseline, by
title, with the project, function and line of each, and every finding that is
still there with another detail or other related frames (`~`, with the lines
that changed). Read each one: a new finding should be a real defect, and a lost
one should have been noise. `ARGUS_CORPUS_ONLY=redix` narrows both commands to
some projects' checkouts, and on a warm cache a few take seconds.

If you forgot the `accept`, or work in a second worktree, compare with a commit
instead: `mix argus.corpus diff --base main`. An `accept` from a tree with nothing
uncommitted also records the baseline for its commit, for every worktree
(`~/.cache/argus/corpus/.baselines/`), and `--base` reads that one; when the
commit has none, the command says how to record it.

A diff that could not check something says so under `not verified` and fails: an
analysis that timed out on a busy machine reports nothing, which is not the same
as nothing moving. Run it again; `--allow-degraded` accepts such a run. To check
projects the corpus does not pin, name a file of beam sets with
`ARGUS_CORPUS_SETS` (`mix help argus.corpus`).

`mix test --only corpus` checks every pair: the finding is present before the
fix and gone after it. It prints the same summary when it ends. Plain `mix test`
leaves the corpus out.

When a change is meant only to make a rule faster, its findings must not move at
all. Extract a project's facts once, measure, change the rule, and measure again:

```sh
mix argus.flowlog facts tmp/ash --checkout ash-09f4259
mix argus.flowlog bench tmp/ash --save tmp/before.json
# edit the rule
mix argus.flowlog bench tmp/ash --against tmp/before.json
```

`bench` prints each program's time from scratch and per one-row edit, and its
engine's peak and kept memory, each beside its change. It ends by saying whether
every output is the same rows, naming each one that is not.

## Understand where processes differ

The call graph can lead through a function handed to a spawned process. That
function's actions do not necessarily happen in the caller's process. When
writing a rule, choose the edge that answers your question, and walk it with a
reachability component (`Backward`, `Forward`, their `Set` forms, `Bounded`):

| What you want to follow | Edge |
| --- | --- |
| The shared call graph, including references to functions | `call_edge` |
| Work on the same process's stack | `own_stack_edge` |
| Same-process work and tasks the caller awaits | `holding_edge` |

A **component** is a reusable collection of Datalog relations and rules.
`instance` creates an instance; a rule for its `edge` says what it walks, and
its `seed` or `root` rows tell it where to start.
There is a small executable example in `examples/contributor/reachability.exs`:

```sh
mix run examples/contributor/reachability.exs
```

The script holds a rule module that includes the components, links it, and
solves it over `examples/contributor/reachability/`, a directory of input
facts with one tab-separated `<relation>.facts` file per input. It prints each
output relation and writes it to `tmp/reach/<relation>.csv`, beside the
program as the FlowLog text an engine reads (`tmp/reach/reachability.dl`).

The example compares an ordinary helper call, a detached spawn and an awaited
task. Call reach includes all three; same-process reach includes only the helper;
holding reach includes the helper and the awaited task. Read the example beside
`lib/argus/rules/clientlib/reach.ex` to see how its instances get their starting rows.
The [shared model](docs/design/analysis-model.md) explains the edge semantics.

For the trap-exit case from [PR #8](https://github.com/QuinnWilton/argus/pull/8),
start with `test/analyses/shutdown_trap_exit_test.exs` and the fixtures
`CleansUpEnteringLoop`, `LeaksEnteringLoop`, and `LeaksBesideAnotherLoop`.
The important question is which server the trapping process becomes. Capture
these fixtures together with `OtherLoop`, the server started by the last one:

```sh
MIX_ENV=test mix argus.debug capture shutdown tmp/loops-tour \
  --module Argus.Test.Fixtures.CleansUpEnteringLoop \
  --module Argus.Test.Fixtures.LeaksEnteringLoop \
  --module Argus.Test.Fixtures.LeaksBesideAnotherLoop \
  --module Argus.Test.Fixtures.OtherLoop
mix argus.debug source tmp/loops-tour enters_loop_of__reaches
mix argus.debug solve tmp/loops-tour --probe enters_loop_of__reaches
mix argus.debug rows tmp/loops-tour enters_loop_of__reaches
```

The rows pair each function with the server whose loop it enters. The safe
fixture enters its own loop; `LeaksBesideAnotherLoop.run_other/1` enters
`OtherLoop`. A trap in that process cannot protect this module's cleanup.

## Try a small analysis of your own

The wall-clock example reports calls to `:erlang.system_time/0`. Run it with a
fresh bundle directory:

```sh
ARGUS_TUTORIAL_BUNDLE=tmp/clock-tour mix run examples/contributor/run.exs
```

It should report `WallClock.now/0` and leave `MonotonicClock.now/0` quiet. Follow
the example in this order:

1. `examples/contributor/fixtures.exs` contains the two functions being analyzed.
2. `clock_calls.exs` collects wall-clock calls into the `clock_read` relation.
3. The rule module in the same file (`Rules.Clock`, beside the extractor)
   declares that relation as its input and derives `clock_use` from it.
4. `ClockUses`, also in `clock_calls.exs`, names the rule module (`rules/0`) and
   gives its rows a message and a source anchor. `run.exs` connects the pieces
   and checks the result.

You can edit the extractor or the rule and run again with another bundle
directory. The example declares its own relation in its rule module and passes
the extractor to `Argus.Debug.capture!`, so it is a convenient place to
experiment before adding an analysis to Argus itself.
[Writing a package's rules](docs/guides/package-author.md) takes the same
analysis further: options, facts of argus's, and a package that brings it.

### When you want to add it to Argus

The extra wiring depends on what you add:

| Addition | Where to connect it |
| --- | --- |
| An extracted fact | Declare its columns in `lib/argus/schema/`, list it in the extractor's `relations/0`, and include the extractor in the analysis's `extractors/0`. A new schema concern also goes in `Argus.Schema`. |
| An extractor that reads decoded facts | Add it to `Pipeline.typed_readers/0` and its input relations to `typed_relations/0`, so it receives the facts it needs. |
| A built-in analysis | Add an `Argus.Analysis` module in `lib/argus/analyses/`, its rule module under `lib/argus/rules/analyses/`, and that module to `Argus.Rules`'s entries. Its `output_relations/0` describes columns and finding identity; `finding/2` builds the message and anchors. |
| A shared stage output | Declare it once, `shared: true`, in the stage's module under `lib/argus/rules/staged/`, which the stage and its readers include. The stage derives it and writes it, and the linker makes it an input in every other program; nothing else lists it (`Argus.Staged`). |

After changing built-in relations, run `mix argus.gen.rules` and review the
generated diff. The schema owns the declarations; edit it rather than the
generated `Argus.Rules.Base`, `Layer2`, `Priors`, `Project` or `Types`. `mix
argus.changes` prints which programs' plans, inputs and outputs moved since an
earlier commit: read it to see how far a rule change reached. Nothing fails on
it.

Most finding changes involve a fixture and a rule module. Work that changes
extraction, caching or integrations needs additional checks. The repository's
[development notes](https://github.com/QuinnWilton/argus/blob/HEAD/AGENTS.md) list
those checks and the dependency-tracking requirements. The code for extraction
is under `lib/argus/pipeline/` and `lib/argus/extractors/`; shared rule concepts are
under `lib/argus/rules/clientlib/`; finding messages live in `lib/argus/analyses/`.
