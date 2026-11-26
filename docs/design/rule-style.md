# Writing and changing rules

[Bug-class catalog](../bug-classes.md) · [Shared model](analysis-model.md) ·
[Runnable debugging and extension workflows](../../CONTRIBUTING.md)

A detection rule should explain the defect to someone who understands the bug but
has not learned Argus's extractor internals. Keep reporting, detection and supporting
mechanics separate.

## Three layers

1. **Report relation.** The `.output` consumed by `lib/argus/analyses/*.ex`. It adds
   names, locations and evidence needed to display a detected defect. Its name,
   columns and identity are an interface to builders and downstream consumers.
2. **Detection relation.** A short statement of the defect, using domain concepts.
3. **Supporting relations.** Extractor joins, value identity, reachability,
   comparisons and precision filters that implement those concepts.

For example, a missing-row race can read:

```elixir
# Another process can remove the row between the presence check and a use
# that raises when the row is absent.
rule missing_row_race(func, check, use, remove, row) do
  checks_row_exists(check)
  decides(func, check, use, row)
  fails_if_row_missing(use, func)
  on_shared_table(use)
  removes_row(remove, row)
  runs_in_another_process(remove, func)
end
```

Each line contributes one part of the argument. If a detection rule needs many
extractor details or unrelated conditions, give those concepts supporting relations.
Do not add an abstraction solely to meet a line-count target.

## Where rules live

The rules are Elixir modules under `lib/argus/rules/`, written with
`Herbrand.Rules`: one module holds relations, rules, facts and components, and
`include`s the modules whose relations it reads. `Argus.Rules` lists the entry
module of each program (one per built-in analysis under
`Argus.Rules.Analyses`, one per stage), and everything else is a library an
entry includes: the shared concepts under `Argus.Rules.Clientlib`, and the
fact declarations `mix argus.gen.rules` writes from `Argus.Schema`
(`Argus.Rules.Base`, `Layer2`, `Priors`, `Project`, and the types of their
columns, `Argus.Rules.Types`; edit the schema, not those).

```elixir
defmodule Argus.Rules.Analyses.Example do
  @moduledoc "Reads of the wall clock outside the functions reviewed for them."

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  relation reviewed(func: func_id)
  fact reviewed("Clock:now/0")

  @doc "A function that reads the wall clock."
  relation clock_use(func: func_id, site: instr_id)
  output clock_use

  rule clock_use(func, site) do
    remote_call(id: site, caller: func, mod: ":erlang", func: "system_time")
    not reviewed(func)
  end
end
```

Every compile links each program from its entry module and checks it (the
`:herbrand` compiler): an undeclared relation, an unknown field, a variable
used at two types, an unbound variable or a negation inside its own recursion
is an error at the rule's own line, with a code (`Herbrand.Check` lists them).
It warns of a relation no program reads and of a rule that derives an input,
and `mix compile --warnings-as-errors` fails on either. Each has an answer
for when it is meant: `relation name(...), library: true` declares a relation
kept for tests and custom programs, and `rule head, derives_input: true do
... end` says a rule adds rows to an input on purpose, with a comment above
it saying why.

A module that others include offers some relations and derives them from
working of its own. A relation that only its own module names says so,
`relation name(...), private: true`, and a rule, fact, directive or binding of
any other module that names it is an error where the program is linked
(`H0110`). So a private relation is renamed, retyped or deleted by reading one
module. Its name is the module's too: a program names it with its module
(`argus_rules_clientlib_calls.site_clause`, `argus_rules_clientlib_calls__site_clause`
in the FlowLog text and in `mix argus.debug`, which also takes the bare name),
so a package that includes the module may declare a relation of the same name.
Declare a new helper private, and take the word off when a second module comes
to read it. A test's own program is a module like any other, so a relation a
test reads is not private.

A relation a rule reads that nothing in its program derives, and that is not
an input, is an error too (`H0312`): it would hold no row in any solve. If
another program derives it, it is a [staged relation](#staged-relations) and
its declaration says so.

The same compile runs argus's own lints over the linked programs
(`Argus.Lints`, codes `A003` to `A006`): an analysis writes no closure of its
own over `call_edge` or `closure_def` (seed a component of
`Argus.Rules.Clientlib.Reach`), no rule calls `to_number` or `substr` (either
aborts the whole program on input it cannot read), no program reads a
relation only the in-process passes read (`instruction` among them), and no
module declares a relation of `Argus.Schema` by hand. Each is reported at the
rule, like the checker's own. `Argus.Lints.Closure` checks that the programs
fit together (below).

FlowLog, the engine, reads program text from files. A build writes each
program as one `.dl` file, whole: the program linked from its entry module
(`Argus.Rules.Analyses.Blocking` is `analyses/blocking.dl`) and lowered for
FlowLog, every statement of every module it includes in one text that includes
nothing. The build ships that tree; `Argus.Dl.root/0` is where it is unpacked.
Tests, debug bundles and `mix argus.flowlog` name programs by their path in it.
Nothing there is edited: change the module, and the next compile ships another
tree.

The tree is the engine's input and nothing else. A library module
(`Argus.Rules.Clientlib.Calls`) has no file of its own in it, because it has no
one text: a program that holds union values is lowered whole, and which of a
type's constructors the program reads, and where it builds a value, decide how
every module it links is written. So a module of staged relations is declared
once and written as each program needs it (FlowLog takes no `mutable` on a
relation rules derive, and the engine takes no input that is not `mutable`):
plainly in the stage that derives the relations, as inputs in every program that
reads them.

## Staged relations

A stage (`Argus.Rules.stages/0`: stage 0, arguments, points-to, values) derives relations
once and writes them to `.facts` files, which every later program reads as
inputs. Such a relation is declared once, in a module under
`Argus.Rules.Staged` that the stage and its readers both include:

```elixir
@doc "The call graph, derived once by stage 0 and read by every analysis."
relation call_edge(caller: func_id, callee: func_id), shared: true
```

It is declared `relation`, not `input`. The linker works out what it is in each
program: where a rule or a fact derives it (the stage), it is a derived
relation; anywhere else it is an input, read from `call_edge.facts`.
A rule that adds rows to it in a reader says `derives_input: true`, as
`Argus.Rules.Clientlib.Signals` does for `process_call`.

To stage a new relation: declare it `shared: true` in the stage's module under
`Argus.Rules.Staged`, derive it in the stage, and write it with `output name,
file: "name.facts"`. That is all. A module whose rules derive it includes the
declaring module, as `Argus.Rules.Clientlib.Processes` does; rules that include
nothing (`Argus.Rules.Clientlib.CallgraphRules`) stay a fragment, declared by
their includer. Which relations each stage publishes is
computed from the stage's program (`Argus.Staged`), and a facts directory's
derivation, the query graph's routing, the debug tooling and the tests all ask
it: there is no list to add the relation to. A stage's fallback programs
(`Argus.Rules.PointsToSelective`, `Argus.Rules.ValuesUnknown`) include the
stage's own, and so write it too.

Every compile checks that the programs close (`Argus.Lints.Closure`): each
input of each shipped program is a relation of the schema or one a stage that
runs before it publishes (`A001`), and a stage's programs all publish the same
relations (`A002`). A staged relation that its stage derives and does not
output, or does not derive at all, is a compile error naming the program that
reads it. At run time a program of a caller's own that reads an input nobody
writes fails with `Argus.MissingRelationError`, on the query graph and over a
facts directory alike; it is never read as an empty relation.

Where a declaration stands in its module decides nothing. FlowLog lists a
program's inputs and outputs in the order they are declared, but no row
depends on that order, the engine and argus address each by name, and a plan
is compared with them in a fixed order (`Argus.Changes.ordered/1`). A stage's
relations are one module, and a reader declares all of them: FlowLog prunes
the ones it does not read.

## The language

A module's statements, in the order written:

- `include Some.Module` puts that module's statements in this place. A module
  included twice in one program counts once. The name is written in full, and
  the including module does not depend on the included one at compile time.
- `relation name(field: type, ...)` declares a relation. A type is `symbol`,
  `number`, `int64` or a declared type's name, `func_id`, `instr_id` and
  `label` among them ([Types](#types)). An `@doc` just before it is the
  relation's.
- `input name(field: type, ...)` declares a relation read from outside the
  program, which no rule derives; `mix argus.gen.rules` writes the schema's
  declarations this way.
  A relation one program derives and others read says `shared: true` instead
  ([Staged relations](#staged-relations)).
- `type Name :: record(field: type, ...)` names a tuple type, and `type name
  :: subtype(symbol)` a nominal subtype. There are no ADTs, `inline`
  relations or subsumption. A tagged value is a tuple whose
  first field is the tag, such as `{"top", field}`.
- `rule head do ... end` holds one body literal per line, all of which must
  hold; `rule head, do: literal` is a one-line body, and `rule [head, head]
  do ... end` derives several heads.
- `fact name(args)` is one row, and `facts name: [{...}, {...}]` a table of
  them.
- `output name` writes a relation's rows from a solve, `output name, file:
  "rows.facts"` to a named file. `limit name, rows` holds a relation to a row
  budget.
- `component Name do ... end` (and `component Name, extends: Parent do ... end`)
  holds relations and rules to be instantiated; `instance walk = Name` makes
  an instance, whose relations are `walk.reaches(f, t)`. A type a component
  leaves to its instance is a type parameter (`type target`), given in
  brackets: `instance walk = Name[target: symbol]`. An includer gives an
  instance its starting rows with rules of its own (`rule walk.seed(f, t), do:
  ...`). In the shipped FlowLog text, and to `mix argus.debug`, an instance's
  relation is `walk__reaches`: the programs are written with their instances
  made (`Herbrand.Pass`).

An atom names its fields, `spawn_call(caller: f, kind: "spawn_link")`, and a
field left out matches anything. A relation of at most three columns may be
read by position, `reaches(f, t)`, giving every column; a wider one must name
its fields, so a column added to it later breaks no rule. A rule's head and a
fact give every column. Names resolve over the whole linked program, not
module by module: a library may read a relation its includer declares.

Body literals:

- an atom, or `not atom`;
- `a or b`, and `a and b` inside a group, with parentheses as needed. Elixir's
  `=` binds more loosely than `or`, so an equality in a group is written
  `(x = y) or ...`;
- comparisons `!=`, `<`, `<=`, `>`, `>=`, and equality as `=` or `==`: both are
  the one equality, which binds a variable as well as tests it;
- `matches?(text, "regex")`, which holds when the whole of `text` matches, and
  `contains?(text, part)`, and `not` of either. Both take the text first, as
  `String.contains?/2` does.

Values are variables, integers and strings; `+`, `-` and `*`; `a <> b`
concatenates; `to_string(n)`, and `strlen(s)`, which counts characters;
`{a, b}` builds a tuple or, on the left of `=`, takes one apart, where `_`
skips a component.

What the engine does with them:

- A relation that keeps only its best row per group declares that column a
  lattice: `relation calls(root: symbol, func: symbol, depth: min(number))`
  holds the least `depth` for each `root` and `func` (`max(number)` the
  greatest), and its rules derive candidates, `rule calls(r, h, d + 1) do
  calls(r, g, d) ... end`. A lattice may be recursive. A relation has at most
  one lattice column, a number or a `symbol`; a `symbol` lattice keeps the
  least (or greatest) string by its text.
- An aggregate is a value in a rule's body: `n = count(holder(object: x))`. A
  variable bound outside the count groups it; the others range inside it. It
  counts the distinct bindings of the variables the atom names, not rows:
  `count(r(x, _))` is one for each `x`. A count answers 0 for a group with no
  match, so a rule whose body is `object(x)` and `n = count(holder(object:
  x))` gives every object a row. An aggregate cannot read a relation of its
  own recursion.
- `count`, `sum`, `min`, `max` and `mean` are the engine's keywords: no
  relation, column or variable takes those names.
- An atom's arguments are variables, constants or `_`. Bind an expression
  first, as in `next = n + 1` and then `reaches(next)`.
- A function that is partial derives no row for a binding outside its domain,
  wherever the expression sits in the rule; the solve neither aborts nor
  answers a default. `to_number(s)` reads `s` only as Rust parses an `i32` (an
  optional sign and digits, nothing around them), and `substr(s, start, len)`
  takes a `start` from 0 to the length of `s` and a `len` that is not
  negative. A negated comparison is no exception. Argus's rules use neither
  function (a test holds that): encode the structure as a column instead of
  parsing it back out of a string.
- Integer `+`, `-` and `*` wrap. There is no division: a quotient is a
  partial function too, and no rule needs one.
- A negated atom's variables are bound by the rule's positive atoms, not taken
  apart from a tuple. When a negation needs part of a value, give that part a
  relation of its own and negate that.
- A rule needs at least one positive atom; restate a body made only of
  negations or constraints with the atom that ranges over its variables.
- An engine plans its own joins: there is no join-order hint. `limit r, n`
  stops a solve as `r` grows past `n` rows, and the solve fails as
  `{:limitsize, relation, rows, limit}`. Every engine, generic or compiled,
  counts `r`'s rows as it derives them, so a fixpoint past the budget stops
  as it grows rather than once it is done.

A program of a caller's own is a rule module, written as argus's are, that
includes the library modules it uses:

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
```

`Argus.analyze(modules, {:rules, MyApp.Rules.Unused})` solves it on the graph:
the module's program is lowered whole, as a shipped one is, and given its rows
from the facts and from the stages it reads, union values among them
(`Argus.Analysis.Catalog.written/1`). `Argus.FlowLog.write/3` writes it to a
file of the caller's choosing, and `Argus.FlowLog.solve/3` solves it once over
rows or a facts directory.

FlowLog text still runs as a program (`{:custom, path}`) when it is
self-contained: it declares the relations it reads itself, as
`examples/contributor/clock.dl` does, since the shipped tree holds nothing to
include. It cannot read a relation that holds union values (`call_arg_var`'s
`source`, the points-to stage's `var_process`): those rows hold ids, the
values' own rows are another relation's, and text declares no union type. A
solve of such a text answers `{:error, {:valued_relation, relation, path}}`.

`mix argus.flowlog solve PROGRAM FACTS_DIR` runs a program over a directory of
`<relation>.facts` files; `PROGRAM` is a `.dl` file, or one of argus's own by
its path in the shipped tree (`analyses/blocking.dl`). With
`--profile` it also prints the arrangements holding the most updates, each
named by its rule expression: a join holding millions of updates is the rule
to restate, for instance by negating before a join that brings in columns the
negation does not read.

A restatement must find the same rows, and the cheapest proof is that it is
the same dataflow: `mix argus.changes` compares FlowLog's plan of every
program with the plans of an earlier commit, and a rule respelled without
changing its meaning moves none. For a change that means to move a plan, the
report names the programs whose rows may have moved. For those,
`mix argus.flowlog facts tmp/ash --checkout ash-09f4259` extracts a corpus
project's facts once, with every stage's outputs;
`mix argus.flowlog bench tmp/ash --save tmp/before.json` measures each program
over them, and after the change `--against tmp/before.json` prints the change in
time from scratch, in one-row edits and in the engine's peak and kept memory,
and names each output whose rows moved.


## Types

A rule that joins a function against an instruction matches nothing and says
nothing. So each is a type of its own. The schema says which fact columns
hold which, and `Argus.Rules.Types` declares them.

**A function is a value**: `type func_id :: mfa(mod: module_name, name: symbol,
arity: number)`, the module as `inspect/1` spells it (`"Demo"`, `":lists"`).
A rule that only carries a function says nothing of it. One that makes a
function from its parts writes the term, and one that wants a part matches it:

```elixir
rule unconditional_call_edge(caller, {:mfa, mod, func, arity}) do
  remote_call(id: id, caller: caller, mod: mod, func: func, arity: arity)
  not conditional_call(id)
end

rule outside_start(g) do
  call_result_var(callee: g)
  not function_def(func: g)
  g = {:mfa, _, "start_link", _}
end

facts sends: [{{:mfa, ":erlang", "send", 2}}, {{:mfa, ":erlang", "send", 3}}]
```

A function joins a function and nothing else: no `symbol` column, no string,
no `match` or `<>`. Where a column holds a function beside something that is
none (a parameter's position, `"dynamic"`), the column is a `symbol` and the
function is written into it as its ID, the text `Mod:name/arity`:
`func_text(g, text)` (`Argus.Rules.Clientlib.Functions`). Host code holds a
function as that ID throughout (an extractor writes it, a finding builder
reads it), and a fact file holds the value's id (`docs/design/union-values.md`,
"A function").

**An abstract object is a value**: what the points-to stage says a variable
may hold, a term, a process or a table. The extractor names one by where it
is made, and the rules name their own (the instance a call keeps of a
callee's start, a supervisor's child):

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
     bound: 100_000_000
```

A rule that follows an object carries it and says nothing of it; nearly every
rule of the stage and every analysis that reads `var_process`,
`server_process` or `process_call` is one. A rule that names an object of its
own builds the value where it once glued a text, and a rule that means the
term an instruction builds says so, since an instruction is no object:

```elixir
rule kept_instance(c, {:kept, c}), do: kept_fresh(site: c)
rule supervised_process({:child, s, pos}, s, pos), do: supervisor_child(supervisor: s, position: pos)

rule start_term(t, b) do
  process_start(id: id, process: b)
  t = {:alloc, id}
  term_allocation(term: t, shape: "tuple", tag: ":ok", arity: "2")
  field_store(term: t, field: "{1}", source: {:process, b})
end
```

So a process is never a term's name that happens to be spelled alike, a
table joins only a table's column, and a column that holds a process or a
module (`RunsConcurrently`'s `entry`) is a union of the two
(`runner :: entry_module(mod) | entry_process(process)`). `pair` and `built`
hold an object, which is why the type has a `bound:` (`H1116`): the count is
of every object a program holds, the facts' among them. Host code holds an
object as the name it always had (`docs/design/union-values.md`, "An
object").

**An instruction's ID and a label are subtypes**: `instr_id` of `symbol`, and
`label` of `number`. A value of a subtype is the string or number it always
was; the engine plans and runs a program as though the types were not there.
The checker is what reads them:

- A subtype joins its parent. A variable in an `instr_id` column and a
  `symbol` column is an `instr_id`.
- Two subtypes never meet: not in one variable, in a negated atom, or on the
  two sides of a comparison. `H0501` and `H0502` name both columns and the
  relations that hold a column of each, since the usual repair is to join
  through one (`instruction(id: i, func: f)` relates the two).
- A head column takes its own type. A `symbol` variable does not fill an
  `instr_id` column (`H0503`): read it from a column that is one.
- A constant, a string built with `<>` and a count have no nominal type, and
  fill any column of their representation.
- `as(value, type)` reads a value as another type of the same representation
  (`v = as(f, instr_id)`). The rules use none: a cast is for the place where
  one value is meant as both, and should be rare enough to explain in a
  comment.

**A module's name is a sealed subtype**: `type module_name :: subtype(symbol),
made_by: [module_named]`. It is the field of a function's module, of
`mod(name)`, `via_registry(registry)` and `runs_module(mod)`, and the type of
every fact column that holds a module's name and nothing else
(`function_def.mod`, `remote_call.mod`, `supervisor_child.supervisor`). A
fact column that holds a module or the word for none
(`dynamic_child.supervisor`, `spawn_call.mod`: a name or `"dynamic"`) is a
`module`, which a rule matches for the name or carries on whole. A generic
text is a `symbol` (an argument's atom, a registered name, a module beside a
file's path), and the checker refuses the wrap that would make a module of
whatever it holds:

```elixir
# does not compile (H0503): `t` is a `symbol`
rule named_target_arg(i, p, {:mod, t}), do: arg_term(id: i, pos: p, kind: "atom", value: t)

# the text is read for what it means
rule named_target_arg(i, p, {:mod, name}) do
  arg_term(id: i, pos: p, kind: "atom", value: t)
  module_named(t, name)
end

# a column that holds a module or none is matched
rule starts_under(mod, sup), do: dynamic_child(supervisor: {:mod, sup}, child_mod: mod)
```

Sealed means no rule reads text as a name by saying so: `as(text,
module_name)` and a name built with `<>` are `H0507` everywhere but in
`module_named(text, name)` (`Argus.Rules.Clientlib.Functions`), which holds
any text but `dynamic` to be a name. `spelled_module(text, module)` is built
on it and answers `dynamic_module()` for the word. A rule with a text that
names a module reads one of the two; one that joins the text against a column
of names (`function_def(mod: m)`) has a name already, as with any subtype.

**What names a value is an `ident`**, and an ETS table a `table_ident`
(`Argus.Rules.Types`). A key, a table or a process's name that two sites are
joined on is one column of the union: `literal(value)`, `param(pos)`,
`field(key)`, `element(index, param)`, `local(site)`, `self()`,
`tuple(spelled)`, `dynamic()`, `any()`. A rule matches the constructor it
wants, holds two identities apart with `!=`, and carries one variable; a
position in it is a number, joined with an argument's position as it is:

```elixir
rule param_write(write: w, func: g, table: table, pos: q) do
  table_write(w, g, table)
  write_key(w, {:keyed, {:param, q}})
end

rule ets_accessor(g, w, "param") do
  lone_ets_operation(g, w)
  operation_key(w, k)
  k != {:literal, _}
  k != {:dynamic}
end
```

A test over every constructor of both of two identities is a rule for every
pair of them, so where a rule asks how two identities stand to one another
it asks their shapes (`CheckThenAct`'s `shape`, `shapes_may_agree`). A
vocabulary an analysis adds to (`races`' `rival_key`: a key, or one minted
at the write) is a union of its own around the `ident`, not more words in
it. An output that shows an identity without its constructor asks for the
text with `key_text` (`Argus.Rules.Clientlib.CheckThenAct`).

Declare a new relation's columns with the types of what they hold. A column
that holds either kind on purpose stays `symbol`: a tagged union such as
`carries.source`, a site where `kind` is `"site"` and a function where it is
`"call"`; a function is written into such a column as its ID (`func_text`).
The reachability components (`Argus.Rules.Clientlib.Reach`) walk functions,
and what a walk carries beside them, its `target` or its `root`, is an
instruction or a name in one instance and a function in another. Each walk is
written once, in a component that leaves that column's type to its instance:
`Backward` declares the type parameter `type target`, and an instance is
`Backward[target: symbol]` or `Backward[target: func_id]`. A column that also
takes a plain string stays `symbol` too, and so does everything derived from
it.

`mix herbrand.nominal` works the types out: it follows the values from the
typed columns through every program's rules, and reports each derived column
one subtype reaches, each that two reach (a candidate defect, or a deliberate
union), and each left untyped with what stood in the way. `--write` declares
the first kind and leaves a library relation as declared. Run it after the
schema gains or changes a typed column.

## Values across functions

A rule asking which literal a parameter holds reads the values stage
(`Argus.Rules.Staged.Values`): `param_value` for what it may hold from any
caller, `param_complete` before claiming that is all of it, `arg_value` for
what one caller hands a callee, and `param_origin` for the call spelling a
literal, to credit the value to that caller (a call's target is that caller's
dependency, a read its read). A rule asking which process or table a variable
holds reads points-to. Neither follows `call_arg_forward` through the callers
itself: a closure written for one rule reaches depths and positions the others
do not, and a fix to one leaves the rest behind. Positions are spelled as
term-flow spells a parameter (`"0"`).

A closure of a rule's own is still right for what no literal is: the field of a
caller's state a parameter holds (`param_field`), a tuple's tag, a key's
identity as `Argus.Rules.Clientlib.CheckThenAct`'s `lift` renames it call by call inside a
summary, where one caller's values must not meet another's.

## Names and comments

Relations, columns and Elixir names use the words [the glossary](../glossary.md)
defines, which follow the program-analysis literature where it has a term: a
*variable* holds an *object*, a *field load* reads a *field*, a stage is
*field-insensitive*, not a "source" that "points" to a "leaf" in a "coarse" pass.
A new concept gets a glossary entry and a name in those words; an old name that
needs the glossary to be understood is renamed rather than explained.

- Spell words out: `receive`, `dependency`, `operation`, `supervisor`,
  `dictionary`. Keep the abbreviations BEAM and OTP use themselves (`pid`, `mfa`,
  `ref`, `ets`, `rpc`, `etf`, `statem`, `init`, `info`) and the house column
  names (`func`, `mod`, `id`, `site`, `pos`, `arg`, `param`).
- Name a column for its role, not with a letter: `object`, `count`, `reach`.
  Layer 1 relations keep the bytecode's own column names (`op`, the opcode).
- Use names that state the property: fails_if_row_missing, runs_in_another_process.
  Put the subject first and name variables for their role.
- Use nouns for entities and detected defects, such as EtsRow or missing_row_race.
- Reuse a shared concept from clientlib when it means the same thing. Keep distinct
  concepts separate, especially possible versus guaranteed properties.
- Relation names cannot be overloaded by arity; choose an unambiguous name.
- Start a comment with what the relation means. Add only the assumptions, unknown
  cases or implementation reason a reader needs to use it correctly.
- Put historical examples, measurements and discarded approaches in the change
  record. Do not make readers reconstruct current behaviour from a sequence of fixes.

A useful comment explains why a condition exists or what a result guarantees. It
does not narrate each join, repeat the identifier, or promise more precision than
the rules provide. Keep an example when it distinguishes easily confused shapes,
such as nested exit reasons or timer-message tuples.

## Suppressions

Distinguish a condition required by the defect's definition, a heuristic that a
pattern is safe, and a filter that removes duplicate evidence. A negated atom can
serve any of these purposes. State what the condition establishes and which
assumptions it relies on.

Require evidence for the operation being suppressed: release this reference, guard
this table before use, wait for this child's exit, or handle this exception on the
required paths. A similar operation elsewhere in the module is insufficient.
Unknown options, owners and callers are not evidence of safe defaults or exclusivity.

Keep a safe case and the nearest defect each suppression must still report. Useful
counterexamples use the wrong reference, check after use, protect only one branch,
add a writer, reopen a gate or return an existing PID from a supposed fresh start.
`test/exclusions/` and `test/soundness/` retain these cases.

Evaluate changes at the output: added helper rows can be removed by another filter
or affect only evidence. Removing one condition can show where it matters in a
dataset; no changed rows do not prove it redundant for every program. Exercise the
priors, points-to modes and optional analyses the condition depends on. Keep measured
counts with the change that produced them, and document specific assumptions beside
the affected finding or shared model.

## Refactors and behaviour changes

A rule refactor preserves every finding field, including identity, severity, source
anchors and evidence. Use the relevant fixture, soundness and corpus comparisons
for the code being changed; do not rely on a machine-specific scratch harness path.

If a rewrite intentionally changes which programs are reported, describe the changed
condition and its counterexamples. Keep that behaviour change distinguishable from
mechanical restructuring. Update the affected catalog entry and shared model, and
keep a counterexample for any new suppression.

Documentation-only edits need no rule changes. When schema documentation changes,
refresh its generated modules (`mix argus.gen.rules`) so the schema and the
generated `@doc`s agree.
