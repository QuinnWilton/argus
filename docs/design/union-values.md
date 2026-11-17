# Union values in the host

How a value of a union type travels through argus: from the producer that hands
it, through fact files and the stage graph, to the rows a caller reads. The rules'
side (what a union type is, how a rule spells and matches a value, what a lowered
program looks like) is Herbrand's, in [`docs/herbrand/semantics.md`](../herbrand/semantics.md).

The first value argus ships is a `source`: where a value comes from inside one
function (`param(pos) | result(call) | load(load) | ... | self()`), which the
term-flow relations of `Argus.Schema.Processes` hold in one column, the
points-to stage follows, and its published `var_process` and `var_table` hold.
The second is a `where`: the instruction a row points at or none (`at(site) |
nowhere() | somewhere()`), which `supervisor_site` holds and an analysis's
output holds where its row may have no instruction to point at; a finding
builder is handed the value and matches its constructor
(`Argus.Findings.Anchor`). The third is in nearly every relation: a function,
`mfa(mod, name, arity)` ("A function" below). The dependence relations
(`Argus.Schema.Dependence`) hold what a value or a decision depends on as an
`origin` (`param(pos) | call(callee) | site(site)`), which
`Argus.Extractors.Dependence` hands as the tuple it already computed. What
names a value where two sites are joined on it (a key, a table, a process's
name) is an `ident` (`literal(value) | param(pos) | field(key) | element(index,
param) | local(site) | self() | tuple(spelled) | dynamic() | any()` and four
more, "An identity" below), which the ETS, Mnesia, registry, shared-store,
timer and argument producers hand through `Argus.Extractor.Identity.value/1`,
and an ETS table is a `table_ident` the rules build. The points-to stage's
abstract objects are an `object` ("An object" below), which a `source`'s
term, process and table hold. The machinery below is what they travel on.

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
rules' own words (`type where :: at(site: instr_id) | nowhere()`), and a relation's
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

Host code holds a function as it always has: its ID, the text
`"Mod:name/arity"` (`Argus.InstrId.func_id/3`). The two meet at the places
rows are written and read, and nowhere else:

| Where | What happens |
|---|---|
| A column declared `:func_id` (`t:Argus.Schema.field_type/0`), in the schema or by an extractor, and a field of a type declared so | It is a column of the type `func_id` to everything below (`Argus.Values.type_of/1`). |
| A producer's rows are taken (`Argus.Values.encode/3`, in `Argus.Pipeline`) | The ID is taken apart into the value (`Argus.Values.function/1`), which becomes its id and a row of `func_id__mfa__given` (the id, the module, the name, the arity). Text that is no function's ID fails the producer's step. |
| Rows are read back (`Argus.Facts.decode/2`, `Argus.Values.decode/2`, a solve's answer through `Argus.FlowLog.Values.decode/2`) | The id is the function's ID again (`Argus.Values.function_id/1`): what an extractor wrote, and what a rule that glued the same parts as text would have written. |
| A fact a rule module states is read as a host table (`Argus.Tables`) | A term `{:mfa, mod, name, arity}` is its ID. |
| Rows are compared (`mix argus.facts diff`, `bench --against`) or shown (`mix argus.debug`) | A function is its ID, with no renaming: a directory written before functions were values compares equal to one written after, where nothing else moved. |

So an extractor, a finding builder and a caller of `Argus.analyze/3` are as
they were, and a finding's text is the same text. What changed is what a
fact file and an engine hold in a function's column (a 64-bit id in decimal),
and that a program reads such a relation only as a rule module, like any
relation that holds a value ("Programs that read a value").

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
bytecode says. As text the three were one column (`"Demo.Server"`,
`"via:Demo.Registry"`, `"dynamic"`), told apart by comparing with the words.
To the rules they are the type `module`:

```elixir
type module :: mod(name: symbol) | via_registry(registry: symbol) | dynamic_module()
```

A rule that wants the module matches it (`sync_call(f, {:mod, m})`), and so
reads no row of the other two; one that carries a target on carries the
value; and a target joins a module's name only through the pattern, so the
word can no longer meet a module that happens to be spelled like it. The
columns are those of a request's target and what follows from one
(`sync_call.callee_mod`, `sync_request.mod`, `server_process.mod`, the
dependency relations' `to_mod`): `mix argus.changes` lists the relations
programs share that hold one.

A module's name, in `mod(name)`, in `via_registry(registry)`, in
`runs_module(mod)` and in a function's `mfa(mod, name, arity)`, is the sealed
subtype `module_name` (`Argus.Schema.sealed/0`; `docs/design/rule-style.md`,
"Types"). A fact column that holds names and nothing else is declared
`:module_name` and is text in a fact file as before. A fact column that
holds a name or `"dynamic"` is a `module` (`{:value, :module}`:
`spawn_call.mod`, the `supervisor` of `dynamic_child`, `added_child`,
`dynamic_child_restart`, `shorthand_arg`, `shorthand_option`,
`task_supervisor_start` and `task_supervisor_cap`): the producer writes the
text it always wrote, which is read as the value where its rows are taken, so
`"dynamic"` is `dynamic_module()` and a rule that wants the name matches
`mod(name)`. A generic text (an argument's atom) is text to the rules, and a
rule cannot wrap it as a module: it reads `module_named`, or
`spelled_module`, which answers `dynamic_module()` for the word. So no rule
makes a module spelled `dynamic`, and the compiler is what says so.

Host code holds a module as the text it always wrote, as it holds a
function as its ID, and the two meet in the same places:
`Argus.Values.spelled/2` reads the text as the value where a producer's rows
are taken, and `Argus.Values.spelling/2` answers the text where rows are
read back (`Argus.Values.decode/2`, `Argus.Facts.decode/2`, a solve's answer
and a stage's published relations through `Argus.FlowLog.Values.decode/2`).
A column is declared `{:value, :module}`. An output column that shows a peer
beside words of its own (`blocks_on_peer.dependency`, `call_chain.to`) stays
text, and its rule spells the module with the inline `module_text`
(`Argus.Rules.Clientlib.Functions`).

What a started process runs is held the same way. `process_start.runs` was
the ID of the function a spawn enters, a server's callback module, or
`"dynamic"`, in one column of text, and a rule that wanted the function
looked the text up (`function_of_text`). It is the type

```elixir
type runs :: runs_function(func: func_id) | runs_module(mod: symbol) | runs_dynamic()
```

so a rule matches what it wants (`process_start(runs: {:runs_function, g})`)
and the columns that carry a start's `runs` on carry the value. Host code
hands and reads the text; text that spells a function's ID is the function.
The inline `runs_server` reads a server's start as the `module` a call's
target would name, and `runs_text` spells a `runs` for a column of text
(`unreceived_message.runs`).

## An identity

`Argus.Extractor.Identity` names the value a register holds in the words two
sites can be joined on, and a fact held that as two columns of text: a source's
word and a value the word gave its meaning (`"param"` and `"0"`, `"element 1"`
and `"0"`, `"self"` and `""`). It is one column of the type `ident`
(`Argus.Schema.Types`), a position a number in it. The extractors still compute
the pair, and hand the value where they add the fact
(`Argus.Extractor.Identity.value/1`: `{:param, 0}`, `{:element, 1, 0}`,
`{:self}`); the shared-store extractor hands two forms of its own, `held(func,
value)` for a value only the function's bytecode names and `mapped(transform,
of)` for a store or a key a pure helper is applied to.

Three constructors are the rules' and no producer hands them: `table(table)`,
an ETS table as the resource of a check-then-act (`table_resource`,
`Argus.Rules.Clientlib.Tables`), and `part(index, of)` and `mapped(transform,
of)` around what a caller's argument names (`Argus.Rules.Clientlib.SharedStoreClaim`).
The last two hold an `ident`, so the type holds itself. It declares no
`bound:`: every rule that builds one builds it around a value a fact gives,
never around one its own recursion derived, which is what the growth lint
(`H1116`) holds a rule to, so no value is deeper than a `mapped` of a `part`
and nothing is counted while the recursion runs.

An ETS table is a `table_ident` (`named(name) | new(site) | slice(site, field) |
field(mod, path) | handed_in(pos, way_in)`), built by the rules from
`ets_table_path`, `ets_new` and points-to. An analysis output that names a
table for a finding holds a `table_ident` or a `table_shown`, and the finding's
builder matches the decoded tuple (`Argus.Analyses.Races`).

## An object

What a variable may hold, to the points-to stage, was a name in a column of
text: the instruction that builds a term, the same with a path for a part of
what a call builds, `"<kind> <id>"` for a started process and `"table <id>"`
for an ETS table, as `Argus.Extractors.TermFlow` writes them, and six names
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

Host code holds an object as the name it always had, as it holds a module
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
are taken, and reads only the four an extractor writes, strictly: the name
is taken apart at the instruction (`Argus.InstrId.parse/1`, the shortest
beginning of the name that is one, since a path's steps may name other
terms), its parts must spell the name back, and text that is none of the
four fails the producer's step by name. The rules' six are never read from
text: an instruction's ID may hold a space (a function's name may), so
`built <call> <term>` has no one reading. Whoever hands such an object
(a test that stands in for the stage, a tool) hands the value, `{:kept,
call}`. `Argus.Values.spelling/2` writes all ten, the rules' own as the
rules glued them, where rows are read back (`Argus.Values.decode/2`,
`Argus.Facts.decode/2`, a solve's answer and a stage's published relations
through `Argus.FlowLog.Values.decode/2`). So a finding builder, a notice
that names the stage's hub objects, `mix argus.debug` and the tools that
compare rows see the names they saw, a source read back holds the name
(`{:term, "Demo:run/1#3"}`), and no renaming is needed to compare a
directory written before with one written after.

Two constructors hold an object, so the type limits its values (`H1116`,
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
rows (`Argus.Values.encode/3`). Everything past that point holds text: a module's
pack, a fact file, an engine's input. A term that is no value of its column's type
fails the producer's step by name, as any malformed row does.

The ids are computed without Herbrand's code, because extraction is versioned by
the code it reaches (`Herbrand.BoundaryTest`); a property holds them to
`Herbrand.Values.encode/2`.

Which producers' rows are read against the declared types is said, not found out
row by row: a run's `values:` (`Argus.Pipeline`), which the graph names for each
producer that writes a valued column (`producer_code`) and a whole direct run
defaults when the schema declares a type; without it, only an extractor that
declares types of its own. A producer outside that set that hands a tuple fails
its step, as any row that holds a non-string does. The reason is cost: a recorded
read of the schema's types for every producer of every function was 1.1% of a
cold extraction of Ash (`gate/m19-names-steps.md`, 12.8) while nothing held a
value.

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

A stage's solve fails on a collision like any solve, so a reader never reads rows
of one. A program lowered with another salt or width than a stage it reads, or
that declares a constructor otherwise, fails by name (`{:value_ids, ...}`,
`{:value_declared, type, stage}`).

A caller reads a solve of such a program as the program was written
(`Argus.analyze/3`, the `findings` query, `Argus.FlowLog.run/3`): a column of a
union type holds the value, and the relations the lowering added are not
answered.

## Who answers for two values under one id

A program can be lowered to look for a collision itself or to take the values
it is given as checked (`given: :checked`, `Herbrand.Pass.Constructors`). The
shipped programs are lowered checked (`Argus.Rules.tree/1`): each then reads a
constructor's given rows only where it needs the rows, and one that only passes
a source from an input to an output reads none. What such a program does not
look for, the host has answered before it solves:

| Rows | Who holds them to one row for each id |
|---|---|
| The facts' given relations, on the graph | The query `values_checked({program, type})`, once for a session: every solve of a program whose plan lists the type (`t:Argus.FlowLog.Values.plan/0`'s `checked`) demands it before it reads a row, whether or not it reads a given relation. |
| Values a stage builds | The stage's own solve: it holds what it builds apart from every row of that constructor it was given, the facts' among them. |
| A term a rule writes and only compares (`source: {:param, "2"}` in a body) | The solve of the program that writes it: the term is a row of `source__param__compared`, the program reads `source__param`'s given rows, and it answers a collision where a given or built `param` shares the term's id and is another value (`docs/herbrand/semantics.md`, "Identity"). A term of a constructor with no field (`{:self}`) is the constructor's one value and needs nothing. |
| Values two stages each build | Where a program reads both stages (`Argus.Graph.Solve`): neither stage need have been given the other's, so their rows of a constructor are put together and checked there, also for a program that reads neither's. |
| A facts directory's given relations | `Argus.FlowLog.run/3`, before each solve of a checked program (`Argus.FlowLog.Values.check_dir/2`), so a directory made by hand is held to it as one argus wrote. |

Each answers `{:error, {:value_collision, type, {salt, bits}}}`, as a solve that
looked does. Two constructors of a type never share an id (an id says its
constructor), so every check is a constructor's rows at a time.

## A facts directory

`Argus.Analysis.extract_facts/3` writes the given relations of the schema's
types beside the schema's relations, after the facts' check. A stage's solve
into a directory hands the rows of the values it publishes on with them: each
constructor's rows it wrote are put with the given rows the directory holds
(`Argus.FlowLog.Values.hand_on/3`), from the graph (`Argus.Run`) and where a
stage is derived over the directory itself (`Argus.Analysis.derive_points_to/2`
and its siblings). So a program or a reader over the directory finds a row for
every id a relation of it holds: the points-to stage builds sources no fact
gives, and `var_process` may hold one.

## A session's own producers and stages

The shipped stages are a constant of the compiled rules, and one type and one
producer are all that ship. So that the routing above is exercised beyond them
(a value handed from one stage to the next, two stages that each build one, a
collision forced at a width of one bit), a session can be extended
(`Argus.Graph.extend/2`, `Argus.Graph.Extension`):

- `producers:` are extractors run over every module beside argus's own; the
  relations they declare are relations a program may read;
- `stages:` are programs solved as stages, in the order given, each over the facts
  and what the stages before it publish (its outputs written to a `.facts` file).

The producers are also an option of `Argus.analyze/3` and
`Argus.Analysis.extract_facts/3` (`extractors:`, with the rule module that reads
their relations: `Argus.Analysis`, "With an extractor and options of its own"). The
stages are the graph's interface alone: the tests of this machinery set them, and a
frontend with staged programs of its own could.

## Comparing rows that hold values

An id says nothing to a reader and is another number under another salt, so the
tools that compare rows compare the values, spelled as text by a *renaming*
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

## Ids, the salt and a collision

A program lowered for FlowLog holds a value as a 64-bit id, the hash of the value's
type, constructor and contents (`Herbrand.Values`). Whoever writes a value for such
a program computes the same hash: a rule that builds it, a producer that hands it
(`Argus.Values.encode/3`), a stage whose output another program reads. So ids are
comparable only between parties that hash alike, and how they hash is two numbers
(`t:Argus.Values.ids/0`): a salt hashed before the contents (0 leaves it out) and
how many low bits of the hash are kept (64, all of them; fewer only to force a
collision in a test).

Each party gets them from one place:

| Party | Where its salt and width come from |
|---|---|
| A shipped program | `Argus.Rules.tree/1`'s `values:`, when the tree is written. The shipped tree is written with none: salt 0, 64 bits, its given values taken as checked. |
| A rule module run as a custom program (`{:rules, module}`) | The same: salt 0, 64 bits, checked (`Argus.Analysis.Catalog.written/1`). |
| A caller's program | `Argus.FlowLog.write/3`'s `values:`. They are kept in the program's sidecar (`Argus.FlowLog.Values`). |
| The facts of a session | The `value_ids` input (`Argus.Graph.set_value_ids/2`), unset for salt 0 at 64 bits. Every producer that hands a value writes its ids so, and its rows are kept under a key that names them. |
| The facts of a direct extraction | `Argus.Pipeline.run/3`'s and `extract/2`'s `values:`. |

**Two values may share an id.** A solve that holds both says so in its
`herbrand__collision` output, and then no row of it means anything. The query graph
reads that output before any other: the solve fails with `{:error,
{:value_collision, type, {salt, bits}}}`, it is not kept, and every program that
reads it fails with it. At 64 bits and the hundreds of thousands of values a large
project gives, the birthday bound puts the chance of one at about one in 10^8 for
each type and run.

**A mismatch is an error too, by name.** A program that reads the facts' values and
was lowered otherwise than `value_ids` fails with `{:value_ids, {salt, bits},
{:facts, {salt, bits}}}`; one that reads a stage lowered otherwise, with the stage
in the place of `:facts`. Without that check the reader would find no row for any
id it reads and answer an empty relation.

**Nothing lowers again on its own.** The remedy for a collision is another salt for
every party at once, and argus does not apply it by itself. What it would take:

1. *A tree for the salt, at run time.* The shipped tree is a constant of the
   compiled application (`Argus.Dl`), written with salt 0. Another salt is another
   tree, written by `Argus.Rules.tree(values: [salt: n])` into a directory of its
   own, and `Argus.Graph.Programs.rules_path/1` would name a program's file by the
   session's salt. Writing a tree links every program with Herbrand, which no query
   of the graph may reach (`Herbrand.BoundaryTest`), so it is a frontend's step,
   between two runs of the graph, not a query.
2. *The salt in the tree's identity.* `dl_tree` is keyed by directory, so a tree per
   salt is already another input; the engines and prebuilt bundles are per program
   digest and follow.
3. *The retry.* A frontend that gets `{:value_collision, _, {salt, bits}}` from a
   shipped program sets `value_ids` to `{salt + 1, bits}`, writes that tree and runs
   again. The facts' ids move with `value_ids` (the producers that hand values run
   again; no other producer does), and every solve that reads a value runs again.
4. *A caller's file cannot be retried by argus.* A program handed as a file
   (`{:custom, path}`) was lowered by its author; its collision stays the error,
   naming the salt to lower it with next. A rule module (`{:rules, module}`)
   is lowered by argus, at salt 0 today.

It is not built: a retry is a frontend's loop over the whole run, and at 64
bits nothing has needed one. What is built is what soundness needs (a collided
solve is never read, a mismatched one never run, a checked program never solved
over unchecked values) and the input that a retry would move.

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
  (`{:valued_relation, relation, path}`, `Argus.Analysis.valued?/1`).

## Showing and reading rows

| Reader | What it does with a column that holds a value |
|---|---|
| `Argus.Facts.decode/2` | The value, for a fact relation and for a stage's (`Argus.Staged.columns/1` answers `{:value, type}`), from the given rows in the map it is handed. |
| `Argus.Values.decode/2` | The value in place, in positional rows. |
| `mix argus.debug`, the explorer (`Argus.Debug.rows!/3`) | The constructor's term (`param("0")`), read from the given relations among a run's facts and the constructors' rows the run's solve wrote; a bundle records which columns of the program's relations hold one. |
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
  are one row there, as they were.
- **A relation the values stage publishes holds none.** One shipped stage hands
  a value on, so the check of two stages' rows runs only for a session's own.
- **A reached bound is named by the lowering's relation.** A solve that holds
  more objects than the type's limit answers `{:limitsize, "object__ids", rows,
  limit}`, the relation the lowering counts in, not the type; the points-to
  stage takes it as its budget outgrown.
- **Lists and records in a fact relation's type** cannot be declared: a type of
  the schema is a union of scalars and values.
