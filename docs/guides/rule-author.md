# Writing rules inside argus

Start here to change what argus reports: a rule, a fact it reads, the tests
that hold it. The rule language itself is
[the reference](../herbrand/reference.md); how argus's rules are named and
laid out is [the rule-style guide](../design/rule-style.md); the short list
of gates and prohibitions is `AGENTS.md`. To write rules in a package of
your own, read [writing a package's rules](package-author.md) instead.

Every example here runs (`test/docs/guides_test.exs`).

## From bytecode to a finding

1. **Extractors** read each module's BEAM file and write *facts*: the
   relations `Argus.Schema` declares (`remote_call`, `function_def`,
   `monitor_option`, ...).
2. **Stages** (`Argus.Rules.stages/0`) derive what every analysis needs
   once: the call graph, arguments, points-to, values. Each publishes its
   relations for the programs after it.
3. **An analysis** is one program: a rule module under
   `Argus.Rules.Analyses` and the library modules it includes
   (`Argus.Rules.Clientlib`). Its outputs are its *report relations*.
4. **An analysis module** (`lib/argus/analyses/`) turns each row of a
   report relation into a finding: severity, prose, anchors, a kind.

Rules are checked when argus compiles. The `:herbrand` compiler links and
checks every program (`Argus.Programs`) and runs argus's own lints
(`Argus.Lints`), each fault at its rule's line, and `mix compile
--warnings-as-errors` fails on a warning. A rule edit needs no engine build:
the generic engine plans the edited program on the next solve.

## A rule, start to finish

Take this module as the program under analysis:

```elixir
defmodule Kiosk.Session do
  def open(user), do: {user, :erlang.system_time(:second)}
  def age(opened), do: :erlang.monotonic_time(:second) - opened
end
```

A rule module includes the library it reads, declares what it derives, and
names its outputs. `remote_call` is a fact relation; `func_id` and
`instr_id` are argus's types for a function and an instruction
(`Argus.Rules.Types`), so the two can never be joined by accident.

```elixir
defmodule Kiosk.Rules.WallClock do
  @moduledoc "Reads of the wall clock, which jumps when the system's time is set."

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  @doc "A call that reads the wall clock, and the function that makes it."
  relation wall_clock_read(func: func_id, site: instr_id)
  output wall_clock_read

  rule wall_clock_read(f, s) do
    remote_call(id: s, caller: f, mod: ":erlang", func: "system_time")
  end
end
```

`Argus.analyze/3` solves a rule module over some modules and answers its
outputs' rows. A function is its ID in a row, and an instruction its text:

```elixir
iex> {:ok, rows} = Argus.analyze([Kiosk.Session], {:rules, Kiosk.Rules.WallClock})
iex> for [func, _site] <- rows["wall_clock_read"], do: func
["Kiosk.Session:open/1"]
```

This is how a rule is tried while it is written, and how a test holds a
relation no finding shows (`Argus.Test.Kinds.rows/2`). Inside argus the
module would live under `lib/argus/rules/analyses/`, be included by its
analysis's entry module, and its report relation be declared by the analysis
module's `output_relations/0`.

The checker says what is wrong with a rule, with a code and what to write
instead (`Herbrand.explain/1`). A function joined against an instruction
does not check. In argus, and in any project that lists the `:herbrand`
compiler, that fails the compile; in a project without the compiler the
module compiles, and `Herbrand.check/2` is what reports the fault:

```elixir
defmodule Kiosk.Rules.Mixed do
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  relation confused(func: func_id)
  output confused

  # `site` is an instruction, and `function_def.func` holds a function.
  rule confused(site) do
    remote_call(id: site, func: "system_time")
    function_def(func: site)
  end
end
```

```elixir
iex> {:error, diagnostics} = Herbrand.check(Kiosk.Rules.Mixed)
iex> for diagnostic <- diagnostics, Herbrand.Diagnostic.error?(diagnostic), do: diagnostic.code
["H0401"]
```

## Add a fact

A fact relation is declared in `Argus.Schema` (`lib/argus/schema/*.ex`): its
name, its layer, and each field with its kind and a sentence. The kind is the
field's type in the rules.

1. Add the relation to the schema module of its domain, and write the
   extractor that produces it (`lib/argus/extractors/`,
   `c:Argus.Extractor.extract/1`). Facts are deterministic across VMs: spell
   literals with `Argus.Extractor.Terms.spell/1`, and sort what comes out of
   a map or a set.
2. Give each field the kind of what it holds: `:func_id` for a function,
   `:instr_id` for an instruction, `:module_name` for a module's name,
   `{:value, type}` for a union value. A field whose words the extractor
   chooses among literals of its own is `{:one_of, type}` of a closed type
   (`Argus.Schema.Types.closed/0`): a fact with any other word is refused
   where it is handed, and a rule that compares the column with a word the
   type lacks does not compile. Add a word to the extractor and to the type
   in one change.
3. Run `mix argus.gen.rules`. It writes the rule modules that declare the
   schema's relations (`Argus.Rules.Base`, `Layer2`, `Priors`, `Project`,
   `Types`); never edit those. `mix argus.gen.rules --check` is the gate.
4. Run `mix herbrand.nominal` after typing a field: it reports which derived
   columns the type now reaches (`--write` declares them) and which now mix
   two types.
5. A schema shape change is a changelog entry: consumers decode facts by
   field.

A relation one stage derives and later programs read is no fact: declare it
once, `shared: true`, in the stage's module under `lib/argus/rules/staged/`
([staged relations](../design/rule-style.md#staged-relations)).

## Test a rule

A test says what argus reports, not how the rules are spelled: this pattern
is reported as this kind, here; this near-identical one is not. There are
four layers, and a rule change usually touches the first two.

**A fixture pair and a kinds test.** Put a module that is reported beside
the nearest one that is not under `test/fixtures/kinds/`, and name the
finding's kind in a test under `test/kinds/` (`Argus.Test.Kinds`:
`assert_reports found, Module, {:fun, 1}, "relation/kind"` and
`refute_reports found, Neighbour`). `test/kinds/late_pair_test.exs` is a
short one to copy. A kind is the output relation and what the analysis's
`kind/2` reads off the row; titles and details are prose and may be
reworded.

**A scenario class.** `Argus.Test.Scenarios` generates programs with one
planted flaw from *knobs*: the class (which flaw), shape knobs (spellings
of the same flaw the rules read by different paths), and noise knobs (which
must not matter). Five properties are held of every scenario: the planted
module is reported, the repaired one is not, noise changes nothing, nothing
is reported twice at a helper and its caller, and nothing else of the
analysis fires. To add a class, add it to the analysis's module under
`test/support/scenarios/`: its name in `classes/0`, its shape knobs in
`shapes/1` (plainest value first, since a failure shrinks toward it), what
the planted module must be reported as in `expectation/1`, and the module's
text, planted and repaired, in `body/3`. `mix test
test/kinds/scenarios_test.exs` runs a pairwise slice; `--include
scenarios_full` runs the whole product.

**Metamorphic relations.** The kinds fixtures are also rewritten (renamed,
reordered, with dead code, without debug information, calls moved into
helpers, beside a copy) and argus must report each rewrite alike
(`test/kinds/metamorphic_test.exs`). Nothing is added per rule.

**A named exception.** Where argus is known to get a scenario or a rewrite
wrong, the case is listed with its reason, never skipped:
`test/kinds/scenario_exceptions.exs` (knob values, the property they fail,
why), `test/kinds/metamorphic_exceptions.exs` (fixture modules by relation),
`test/kinds/duplicates_exceptions.exs` (a helper and its only caller that
hold two faults, not one said twice) and
`test/clientlib/api_forms_exceptions.exs` (forms of a call a table does not
cover). A listed case must still fail: when it stops failing the test
fails, and the entry is narrowed or removed. A case that *starts* to differ
is a finding about the change that made it differ: read it before listing
it.

Two more are run on request. `ARGUS_MUTATE=<analysis> mix test --only
mutation` changes each rule and body literal of an analysis once and says
which mutants no test notices: a survivor is text no program here needs, or
a missing scenario. `mix test --only corpus` runs the closed-issue corpus.

## Before a commit, and at the tip

```sh
mix format --check-formatted && mix compile --warnings-as-errors && mix credo --strict && mix dialyzer
mix test test/kinds/the_test_you_touched.exs
```

Run the suite once, at the tip of a branch, with the extra checks `AGENTS.md`
lists for the kind of change. At a milestone that changed extractors, tables
or rules, read `mix argus.corpus milestone --base REV` and `mix argus.changes
--base REV`: both print what moved for a person to judge.
