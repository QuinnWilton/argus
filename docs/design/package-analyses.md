# A package's analyses

How an analysis written outside argus runs and reports as argus's own
do. The API is `Argus.Analysis` ("An analysis of a package's own") and
`Argus.Analysis.Packaged`; this note says why it is shaped so.

## What a package brings

- **Rules**: a rule module (`Herbrand.Rules`) that includes argus's
  library.
- **Facts of its own**, sometimes: an extractor (`Argus.Extractor`)
  whose relations the rule module declares as inputs.
- **Options**: rows for input relations nothing extracts.
- **Prose**: which output rows are findings, their severity, titles
  and anchors.

The first three have an entry point of their own (`Argus.analyze/3`
with `extractors:` and `inputs:`), which answers rows, and the fourth
has `Argus.Findings.build/2`, which answers findings that name no line.
Neither places findings or reports them beside argus's own: a package
that had only those would need a second extraction for `line_info`, a
hand-written placer, and a Mix task assembled from the functions
`mix argus` is made of.

## The design

One thing names all four: **an analysis module**, the behaviour the
built-ins already implement.

```elixir
defmodule MyApp.Analyses.Slow do
  @behaviour Argus.Analysis

  def name, do: :slow
  def description, do: "calls slower than a threshold"
  def rules, do: MyApp.Rules.Slow                  # the rule module, as a built-in names its own
  def extractors, do: [MyApp.Extractor]            # the package's own
  def inputs, do: %{threshold: [[200]]}            # optional
  def output_relations, do: [...]
  def finding(:slow_call, row), do: ...
end
```

and it stands **wherever a run names its analyses**, as itself or with
rows that replace its inputs by relation:

```elixir
Argus.run_analyses(modules, analyses: [:mailbox, MyApp.Analyses.Slow])
Argus.run_analyses(modules, analyses: [{MyApp.Analyses.Slow, inputs: %{threshold: [[500]]}}])
Argus.analyze(modules, MyApp.Analyses.Slow)

# mix.exs
argus: [analyses: [:default, MyApp.Analyses.Slow], severity: [slow: :error]]
```

The module is the name. No registry is kept: a built-in is found by
its name among argus's modules, and a package's analysis is handed in.
`extractors:` and `inputs:` are not options of `run_analyses/2`, the
driver or the command line: with several analyses in one run, whose
they are is the question, and the analysis answers it.

### In the query graph

A package's analysis is keyed by its module and its written program
(`Argus.Analysis.Packaged.key/1`):

- its **program** is the rule module written with its inputs as facts
  (`Argus.Analysis.Catalog.written/3`), under the run's store
  (`<store>/dl/rules/`), in a directory named by its text, so the solve
  is keyed by rules and options together and needs no new input;
- its **extractors** are the session's producers and its **module** one
  of the session's analyses (the `extension` input,
  `Argus.Graph.extend/2`), each held by the digest of its code: an edit
  to the extractor extracts again, an edit to the prose builds the
  findings again, and neither touches the other;
- `findings` builds from the program's solve with the module's
  `finding/2` and the program's table of instructions, and `located`
  places them. Both are the queries argus's own analyses run.

So a package's findings are line-free, kept and placed as argus's are,
and a warm run of a project that names one validates and writes
nothing.

The program is the one thing made before the session opens, and
linking and lowering a large one takes seconds. So it is written once
for the analyses of a run that name the same rule module with the same
rows, and the store remembers where, under the digests of the rule
modules it reaches, of the code that lowers them, and the rows: a warm
run looks it up and lowers nothing. `[:argus, :program, :written]`
(`lowered?:`) says which happened, and `ran`'s `load_ms` is the time
it took the analysis that paid for it. A driver run carries the same
(`Argus.Driver.Result`'s `timings`), and `mix argus --timings` prints
it after the report: what a package costs a project is a table its
user can read, and send its author.

### Where a run writes

Everything a run keeps of a package's analysis is under the store the
run names (`store:` on a call or in `argus:`, else `ARGUS_CACHE_DIR`):
facts, solves, traces and the written program. A package's tests pass
`store: tmp_dir` and are hermetic. Two things are not a run's and are
kept with the engine toolchain instead (`ARGUS_FLOWLOG_DIR`): argus's
own rules as files, the same for every store, and for each program
solved its plan (and compiled engine), keyed by the program's text.
The toolchain is minutes to build, so it is shared on purpose; the
table is in `Argus.Run`, "What a run writes, and where".

### Part of a relation

An analysis reports under one name, and a package with a few generic
report relations has its categories by a column's value: its rules
write `call_error(site, kind, ...)` and the user selects, overrides and
ignores `shapes` or `options`. Each category is an analysis module over
the same program and the same output relations, and `finding/2` answers
`:skip` for a row that is not its own:

```elixir
def finding(:call_error, [_site, kind | _]) when kind not in @kinds, do: :skip
def finding(:call_error, row), do: MyPkg.Findings.build(:call_error, row)
```

- The program has no relation per category, so nothing in the rules
  knows the categories and a finding's `kind` is the relation the
  rules write (`call_error/axis`) whichever analysis reports it.
- The modules share the written program and the solve, as any two
  that name one rule module with the same rows do.
- A row is deduplicated by its relation's key before it is offered, so
  a category sees the same representative row any other does.
- Any other answer than a finding or `:skip` is a builder's fault and
  costs that row, as a raise does: `nil` among them, which does not
  take the analysis down.
- An analysis that skips a row renders the evidence frames of the
  findings it reports and no other's (`Argus.Findings.Evidence.frames/6`
  with the findings wanted), so the frames of a shared relation are
  built once among its categories. Every category is still offered
  every finding row: that is one function call a row.

Considered and not built: a filter declared on the output relation
(`where: {:kind, [...]}`), which says the same thing in data but adds a
second place for "which rows" beside the builder that already matches
on them; and one module reporting under several names (`name/2` of a
row), which breaks what everything else assumes of an analysis: one
name, one code, one entry in `ran`.

#### Rows nobody claims

A row every category skips is reported by none: a kind the rules
gained and no category lists goes missing with no word. A run is the
wrong place to say so. A run that leaves out an analysis the package
offers (an opt-in one, or any one when the user names another) sees
that analysis's rows skipped by every analysis it runs, and would
warn of rows that are claimed; asking the analyses left out would mean
loading and calling code the user did not select, on every run.

So it is a question a package's tests ask, over everything the
package offers:

```elixir
assert {:ok, []} = Argus.Package.unclaimed(MyPkg, fixture_modules, store: tmp_dir)
```

`unclaimed/3` solves each of the package's programs once
(`Argus.analyze/3`) and answers every row of a finding relation that
each analysis declaring it skips, with the relation and those
analyses' names; `Argus.Analysis.Packaged.unclaimed/2` is the same over
rows already solved. It is as good as the fixtures: a kind no fixture
produces is not seen. A static check (which texts can reach a column)
needs a reader of the linked program's rules, which is the IR
(`Herbrand.Link`, `Herbrand.IR`), and is left to the package.

### Options once

A package of several analyses is named once, with its options in its
user's words. Its module implements `Argus.Package`:

```elixir
defmodule MyPkg do
  @behaviour Argus.Package
  def analyses(_options), do: [MyPkg.Analyses.Shapes, MyPkg.Analyses.Types]
  def inputs(options), do: %{unsupported_type: rows(options[:unsupported_types])}
end

# mix.exs
argus: [analyses: [:default, {MyPkg, unsupported_types: [:c128]}]]
```

- The entry is a plain term, so a `mix.exs` (read before the
  dependencies are loaded) can write it; it is expanded when the
  configuration is loaded, into each analysis with the rows the
  options mean. There is no set name for the package: the analyses
  keep their own names for `severity:`, `ignore:` and the command line.
- Rows are the rules' vocabulary and options the user's; `inputs/1` is
  where the package converts one to the other, once for all its
  analyses, so they cannot be given different rows by accident.
- **Analyses over one program are given the same rows**
  (`Argus.Analysis.Packaged.same_rows!/1`). Two entries that name one
  rule module with different rows would be a second program and a
  second solve with no word, so they are an error at the configuration,
  which names both modules and the relations that differ. A package
  that does want two solves has two rule modules.
- Options a package refuses are an error under its name, at its entry
  (`MyPkg: unknown keys [...]`, `at: :argus → :analyses → MyPkg`).

Not built: options on a single analysis module in its own words (it
takes `inputs:` rows; a one-analysis package can be a package), and a
choice of program by what the run selects (`analyses/1` is given the
options, not the command line's selection).

### Analyses that run only when asked for

argus's own analyses are not all in `:default`: `ets` and `blocking`
exist, are listed, take a severity, and run when named. A package's
analyses are the same: "offered" and "run on every compile" are two
lists.

`analyses/1` answers every analysis the package offers and an optional
`default/1` those that run where the package is named and none of its
analyses is:

```elixir
def analyses(_options), do: [Shapes, Types, Backend]
def default(_options), do: [Shapes, Types]
```

- A configuration knows all of them by name (`packaged`) and runs the
  default ones (`analyses`). So `severity:` and `ignore:` take
  `:backend`, `mix argus backend` and `--all` run it, and `--list`
  shows it unmarked beside the marked two, each as for argus's own.
- A name beside the package turns one on for every run:
  `analyses: [:default, MyPkg, :backend]`. No package option is
  needed for it, though `default/1` is given the options and a package
  may read its own selection word there.
- `default/1` may answer none: a package all of whose analyses are
  asked for by name.
- It answers some of what `analyses/1` answers for the same options, or
  the entry is refused.

Considered: a flag on the analysis module (`default?/0`). The package
is where a user's options are read, and whether an analysis runs
unasked may depend on them; one callback beside `analyses/1` keeps
both lists in one place.

Not built: the program still does not follow the selection. A run
without `backend` solves the program that derives its relations, if
the modules share one rule module.

### One expansion of a selection

What `analyses:` names is expanded in one place,
`Argus.Analysis.Selection.resolve/2`, for a configuration, the command
line (with the configuration's packaged analyses known already) and
`Argus.run_analyses/2`. An entry is a name, a set's name, an analysis
module (alone or with `inputs:`), a package (alone or with options), or
the name of an analysis a package in the list offers; the answer is
the names to run and every packaged analysis known. So
`Argus.run_analyses(modules, analyses: [:default, MyPkg])`, the first
test an author writes from their own README, runs what the
configuration would. A fault is data (`{:invalid,
_}`, `{:unknown, entries, known}`, `{:refused, entry, why}`), which a
configuration words for a user at the entry and a call answers as
`{:error, {:unknown_analysis, _}}` or an `ArgumentError`.

### Lines

A rule reads no line: `line_info` is handed to no solve (an edit that
only moves lines must solve nothing), and a program that reads it on
the graph is refused by name. Findings are placed after the solve, by
`located` for an analysis module and by `Argus.locate/3` for a caller
that keeps the steps apart.

### Where it is coherent, and where not

| Entry | A package's analysis |
|---|---|
| `Argus.run_analyses/2`, `Argus.analyze/3` | yes: the module is loaded in the caller's VM |
| the `:argus` Mix compiler, `mix argus` | yes: the package is a dependency of the project, compiled and loaded when the task runs; named in `argus: [analyses: ...]`, and by its name in `severity:`, `ignore:` and on the command line |
| the `argus` escript, the rebar3 plugin | no: the escript holds argus's code alone, and keeps the analyzed project's ebins off its code path by design. A module named in `argus.config` is an unknown analysis there |
| `mix argus --list` | lists the built-ins, then every analysis the packages the project's configuration names offer, by name, those the configuration runs marked (the project is compiled first when it names any) |
| `mix argus --format json` | each finding with its `kind`, a package's as argus's own |

A package needs no task of its own for reporting: the project's configuration names its analyses and `mix
argus` reports them. What is left to a package's task is its own
command line.

## Writing a package's rules against argus's

A package's rule modules include argus's (`Argus.Rules.Clientlib.Imports`,
`Reach`) and are linked and checked with them. What that asks of a
package's author, beside what `Herbrand.Rules` says of any rule module:

- **Format.** `import_deps: [:argus_beam]` in the package's
  `.formatter.exs` brings the statement macros.
- **Check.** `Herbrand.check/2` checks a rule module or a program
  module; `Herbrand.Check.diagnostics/2` answers the list alone. Both
  answer the package's own diagnostics and none at argus's modules
  (`of: :all` for those too), and so does the `:herbrand` compiler,
  which runs the check on every build. `mix
  herbrand.nominal` reports the package's own columns.
- **argus's private relations.** A relation argus's modules keep
  private cannot be named (`H0110`), and its name is free: a package
  may declare a relation of that name. A package's relation named as
  one argus *offers* is declared twice (`H0301`): rename the package's.
- **argus's closed columns.** A fact column of a few words is of a
  closed type (`Argus.Schema.Types.closed/0`): a rule that compares it
  with a word the type does not list does not compile (`H0505`), and
  one that joins it with a closed type of the package's own is refused
  (`H0501`) until the two are said to be one type.
- **Demands.** `demand: [:column]` declares the relation of the keys,
  with the key columns' types: an asker that holds the key as the
  parent type casts (`H0503` says how). A count of a demanded relation
  at a key the rule brings says the key is asked for inside the count
  (`H1007`). A demanded relation that is private is asked for by its
  own module alone.
- **Facts on disk.** A facts directory says the format its ids are
  written in (`Argus.Facts.Format`); one written by another version
  is refused, and is extracted again.

The changelog's "Herbrand's surface, before it is first released" lists
every spelling that changed before the first release.

## Not done

- **A set name of a package's own** (`:nx` for a package's analyses, to write
  in `severity:` or on the command line). The package's module stands
  for them in `analyses:`.
- **A program chosen by the selection**: see "Analyses that run only
  when asked for".
- **A word in a run for rows nobody claims**: see "Rows nobody
  claims".
- **The package's own order in `--list`**: the packaged analyses are
  kept by name, and listed sorted.
- **Loading a package's analysis in the escript**, which would mean
  running project-supplied code in the analyzer.
- **Erlang-term configuration** of inputs (`argus.config`): the files
  are the escript's.
