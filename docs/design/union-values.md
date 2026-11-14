# Union values in the host

How a value of a union type travels through argus: from the producer that hands
it, through fact files and the stage graph, to the rows a caller reads. The rules'
side (what a union type is, how a rule spells and matches a value, what a lowered
program looks like) is Herbrand's, in [`docs/herbrand/semantics.md`](../herbrand/semantics.md).

Nothing argus ships holds a value yet: no relation of `Argus.Schema` has a column of
a union type and no shipped program declares one. This is the machinery the first
such column lands on.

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
column by the type's name. A program of a caller's own declares the same type
itself; a value's id is computed from the type's and the constructor's names, so
two declarations under one name must agree, and `Argus.Values.declared/1` refuses
two that do not.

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

A stage's solve fails on a collision like any solve, so a reader never reads rows
of one. A program lowered with another salt or width than a stage it reads, or
that declares a constructor otherwise, fails by name (`{:value_ids, ...}`,
`{:value_declared, type, stage}`).

Over a facts directory there is no graph to route anything: a chain of programs
puts each solve's constructor rows with the given rows the directory holds
(`Argus.FlowLog.Values.hand_on/3`).

A caller reads a solve of such a program as the program was written
(`Argus.analyze/3`, the `findings` query, `Argus.FlowLog.run/3`): a column of a
union type holds the value, and the relations the lowering added are not answered.

## A session's own producers and stages

Nothing argus ships hands a value or publishes one, and the stages are a constant
of the compiled rules. So that the routing above runs on the graph's own code, a
session can be extended (`Argus.Graph.extend/2`, `Argus.Graph.Extension`):

- `producers:` are extractors run over every module beside argus's own; the
  relations they declare are relations a program may read;
- `stages:` are programs solved as stages, in the order given, each over the facts
  and what the stages before it publish (its outputs written to a `.facts` file).

It is the graph's interface, not an option of `Argus.analyze/3`: the tests of this
machinery set it, and a frontend with rules and extractors of its own could.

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
| A shipped program | `Argus.Rules.tree/1`'s `values:`, when the tree is written. The shipped tree is written with none: salt 0, 64 bits. |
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
4. *A caller's program cannot be retried by argus.* It is text, lowered by its
   author; its collision stays the error, naming the salt to lower it with next.

It is not built because nothing can exercise it yet: step 1 needs a shipped program
that holds a value, and the programs the tests bring are a caller's (step 4). What
is built is what soundness needs (a collided solve is never read, a mismatched one
never run) and the input that a retry would move.

## What the first shipped value still needs

Each of these can be reached only from something argus ships, so none is exercised
and all but the first are not built; the step that types the first column of
`Argus.Schema` adds them.

- **The base producer's rows hold a value.** `:base` (the emitter and its
  derivations) writes rows of the schema's relations only, and no test can declare
  one. Its rows pass through the same `Argus.Values.encode/3` as an extractor's,
  and its key names `value_ids` as theirs do, but only the path with no type runs
  today: the first valued column the emitter writes is the first time the base's
  rows are encoded.
- **A facts directory's stages.** `Argus.Analysis.extract_facts/3` writes a file
  for each relation of `Argus.Schema.names/0` and links each shipped stage's
  published relations. It writes no given relation, and hands no stage's
  constructor rows on: `Argus.Run`'s `materialize` and
  `Argus.Analysis.Extraction`'s `publish` are where
  `Argus.FlowLog.Values.hand_on/3` goes, and the given relations of the schema's
  types (`Argus.Values.given/1`) are the files to add.
- **A published relation's columns.** `Argus.Staged.columns/1` names a column of
  a union type by the type's name alone, which `Argus.Facts.decode/1` does not
  decode; it is to answer `{:value, type}`, and the facts diff is to read a
  stage's valued relations as it reads the facts'.
- **Tools that show facts.** `mix argus.debug` and the explorer's bundle show the
  id.
