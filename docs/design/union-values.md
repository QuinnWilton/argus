# Union values in the host

How a value of a union type travels through argus: from the producer that hands
it, through fact files and the stage graph, to the rows a caller reads. The rules'
side (what a union type is, how a rule spells and matches a value, what a lowered
program looks like) is Herbrand's, in [`docs/herbrand/semantics.md`](../herbrand/semantics.md).

A `source` is where a value comes from inside one
function (`param(pos) | result(call) | load(load) | ... | self()`), which the
term-flow relations of `Argus.Schema.Processes` hold in one column, the
points-to stage follows, and its published `var_process` and `var_table` hold.
A `where` is the instruction a row points at or none (`at(site) |
nowhere() | somewhere()`), which `supervisor_site` holds and an analysis's
output holds where its row may have no instruction to point at; a finding
builder is handed the value and matches its constructor
(`Argus.Findings.Anchor`). A function, `mfa(mod, name, arity)`, is in nearly
every relation ("A function" below). The dependence relations
(`Argus.Schema.Dependence`) hold what a value or a decision depends on as an
`origin` (`param(pos) | call(callee) | site(site)`), which
`Argus.Extractors.Dependence` hands as the tuple it already computed. What
names a value where two sites are joined on it (a key, a table, a process's
name) is an `ident` (`literal(value) | param(pos) | field(key) | element(index,
param) | local(site) | self() | tuple(spelled) | dynamic() | any()` and
others, "An identity" below), which the ETS, Mnesia, registry, shared-store,
timer and argument producers hand through `Argus.Extractor.Identity.value/1`,
and an ETS table is a `table_ident` the rules build. The points-to stage's
abstract objects are an `object` ("An object" below), which a `source`'s
term, process and table hold. The machinery below is what they travel on.

A constructor's name does not carry its type's (`runs` is `function(func) |
module(mod) | dynamic()`), and a word two types share is the same thing in
both: [the rule style](rule-style.md) has the table. A value's id is computed
from the type's name with the constructor's, so `{:dynamic}` of a `module` and
of a `runs` are two ids, and a decoded row's tuple is read by its column's
type.

## A type, and a column of it

A union type is declared as data (`t:Argus.Values.type/0`): its name and its
constructors, each with its fields, a field a string, a number or a value of a
declared type. A column of a relation is declared `{:value, type}`
(`t:Argus.Schema.field_type/0`).

| Whose | Where the type is declared | Where a relation with such a column is |
|---|---|---|
| argus's | `Argus.Schema.Types` (`Argus.Schema.types/0`) | a concern module of `Argus.Schema`; `Argus.Schema.valued/0` lists them |
| an extractor's outside argus | its `declarations/0` (`Argus.Extractor`) | the same `declarations/0` |

`mix argus.gen.rules` declares the schema's types in `Argus.Rules.Types`, in the
rules' own words (`type where :: at(site: instr_id) | nowhere() | somewhere()`), and a relation's
column by the type's name. A program of a caller's own gets the schema's types
by including argus's rule modules, and declares a type of its own itself; a
value's id is computed from the type's and the constructor's names, so two
declarations under one name must agree, and `Argus.Values.declared/1` refuses
two that do not.

## A function

A function is the value `mfa(mod, name, arity)` of the type `func_id`: its
module as `inspect/1` spells it, its name and its arity. A rule builds one
from the parts (`{:mfa, mod, "init", 1}`), matches one for a part
(`g = {:mfa, _, "start_link", _}`) and names one as a term, and a function
joins nothing but a function (`docs/design/rule-style.md`, "Types").

Host code holds a function as its ID, the text
`"Mod:name/arity"` (`Argus.InstrId.func_id/3`). The two meet at the places
rows are written and read, and nowhere else:

| Where | What happens |
|---|---|
| A column declared `:func_id` (`t:Argus.Schema.field_type/0`), in the schema or by an extractor, and a field of a type declared so | It is a column of the type `func_id` to everything below (`Argus.Values.type_of/1`). |
| A producer's rows are taken (`Argus.Values.encode/2`, in `Argus.Pipeline`) | The ID is taken apart into the value (`Argus.Values.function/1`), which becomes its id and a row of `func_id__mfa__given` (the id, the module, the name, the arity). Text that is no function's ID fails the producer's step. |
| Rows are read back (`Argus.Facts.decode/2`, `Argus.Values.decode/2`, a solve's answer through `Argus.FlowLog.Values.decode/2`) | The id is the function's ID again (`Argus.Values.function_id/1`): what an extractor wrote, and what a rule that glued the same parts as text would have written. |
| A fact a rule module states is read as a host table (`Argus.Tables`) | A term `{:mfa, mod, name, arity}` is its ID. |
| Rows are compared (`mix argus.facts diff`, `bench --against`) or shown (`mix argus.debug`) | A function is its ID, with no renaming: a directory written before functions were values compares equal to one written after, where nothing else moved. |

So an extractor, a finding builder and a caller of `Argus.analyze/3` hold the
ID, and a finding's text is that text. A fact file and an engine hold a 128-bit
id in decimal in a function's column, and a program reads such a relation only
as a rule module, like any relation that holds a value ("Programs that read a
value").

A column that holds a function *or* something else (a parameter's position, a
module, `"dynamic"`) is not a function's column: it is `:symbol`, holds the ID
as text beside the other words, and a rule reads the function in it through
`func_text` (`Argus.Rules.Clientlib.Functions`). Each such column is a union
waiting to be declared, as `where` and `span_end` were.

`Argus.Facts.decode/2` is also handed rows no file ever held: the emitter's,
which the in-process passes decode before a producer's rows are taken. A
function's column holds the ID there already, and is left as it is: an id is
digits alone, which no function's ID is.

## A module

A column that names a module names, in places, something that is none: a
call's target is a module, the registry a `via` tuple names, or nothing the
bytecode says. Host code spells the three in one column of text
(`"Demo.Server"`, `"via:Demo.Registry"`, `"dynamic"`), told apart by comparing
with the words. To the rules they are the type `module`:

```elixir
type module :: mod(name: module_name) | via_registry(registry: module_name) | dynamic()
```

A rule that wants the module matches it (`sync_call(f, {:mod, m})`), and so
reads no row of the other two; one that carries a target on carries the
value; and a target joins a module's name only through the pattern, so the
word cannot meet a module that happens to be spelled like it. The
columns are those of a request's target and what follows from one
(`sync_call.callee_mod`, `sync_request.mod`, `server_process.mod`, the
dependency relations' `to_mod`): `mix argus.changes` lists the relations
programs share that hold one.

A module's name, in `mod(name)`, in `via_registry(registry)`, in
`module(mod)` and in a function's `mfa(mod, name, arity)`, is the sealed
subtype `module_name` (`Argus.Schema.sealed/0`; `docs/design/rule-style.md`,
"Types"). A fact column that holds names and nothing else is declared
`:module_name` and is text in a fact file. A fact column that
holds a name or `"dynamic"` is a `module` (`{:value, :module}`:
`spawn_call.mod`, the `supervisor` of `dynamic_child`, `added_child`,
`dynamic_child_restart`, `shorthand_arg`, `shorthand_option`,
`task_supervisor_start` and `task_supervisor_cap`): the producer writes the
text, which is read as the value where its rows are taken, so
`"dynamic"` is `dynamic()` and a rule that wants the name matches
`mod(name)`. A generic text (an argument's atom) is text to the rules, and a
rule cannot wrap it as a module: it reads `module_named`, or
`spelled_module`, which answers `dynamic()` for the word. So no rule
makes a module spelled `dynamic`, and the compiler is what says so.

Host code holds a module as text, as it holds a
function as its ID, and the two meet in the same places:
`Argus.Values.spelled/2` reads the text as the value where a producer's rows
are taken, and `Argus.Values.spelling/2` answers the text where rows are
read back (`Argus.Values.decode/2`, `Argus.Facts.decode/2`, a solve's answer
and a stage's published relations through `Argus.FlowLog.Values.decode/2`).
A column is declared `{:value, :module}`. An output column that shows a peer
beside words of its own (`call_chain.to`) stays
text, and its rule spells the module with the inline `module_text`
(`Argus.Rules.Clientlib.Functions`); one that holds a peer beside something
that is none is a union with a constructor that holds the `module`
(`blocks_on_peer.dependency`, a `waited_on`: `peer(module)`), and the module
inside it is that text to host code.

What a started process runs is held the same way. To host code
`process_start.runs` is the ID of the function a spawn enters, a server's
callback module, or `"dynamic"`, in one column of text. To the rules it is the
type

```elixir
type runs :: function(func: func_id) | module(mod: module_name) | dynamic()
```

so a rule matches what it wants (`process_start(runs: {:function, g})`)
and the columns that carry a start's `runs` on carry the value. Host code
hands and reads the text; text that spells a function's ID is the function.
The inline `runs_server` reads a server's start as the `module` a call's
target would name, and `runs_text` spells a `runs` for a column of text
(`unreceived_message.runs`).

## An identity

`Argus.Extractor.Identity` names the value a register holds in the words two
sites can be joined on, as a pair of texts: a source's word and a value the
word gives its meaning (`"param"` and `"0"`, `"element 1"` and `"0"`, `"self"`
and `""`). A fact holds it in one column of the type `ident`
(`Argus.Schema.Types`), a position a number in it. The extractors compute
the pair, and hand the value where they add the fact
(`Argus.Extractor.Identity.value/1`: `{:param, 0}`, `{:element, 1, 0}`,
`{:self}`); the shared-store extractor hands two forms of its own, `held(func,
value)` for a value only the function's bytecode names and `mapped(transform,
of)` for a store or a key a pure helper is applied to.

The rules build identities of their own: `ets_table(table)`, an ETS table as the
resource of a check-then-act (`table_resource`, `Argus.Rules.Clientlib.Tables`),
and `names(scope)`, the names a registry holds as one (a `name_scope`:
`registered() | registry(name) | dynamic()`, which `name_lookup` and
`creating_operation` hold), neither of which a producer hands, and `element_of(index, of)` and `mapped(transform, of)`
around what a caller's argument names (`Argus.Rules.Clientlib.SharedStoreClaim`).
`element_of` and `mapped` hold an `ident`, so the type holds itself. It declares no
`bound:`: every rule that builds one builds it around a value a fact gives,
never around one its own recursion derived, which is what the growth lint
(`H1116`) holds a rule to, so no value is deeper than a `mapped` of an `element_of`
and nothing is counted while the recursion runs.

An ETS table is a `table_ident` (`named(name) | new(site) | slice(site, field) |
read_from(mod, path) | handed_in(pos, way_in)`), built by the rules from
`ets_table_path`, `ets_new` and points-to. An analysis output that names a
table for a finding holds a `table_ident` or a `table_shown`, and the finding's
builder matches the decoded tuple (`Argus.Analyses.Races`).

## An object

What a variable may hold, to the points-to stage, is to host code a name in a
column of text: the instruction that builds a term, the same with a path for a part of
what a call builds, `"<kind> <id>"` for a started process and `"table <id>"`
for an ETS table, as `Argus.Extractors.TermFlow` writes them, and the names
the rules glued for objects of their own. To the rules it is the type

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

so a term, a process and a table cannot be confused or joined by accident,
and a rule that means the term an instruction builds writes `{:alloc, id}`
(`docs/design/rule-style.md`, "Types"). A `source`'s `term`, `process` and
`table` fields hold one.

Host code holds an object as that name, as it holds a module
as its text, and the two meet in the same places:

| Constructor | The name host code holds | Who makes it |
|---|---|---|
| `alloc(site)` | `Demo:run/1#3` | the extractor: a term built at the instruction |
| `part(site, path)` | `Demo:run/1#3/0.1` | the extractor: a part of what a call builds, by its path inside the result (a path stays text) |
| `started(kind, site)` | `server Demo:run/1#3` | the extractor: a process, `kind` one of `spawn`, `server`, `agent` |
| `ets(site)` | `table Demo:run/1#3` | the extractor: a table |
| `pair(map)` | `pair <map>` | a rule: the pair a map's enumeration yields |
| `kept(call)` | `start <call>` | a rule: the instance a call keeps of a start its callee makes |
| `kept_result(call)` | `result <call>` | a rule: the `{:ok, pid}` such a start answers |
| `built(call, term)` | `built <call> <term>` | a rule: the instance a call keeps of a term its callee builds |
| `outside(callee)` | `outside Mod:name/arity` | a rule: what a start outside the program answers |
| `child(supervisor, pos)` | `child Demo.Sup#0` | a rule: a supervisor's child |

`Argus.Values.spelled/2` reads a name as the value where a producer's rows
are taken, and reads only those an extractor writes, strictly: the name
is taken apart at the instruction (`Argus.InstrId.parse/1`, the shortest
beginning of the name that is one, since a path's steps may name other
terms), its parts must spell the name back, and text that is none of
them fails the producer's step by name. The rules' own are never read from
text: an instruction's ID may hold a space (a function's name may), so
`built <call> <term>` has no one reading. Whoever hands such an object
(a test that stands in for the stage, a tool) hands the value, `{:kept,
call}`. `Argus.Values.spelling/2` writes every one, the rules' own as the
rules glued them, where rows are read back (`Argus.Values.decode/2`,
`Argus.Facts.decode/2`, a solve's answer and a stage's published relations
through `Argus.FlowLog.Values.decode/2`). So a finding builder, a notice
that names the stage's hub objects, `mix argus.debug` and the tools that
compare rows see those names, a source read back holds the name
(`{:term, "Demo:run/1#3"}`), and no renaming is needed to compare a
directory written before with one written after.

Some constructors hold an object (`pair`, `built`), so the type limits its values (`H1116`,
`docs/herbrand/semantics.md`, "Bounds"). Neither is built without end as the
rules stand (a pair is a tuple and is asked for no pair, and a `built`
instance wraps a term a function returns, which a fact gives); the limit is
what says so to the checker. It counts every object a program holds, those
the facts give among them. A program that builds an object (the points-to
stage's) counts them in its solve, and one past the limit stops with
`{:value_limit, "object", rows, limit}`. A program that builds none holds
only the objects it is given, reads no row of the type to count, and has
them counted for it before it is solved: the facts' and the stages' rows of
the type's constructors, each value once (`Argus.FlowLog.Values`,
`uncounted`), with the same answer.

## A producer hands the value

A producer returns the value where the column is a value's: `{:at, site}`,
`{:nowhere}`, a tuple of the constructor's name and its fields, a string where a
field is one and an integer where it is a number. Where its rows are taken
(`Argus.Pipeline`) each value becomes its id, in decimal, and each different value,
at any depth, a row of its constructor's *given relation*
(`type__constructor__given`: the id, then the fields), among the producer's own
rows (`Argus.Values.encode/2`). A column of a number is handed the same way, the
integer, and spelled there in decimal. Everything past that point holds text: a
module's pack, a fact file, an engine's input. A term that is no value of its
column's type fails the producer's step by name, as any malformed row does.

The ids are computed without Herbrand's code, because extraction is versioned by
the code it reaches (`Herbrand.BoundaryTest`); a property holds them to
`Herbrand.Values.encode/2`.

Every producer's rows are read against the declared types (`Argus.Pipeline`):
every producer hands a function, which is a value. A producer that hands a tuple
where no column is declared of a value fails its step, as one that hands an
integer to a column of text or text to a column of a number does.

`Argus.Facts.decode/2` reads a facts map back: a column of a union type as the
value, from the given rows the facts hold. An id whose given row is missing, and an
id that two different rows hold, are errors, not values.

## Through the stage graph

A program that holds union values has a sidecar beside its text (`Argus.FlowLog.Values`),
which says, among what reads its solve back, which of its inputs are *given* a
constructor's rows. The graph resolves such an input after the others
(`Argus.Graph.Solve`):

- the facts' given relation of that constructor, where the facts declare the type;
- for each stage the program reads a relation from, the output of that stage's
  solve that holds the constructor's rows (`Argus.FlowLog.Values.handed/2`, over
  the two programs' sidecars; `stage_values` is what the stage offers).

One source is the input as it is; several are one file of all their rows, each
different row once; none is the empty relation. An id is the hash of the value's
contents, so the rows of every source are rows of one relation, and a value the
reader builds itself with the same contents has the same id as one it was handed.

A stage that publishes an id writes the rows of the value it stands for out
with it, whether it built the value or was handed it. So a reader is given what
it needs by the stages it reads a relation from, and the stages those read in
their turn need not be asked.

A program that declares a constructor otherwise than a stage it reads fails by
name (`{:value_declared, type, stage}`).

A caller reads a solve of such a program as the program was written
(`Argus.analyze/3`, the `findings` query, `Argus.FlowLog.run/3`): a column of a
union type holds the value, and the relations the lowering added are not
answered.

## What a program reads of the values it is given

A lowered program reads a constructor's given rows only where it needs the rows
(`Herbrand.Pass.Constructors`): a rule takes a value of it apart, an output may
hold one, or its type's values are counted. One that only passes a source from
an input to an output, joins on it or compares it reads none. Nothing holds two
values apart, in a program or in the host: equal ids are equal values ("Ids"
below).

A type with a `bound:` whose values a program is only given is counted by the
host, since such a program counts none (the plan's `uncounted`,
`t:Argus.FlowLog.Values.plan/0`): on the graph where the program's inputs are
resolved (`Argus.Graph.Solve`), and over a facts directory before each solve
(`Argus.FlowLog.Values.check_dir/2`). More than the limit is
`{:error, {:value_limit, type, rows, limit}}`, the answer a solve that counted
would give.

## A facts directory

`Argus.FactsDir.extract/3` writes the given relations of the schema's
types beside the schema's relations, after the facts' check. A stage's solve
into a directory hands the rows of the values it publishes on with them: each
constructor's rows it wrote are put with the given rows the directory holds
(`Argus.FlowLog.Values.hand_on/3`), from the graph (`Argus.Run`) and where a
stage is derived over the directory itself (`Argus.FactsDir.derive_points_to/2`
and its siblings). So a program or a reader over the directory finds a row for
every id a relation of it holds: the points-to stage builds sources no fact
gives, and `var_process` may hold one.

## A session's own producers and stages

The shipped stages are a constant of the compiled rules. So that the routing
above is exercised beyond them
(a value handed from one stage to the next, two stages that each build one), a
session can be extended
(`Argus.Graph.extend/2`, `Argus.Graph.Extension`):

- `producers:` are extractors run over every module beside argus's own; the
  relations they declare are relations a program may read;
- `stages:` are programs solved as stages, in the order given, each over the facts
  and what the stages before it publish (its outputs written to a `.facts` file).

The producers are also an option of `Argus.analyze/3` and
`Argus.FactsDir.extract/3` (`extractors:`, with the rule module that reads
their relations: `Argus.Analysis`, "With an extractor and options of its own"). The
stages are the graph's interface alone: the tests of this machinery set them, and a
frontend with staged programs of its own could.

## Comparing rows that hold values

An id says nothing to a reader, and a column that holds a value holds a
number where an earlier version's held text, so the tools that compare rows compare the values, spelled as text by a *renaming*
(`Argus.Values.Renaming`): for each type, a function from a value to the column or
columns that stand in its place.

| Tool | What it reads the values from |
|---|---|
| `mix argus.facts diff A B --renaming FILE` (`Argus.Facts.Diff`) | each directory's given relations; a directory with none holds text, and is compared as it is |
| `mix argus.flowlog bench FACTS --against SAVED --renaming FILE` (`Argus.FlowLog.Bench`) | the program's sidecar and its solve's constructor outputs; the outputs measured are the written program's |

This is the gate of every change that makes a column a value's: the renaming says
how the rows before spelled what the value now holds (`fn {:nowhere} -> ""; {:at,
site} -> site end`), and the rows after, so spelled, are to be the rows before.
Without a function for a type its values are spelled by `Argus.Values.spell/1`
(`at("M:f/1#3")`), which is enough to compare two runs that both hold values.

## Ids

A program lowered for FlowLog holds a value as a 128-bit id, a hash of the value's
type, constructor and contents (`Herbrand.Values`), in a column of the engine's
type `id128`, which the engine interns: a row holds an id in one 32-bit slot, as
it holds a symbol. Whoever writes a value for such a program computes the same
hash: a rule that builds it, a producer that hands it (`Argus.Values.encode/2`),
a stage whose output another program reads. There is one way to compute it, so
every party's ids are every other's, across runs, sessions and toolchains, and a
fact file or a stage's output holds an id as the decimal number its bits spell.

**Two values are taken never to share an id.** Nothing looks for two that do
(`docs/herbrand/semantics.md`, "Identity", gives the chances: about 10⁻²⁵ for
ten million values of one constructor). So nothing checks given rows before a
solve, and no answer says two values met: a join on an id is a join on the
value.

**A constructor declared otherwise is an error, by name.** A program that reads
a stage which declares a type's constructors in another order, or bounds a list
type differently, fails with `{:value_declared, type, stage}`: an id carries its
constructor's place and a bounded list's length. Without that check the reader
would find no row for an id it reads and answer an empty relation.

## Programs that read a value

A program reads a relation that holds a value only with the type declared, and
only lowered whole: which of the type's constructors it reads, and where it
builds a value, decide its text. So:

- a shipped program is one file of the tree, its sidecar beside it when it
  holds a value (`analyses/shutdown.values`); a program that reads no `source`
  has none;
- a caller's program is a rule module that includes argus's own
  (`{:rules, module}`, or `Argus.FlowLog.write/3` for a file), lowered whole as
  a shipped one is and routed by the graph through its sidecar;
- `.dl` text declares no union type. Text that reads a valued relation would
  read ids with no rows to read them by, and is refused by name
  (`{:valued_relation, relation, path}`, `Argus.FactsDir.valued?/1`).

## Showing and reading rows

| Reader | What it does with a column that holds a value |
|---|---|
| `Argus.Facts.decode/2` | The value, for a fact relation and for a stage's (`Argus.Staged.columns/1` answers `{:value, type}`), from the given rows in the map it is handed. |
| `Argus.Values.decode/2` | The value in place, in positional rows. |
| `mix argus.debug`, the explorer (`Argus.Debug.rows!/3`) | The constructor's term (`param(0)`), read from the given relations among a run's facts and the constructors' rows the run's solve wrote; a bundle records which columns of the program's relations hold one. |
| `mix argus.facts diff`, `mix argus.flowlog bench --against` | The value spelled by a renaming (above), a stage's relation as a fact relation's. |

## What is not reached yet

- **The base producer's rows hold functions and one other value.** `:base`
  (the emitter and its derivations) writes a function in most of its
  relations and a `module` in `spawn_call`, both as the text host code holds
  them; `Argus.Extractors.TermFlow`, `Argus.Extractors.Supervision`,
  `Argus.Extractors.Dependence` and the producers of an `ident`
  (`Argus.Extractors.ETS`, `Mnesia`, `ProcessRegistry`, `SharedStore`,
  `ErrorHandling` and `Arguments`) are the shipped producers that hand values
  of the other types.
- **An output's key shown without its kind is text.** `ets_check_then_act`,
  `ets_broad_delete`, `mnesia_check_then_act` and `shared_store_claim` show a
  key (and the last a store) as the half of the pair they always showed, which
  `key_text` spells from the `ident`; a Mnesia record is its table's name and
  that text. Two identities of different constructors that are shown alike
  are one row there.
- **Lists and records in a fact relation's type** cannot be declared: a type of
  the schema is a union of scalars and values.
