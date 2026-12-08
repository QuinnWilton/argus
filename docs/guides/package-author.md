# Writing a package's rules against argus

For the author of a package outside argus that brings analyses of its own:
rules about one library's API, a team's conventions, a domain argus does not
know. The rule language is [the reference](../herbrand/reference.md); how a
package's analyses run inside argus, and why it is built so, is
[a package's analyses](../design/package-analyses.md). This guide is what an
outside author has to know that argus's own authors learn by reading the
tree: whose names are whose, which types refuse what, who owns a demand, and
how to test.

Every example here runs (`test/docs/guides_test.exs`).

## What a package holds

- **Rule modules** (`Herbrand.Rules`) that `include` the modules of argus's
  library they read. `Argus.Rules.Clientlib.Imports` brings the facts, the
  stages' relations and the shared concepts.
- **An analysis module** for each program (`Argus.Analysis`): its name, its
  rule module (`c:Argus.Analysis.rules/0`), its report relations, the prose
  of its findings, and the names it reports them under where one is not
  enough.
- **A package module** (`Argus.Package`) that names the analysis modules and
  takes the user's options, so a user names one module.
- Optionally **extractors** of its own (`Argus.Extractor`), for facts argus
  does not write.

A package and its user's project are two Mix projects, and each has settings
of its own.

**The package's `mix.exs`** depends on argus and lists the `:herbrand`
compiler, which checks the package's programs on every compile:

```elixir
[
  compilers: Mix.compilers() ++ [:herbrand],
  deps: [{:argus_beam, "~> 0.26"}]
]
```

The dependency is a plain one, with no `only:` and no `runtime: false`. The
package's modules `use Herbrand.Rules` and implement `Argus.Analysis`, so
they compile only where argus does, and a dependency a package limits with
`only:` is not fetched for the project that depends on the package. argus
brings Herbrand, so the package names no `:herbrand` dependency:
`argus_beam` currently ships its own copy of the `Herbrand.*` modules, and a
project depends on one or the other, not both.

**The user's `mix.exs`** depends on the package as it would on argus, for
development and tests alone, and names the package where it names its
analyses:

```elixir
[
  deps: [{:chrono, "~> 1.0", only: [:dev, :test], runtime: false}],
  argus: [analyses: [:default, {Chrono, allowed: [:audit]}]]
]
```

A package's analyses run where the package's modules are loaded: under the
`:argus` Mix compiler, `mix argus`, and a call of `Argus.run_analyses/2` or
`Argus.analyze/3`. The `argus` escript and the rebar3 plugin cannot load a
package. The escript holds argus's code alone and keeps the analyzed
project's modules off its code path, so a package's module named in its
configuration is an unknown analysis there.

The statement macros are written without parentheses. A package's
`.formatter.exs` takes them from argus, which exports them:

```elixir
[import_deps: [:argus_beam], inputs: ["{mix,.formatter}.exs", "{lib,test}/**/*.{ex,exs}"]]
```

## A package, start to finish

The program under analysis:

```elixir
defmodule Till.Drawer do
  def open(user), do: {user, :erlang.system_time(:second)}
  def audit(drawer), do: {drawer, :os.timestamp()}
end
```

The rules. `allowed` is an input of the package's own, filled from its
user's options; `clock_call` is a table only this module reads, so it is
private.

```elixir
defmodule Chrono.Rules.WallClock do
  @moduledoc "Reads of the wall clock outside the functions allowed to make them."

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  @doc "The name of a function its project allows to read the wall clock."
  input allowed(name: symbol)

  @doc "A function that reads the wall clock."
  relation clock_call(mod: module_name, func: symbol), private: true

  facts clock_call: [{":erlang", "system_time"}, {":os", "system_time"}, {":os", "timestamp"}]

  @doc "A read of the wall clock in a function not allowed one."
  relation wall_clock_read(func: func_id, site: instr_id, clock: symbol)
  output wall_clock_read

  rule wall_clock_read(f, s, c) do
    remote_call(id: s, caller: f, mod: m, func: c)
    clock_call(m, c)
    function_def(func: f, name: name)
    not allowed(name)
  end
end
```

The analysis says what a row of the report relation is as a finding, and
which kind it is:

```elixir
defmodule Chrono.Analyses.WallClock do
  @moduledoc "Reads of the wall clock, as findings."

  @behaviour Argus.Analysis

  alias Argus.Findings

  @impl true
  def name, do: :wall_clock

  @impl true
  def description, do: "reads of the wall clock outside the functions allowed them"

  @impl true
  def rules, do: Chrono.Rules.WallClock

  @impl true
  def extractors, do: []

  @impl true
  def inputs, do: %{allowed: []}

  @impl true
  def output_relations do
    [
      %{
        name: :wall_clock_read,
        fields: [
          {:func, :func_id, "the function"},
          {:site, :instr_id, "the call"},
          {:clock, :symbol, "the clock function called"}
        ],
        doc: "A read of the wall clock."
      }
    ]
  end

  @impl true
  def finding(:wall_clock_read, [func, _site, clock]) do
    Findings.new(:warning, "Wall clock read", "#{func} calls #{clock}.",
      at: Findings.at_func(func),
      at_label: "reads the wall clock",
      help: ["read a monotonic clock, or allow the function"]
    )
  end

  @impl true
  def kind(:wall_clock_read, [_func, _site, clock]), do: clock
  def kind(_relation, _row), do: nil
end
```

A row is a list with an element for each column, and a column is spelled by
its type wherever argus hands a row out or takes one in: the text for text, an
integer for a number, a function's ID (`"Till.Drawer:open/1"`) for a function,
and for any other union the value, a tuple that starts with the constructor's
name (`{:at, "Till.Drawer:open/1#3"}`). `Argus.Analysis`, "What a row holds",
has the table. `finding/2`, `evidence/2` and `kind/2` are handed rows spelled
so, `Argus.analyze/3` answers them, and the rows `inputs/0` and `inputs:` give
are spelled the same way, so a row read out of one program is a row another
can be given.

The package names its analysis modules and turns its user's options into rows
of its rules' inputs. It raises `ArgumentError` for an option it does not take,
which a configuration reports at the entry.

```elixir
defmodule Chrono do
  @moduledoc "The package: its analyses, and its user's options."

  @behaviour Argus.Package

  @impl true
  def analyses(_options), do: [Chrono.Analyses.WallClock]

  @impl true
  def inputs(options) do
    options = Keyword.validate!(options, allowed: [])
    %{allowed: for(name <- options[:allowed], do: [Atom.to_string(name)])}
  end
end
```

`inputs/1` answers the rows of all the package's programs together. Each
analysis module is given the rows of the relations its own program declares as
inputs, so a package of two programs whose inputs differ writes one map. A
relation that is an input of none of them is a name misspelt, and is refused
where the package is selected, before anything runs: a configuration reports
it at the entry (`Argus.ConfigError`), and `Argus.run_analyses/2` raises
`ArgumentError`, with the module, the relation as written and the inputs
nearest it.

```elixir
iex> Argus.Package.declared_inputs(Chrono.Analyses.WallClock)
["allowed"]
iex> spec = {Chrono.Analyses.WallClock, inputs: %{alowed: [["audit"]]}}
iex> try do
...>   Argus.Config.load(analyses: [spec])
...> rescue
...>   error in Argus.ConfigError -> error.message |> String.split("\n") |> hd()
...> end
"argus: Chrono.Analyses.WallClock (`inputs:`, or its `inputs/0`) gives rows to `alowed`, which is no input of the program: did you mean `allowed`? (its inputs are `allowed`) (Chrono.Rules.WallClock)"
```

It runs, reports and is selected as argus's own analyses are:

```elixir
iex> {:ok, result} = Argus.run_analyses([Till.Drawer], analyses: [{Chrono, allowed: [:audit]}])
iex> for finding <- result.findings, do: {finding.analysis, finding.kind, finding.mfa}
[{:wall_clock, "wall_clock_read/system_time", {Till.Drawer, :open, 1}}]
```

## Several names over one program

A module reports under its one name unless it declares more. Where a
program's findings fall into categories a user wants to select, override
and ignore apart, the module declares a name for each
(`c:Argus.Analysis.analyses/1`) and its `finding/2` answers each finding with
the name it is reported under:

```elixir
defmodule Chrono.Analyses.Clocks do
  @moduledoc "Reads of the wall clock, by what the clock answers."

  @behaviour Argus.Analysis

  alias Chrono.Analyses.WallClock

  @impl true
  def name, do: :clocks

  @impl true
  def description, do: "reads of the wall clock, by what the clock answers"

  @impl true
  def analyses(_options) do
    [
      clock_units: [doc: "reads of the wall clock in a unit"],
      clock_tuples: [doc: "reads of the wall clock as a tuple", default: false]
    ]
  end

  @impl true
  defdelegate rules, to: WallClock

  @impl true
  defdelegate extractors, to: WallClock

  @impl true
  defdelegate inputs, to: WallClock

  @impl true
  defdelegate output_relations, to: WallClock

  @impl true
  def finding(:wall_clock_read, [_func, _site, clock] = row),
    do: {category(clock), WallClock.finding(:wall_clock_read, row)}

  @impl true
  defdelegate kind(relation, row), to: WallClock

  defp category("system_time"), do: :clock_units
  defp category("timestamp"), do: :clock_tuples
end
```

Each name is an analysis to a run. `clock_tuples` is not default, so it runs
where it is named, here beside its module:

```elixir
iex> analyses = [Chrono.Analyses.Clocks, :clock_tuples]
iex> {:ok, result} = Argus.run_analyses([Till.Drawer], analyses: analyses)
iex> for finding <- result.findings, do: {finding.analysis, finding.mfa}
[{:clock_tuples, {Till.Drawer, :audit, 1}}, {:clock_units, {Till.Drawer, :open, 1}}]
iex> for entry <- result.ran, do: entry.analysis
[:clock_units, :clock_tuples]
```

- **One module is one program.** It is solved and built once whichever names
  a run wants, and the others are left out after the build.
- **Every row has a name.** `finding/2` answers for every row, so a row
  cannot fall between categories. A clock `category/1` does not know raises
  there, and a finding answered under a name the module does not declare is
  refused. Either way the row is reported with its raw columns under the
  module's own name (`clocks`), and the run says which module and which row.
- **The module's own name stands for its names**, as a set does for its
  members: `mix argus clocks` runs the default ones and `severity: [clocks:
  :info]` is all of them. It is none of the names the module declares.
- **A name may follow the user's options.** `analyses/1` is given the options
  its package was named with, so `default:` can be read from them.

## Names: argus's, yours, and private ones

Names resolve over the whole linked program, not module by module. A
package's program holds every relation of every module it includes, so:

- **A public relation's name is taken.** Declaring a relation that a module
  you include also declares is `H0301`, with both places. Argus's public
  relations are its interface, and a release that adds one can collide with
  a name of yours: prefix a package's relations where that matters.
- **A private relation cannot be read, and its name is free.** A relation
  declared `private: true` is its module's own working. A statement of
  another module that names it does not link (`H0110`). In the linked
  program it is named with its module, so your module may declare a relation
  of the same name, and a release of argus that adds a private relation can
  never collide with yours.
- **Mark your own helpers private.** Then the same holds for whoever
  includes your modules, and a helper is renamed by reading one module.

```elixir
defmodule Chrono.Rules.Shifts do
  use Herbrand.Rules

  input shift(starts: number)

  relation scratch(starts: number), private: true
  rule scratch(t), do: shift(t)

  @doc "A shift that starts after ten."
  relation late(starts: number)

  rule late(t) do
    scratch(t)
    t > 10
  end
end

defmodule Chrono.Rules.Roster do
  use Herbrand.Rules

  include Chrono.Rules.Shifts

  # `scratch` here is this module's relation: the name is free.
  relation scratch(starts: number)
  output scratch
  rule scratch(t), do: late(t)
end

defmodule Chrono.Rules.Peek do
  use Herbrand.Rules

  include Chrono.Rules.Shifts

  relation seen(starts: number)
  output seen

  # Another module's private relation.
  rule seen(t), do: scratch(t)
end
```

```elixir
iex> Herbrand.solve(Chrono.Rules.Roster, %{shift: [[5], [20]]})
{:ok, %{"scratch" => [[20]]}}
iex> {:error, [diagnostic]} = Herbrand.check(Chrono.Rules.Peek)
iex> diagnostic.code
"H0110"
```

Privacy is a property of rule modules, held where they are linked. A probe
that adds an output for every relation of a linked program, built as data,
names any relation the program has: that door is meant, and is how a test
reads a private relation's rows.

## Types that refuse

Argus's relations are typed so that a wrong join does not check: with the
`:herbrand` compiler listed that is a compile error, and without it only
`Herbrand.check/2` says so. What an author meets:

**Nominal types never meet.** A function is a `func_id`, an instruction an
`instr_id`, a label a `label`. A variable used at two of them is an error
that names both columns. Host code holds a function as its ID
(`"Mod:name/arity"`); a rule holds the value `{:mfa, mod, name, arity}` and
matches it for a part.

**A module's name is sealed.** `module_name` values come from facts and from
`module_named(text, name)` (`Argus.Rules.Clientlib.Functions`), and from
nowhere else: `as(text, module_name)` and a name built with `<>` are
`H0507`. A rule that holds text which names a module reads `module_named`.
A package's fact may state one, as `clock_call` does above.

**A closed column holds the words its type lists.** Where an extractor
chooses a column's words among literals of its own, the column's type is
closed (`Argus.Schema.Types.closed/0`), and a rule that compares it with any
other word does not compile: a misspelling is an error, not a rule that
never fires.

```elixir
defmodule Chrono.Rules.Misspelt do
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  relation tagged(site: instr_id)
  output tagged

  # The type's words are "tag", "alias" and "unknown".
  rule tagged(s), do: monitor_option(id: s, option: "tga")
end
```

```elixir
iex> {:error, [diagnostic]} = Herbrand.check(Chrono.Rules.Misspelt)
iex> diagnostic.code
"H0505"
```

A closed type takes no cast and no computed value (`H0508`), and two closed
types never join (`H0501`): a column of your own that is compared with one of
argus's is declared with argus's type, not with a closed type of the same
words. A closed type on an input of your own is held where rows are given:
a row with any other word is refused, with the relation, the column and the
word.

**Casts.** `as(value, type)` reads a value as another type of the same
representation (or an integer as a wider integer type). It is right where one value is meant as both types, and it
is the only way a parent's value enters a subtype's column. Sealed and
closed types take none.

## Demands, and who owns them

A relation declared `demand: [:key]` is derived only for the keys asked of
it, and declares the relation of those keys, `name_asked`. That relation
belongs to the demanded relation; nothing else declares it.

- **To read a demanded relation, ask for it.** Write a rule of `name_asked`
  that derives the keys you will read. A demanded relation that is read and
  that nothing asks for is `H1001`.
- **`name_asked` has the key columns' types.** An asker that holds a key as
  the parent type casts it; one that holds a sealed or closed key reads it
  from a column of the type.
- **A private demanded relation cannot be asked from outside.** Its
  `name_asked` is private with it. Ask through a relation its module offers.
- **Negating or counting a demanded relation needs the key asked for.** At
  a key nothing asked for it holds nothing, so `not r(k, _)` holds there and
  a count is 0. Say the key is asked for beside the negation (`r_asked(k)`),
  and for a count inside it (`count(r(k, v) and r_asked(k))`). The checker
  warns where a rule does not (`H1007`).
- **Several relations behind one question each have their own keys.** The
  module that declares them says which relation's keys are the question, and
  copies them to the others (`rule b_asked(k), do: a_asked(k)`). Ask the one
  it names: asking another gets only that relation, and no check says so.
  One relation of keys shared by several relations is not built.

```elixir
defmodule Chrono.Rules.Zones do
  use Herbrand.Rules

  type zone :: subtype(symbol)

  input offset(zone: zone, minutes: number)
  input mentioned(text: symbol)

  @doc "A zone's offset, derived for the zones asked for."
  relation local(zone: zone, minutes: number), demand: [:zone]
  output local

  rule local(z, m), do: offset(z, m)

  # `local_asked.zone` is a `zone`, and `t` a `symbol`: the asker casts.
  rule local_asked(as(t, zone)), do: mentioned(t)
end
```

```elixir
iex> inputs = %{offset: [["utc", 0], ["cet", 60]], mentioned: [["cet"]]}
iex> Herbrand.solve(Chrono.Rules.Zones, inputs)
{:ok, %{"local" => [["cet", 60]]}}
```

## Testing a package

**Check on every compile.** Declare each program (`use Herbrand.Program,
entry: ...`) and list the `:herbrand` compiler: a fault is a compiler
diagnostic at the rule's line. The compiler reports every diagnostic of a
program but one kind: a relation no output depends on (`H0311`) is reported
only where your own modules declare it, so the parts of argus's library your
program does not read never fail your build. Any other diagnostic at a
module of argus's that your program includes is reported, and a warning
among them fails a build run with `--warnings-as-errors`.

```elixir
defmodule Chrono.Programs.WallClock do
  use Herbrand.Program, entry: Chrono.Rules.WallClock
end
```

```elixir
iex> match?({:ok, _elaborated}, Herbrand.check(Chrono.Programs.WallClock))
true
```

`Herbrand.check/2` answers your own diagnostics: those at the rule modules
of your program's application, and none at argus's. A program that includes
argus's library is checked whole, and the relations of the library that its
outputs do not depend on (`H0311`) are argus's to hear of; `of: :all` answers
them too, and `of:` takes an application, a list of them or a function of a
rule module. Where the only errors are in a dependency's modules the check
answers one diagnostic, `H1403`, that says where they are.

**Rules that read no fact of argus's are solved without an engine.**
`Herbrand.solve/3` runs a program on the reference engine over rows a test
writes, as the examples above do. It is slow and exact, and needs neither
FlowLog nor a BEAM file.

**Rules that read argus's facts are solved over fixture modules.**
`Argus.analyze(modules, {:rules, Module}, store: dir)` answers a rule
module's rows, and `Argus.run_analyses(modules, analyses: [MyPkg], store:
dir)` the findings. `store:` keeps everything the run writes under a
directory of the test's own. These need a FlowLog engine: the first run
builds argus's toolchain with Rust, or fetches a released bundle. Assert on
a finding's `kind` and where it is, and leave its prose free to change.

**Every kind your rules write has a name.** A module that reports under
several names is given a fixture for each kind its rules write, and a test
that the run over them has no `degraded` entry: a kind the rules gained and
the module's `finding/2` does not place is one, under the module's own name.

```elixir
iex> analyses = [Chrono.Analyses.Clocks, :clock_tuples]
iex> {:ok, result} = Argus.run_analyses([Till.Drawer], analyses: analyses)
iex> result.degraded
[]
```

**Types of your derived columns.** `mix herbrand.nominal` reports which of
your derived columns one nominal type reaches (`--write` declares them). It
reports your own columns, and leaves argus's to argus.

## Upgrading

A release of argus that changes a relation's columns, closes a column or
adds a public relation can break a package's build, and says so in the
"Upgrading" section of its changelog. The first compile against a new
release names one fault at a time, each with what to write instead;
`Herbrand.explain/1` prints any code.
