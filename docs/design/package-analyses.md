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

A package's analysis module is keyed by its module, its written program
and the names it reports under in the run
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
  `finding/2` and the program's table of instructions, holding each
  finding to the names in the key, and `located` places them. Both are
  the queries argus's own analyses run, once for the module whatever
  the number of names.

So a package's findings are line-free, kept and placed as argus's are,
and a warm run of a project that names one validates and writes
nothing.

The program is the one thing made before anything is solved, and
linking and lowering a large one takes seconds. So it is written once
for the modules of a run that name the same rule module with the same
rows, and the store remembers where, under the digests of the rule
modules it reaches, of the code that lowers them, and the rows: a warm
run looks it up and lowers nothing. `[:argus, :program, :written]`
(`lowered?:`) says which happened, and `ran`'s `load_ms` is the time
it took the module that paid for it, under each of its names. A driver run carries the same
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
table is in `Argus`, "What a run writes, and where".

### Several names over one program

A package with a few generic report relations has its categories by a
column's value: its rules write `call_error(site, kind, ...)` and the
user selects, overrides and ignores `shapes` or `options`. The
categories are names of one module:

```elixir
def analyses(_options) do
  [shapes: [doc: "operands whose shapes do not meet"], options: [doc: "options a call rejects"]]
end

def finding(:call_error, [_site, kind | _] = row),
  do: {category(kind), MyPkg.Findings.build(:call_error, row)}
```

`analyses/1` declares the names and `finding/2` answers each finding
with the one it is reported under. Without `analyses/1` a module
reports under its one `name/0`, and `finding/2` answers the finding
alone, as every built-in does.

**Why one module, and not a module for each category.** A category is
a function of a row. Written as one function, it is total: every row
has an answer, or the function raises on it. Written as a module for
each category, each deciding for itself whether a row is its own, the
same function exists only as the agreement of those modules, and
nothing holds them to it. A row none of them takes is reported by
none, a row two of them take is two findings, a relation one of them
forgot to declare is dropped for its rows, and each of these needs a
check written and run by the package's author to be seen. With one
module none of them can be written:

- **A row cannot be dropped.** There is no answer that reports
  nothing. A row that is no finding is not a row of an output relation,
  which is the rules' to say.
- **A row cannot be reported twice.** It is built once and has one
  name.
- **A name cannot be misspelt quietly.** A finding for a name the
  module does not declare is a fault of its row, as a builder that
  raises is: the row is reported with its raw columns under the
  module's own name, and the run says which module and which row
  (`Argus.Run.Core`, a `degraded` entry or a notice). So is a kind the
  rules gained and the category function does not know.
- **A program is not solved twice by accident.** One module is one
  program and one set of rows. The same module named twice with
  different rows or options is refused where the selection is resolved.

What a run assumes of an analysis is kept, for each name: one name,
one code (`[argus.shapes]`), one severity, one description, one entry
in `ran`. What moves is the unit the graph keys, from the name to the
module, which is what is solved in any case:

- `findings` and `located` run once for the module. `Argus.Run.Core`
  splits the answer by name: each name the run wants has its findings,
  its count and the program's cost; a name it does not want is left out
  after the build; a program that reported nothing says so under each
  name wanted of it.
- A row that could be given no name is under the module's own
  `name/0`, which then has an entry of its own. That name is none of
  the names the module declares, so it cannot be mistaken for a
  category, and it is where `severity:` and `ignore:` reach such rows.
- The module's own name stands for its names as a set's does for its
  members: `mix argus tensors` runs the default ones, and `severity:
  [tensors: :info]` is all of them.
- The names in the graph's key are the run's, since the options may
  decide them (`analyses/1` is given the options): a build holds each
  finding to the names the run declared.
- A row is deduplicated by its relation's key before it is built, and
  an evidence relation's frames are built once, for the one module.

Considered and not built: a filter declared on the output relation
(`where: {:kind, [...]}`), which says the same thing in data but adds a
second place for "which rows" beside the builder that already matches
on them; and an answer that reports nothing for a row, which is the
one thing that lets a row go missing.

Not checked: that the names a module declares are all reachable. A
name no row is ever built under is a name with no findings, which a
run cannot tell from a clean program. A package's tests hold a fixture
for each kind its rules write.

### Options once

A package is named once, with its options in its user's words. Its
module implements `Argus.Package`:

```elixir
defmodule MyPkg do
  @behaviour Argus.Package
  def analyses(_options), do: [MyPkg.Tensors]
  def inputs(options), do: %{unsupported_type: rows(options[:unsupported_types])}
end

# mix.exs
argus: [analyses: [:default, {MyPkg, unsupported_types: [:c128]}]]
```

- The entry is a plain term, so a `mix.exs` (read before the
  dependencies are loaded) can write it; it is expanded when the
  configuration is loaded, into each analysis module with the rows the
  options mean and the options themselves.
- Rows are the rules' vocabulary and options the user's; `inputs/1` is
  where the package converts one to the other, once for all its
  modules. Each module is given the rows of the relations its own
  program declares as inputs, read from its rule modules as compiled
  (`Herbrand.Rules.inputs/1`: nothing is linked), so two programs with
  different inputs each get theirs. A relation that is an input of none
  of them is a name misspelt, and is refused where the entry is
  expanded, as rows written beside an analysis module (`inputs:`) for a
  relation its program does not declare are.
- `analyses/1` answers a module for each program the package has: a
  package that wants two solves has two rule modules, and a module for
  each.
- The options reach each module's own `analyses/1`, which is where a
  name's `default:` is decided.
- Options a package refuses are an error under its name, at its entry
  (`MyPkg: unknown keys [...]`, `at: :argus → :analyses → MyPkg`).

Not built: a choice of program by what the run selects (`analyses/1` is
given the options, not the command line's selection).

### Names that run only when asked for

argus's own analyses are not all in `:default`: `ets` and `blocking`
exist, are listed, take a severity, and run when named. A module's
names are the same: "offered" and "run on every compile" are two
things, and the second is `default:` where the name is declared.

```elixir
def analyses(options) do
  [shapes: [], types: [], backend: [default: options[:backend] != nil]]
end
```

- A configuration knows every name (`packaged`) and runs the default
  ones (`analyses`). So `severity:` and `ignore:` take `:backend`, `mix
  argus backend` and `--all` run it, and `--list` shows it unmarked
  beside the marked two, each as for argus's own.
- A name beside the package turns one on for every run:
  `analyses: [:default, MyPkg, :backend]`.
- Whether a name is default may depend on the options, which is why it
  is said by a function of them and not by a module attribute.
- Every name may be `default: false`: a module all of whose names are
  asked for by name.

Not built: the program does not follow the selection. A run without
`backend` solves the program that derives its relations, and leaves its
findings out after the build.

### One expansion of a selection

What `analyses:` names is expanded in one place,
`Argus.Analysis.Selection.resolve/2`, for a configuration, the command
line (with the configuration's packaged analyses known already) and
`Argus.run_analyses/2`. An entry is a name, a set's name, an analysis
module (alone, or with `inputs:` and `options:`), a package (alone or
with options), a name such a module in the list reports under, or the
module's own name; the answer is the names to run and every module of
a package's own known, with its names. `entries/2` then groups the
names to run by module, which is what a run solves. So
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
| `mix argus --list` | lists the built-ins, then every name the modules of the packages the project's configuration names report under, each with what the module says of it, those the configuration runs marked (the project is compiled first when it names any) |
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
  (`of: :all` for those too). The `:herbrand` compiler, which runs the
  check on every build, reports every diagnostic of a program but one
  kind: a relation no output depends on (`H0311`) is reported only
  where the project's own modules declare it. Any other diagnostic at
  a module of argus's that the program includes is reported. `mix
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

The changelog's "Rules that read argus's relations", under "Upgrading",
lists the spellings a rule written against an earlier release changes.

## Not done

- **A set name of a package's own** over several modules (`:nx` for
  every module of a package, to write in `severity:` or on the command
  line). A module's own name stands for its names, and the package's
  module for its modules in `analyses:`.
- **A program chosen by the selection**: see "Names that run only when
  asked for".
- **The package's own order in `--list`**: the names are listed sorted.
- **Loading a package's analysis in the escript**, which would mean
  running project-supplied code in the analyzer.
- **Erlang-term configuration** of inputs (`argus.config`): the files
  are the escript's.
