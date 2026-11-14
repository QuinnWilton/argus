# Union values in the host

How a value of a union type travels through argus: from the producer that hands
it, through fact files and the stage graph, to the rows a caller reads. The rules'
side (what a union type is, how a rule spells and matches a value, what a lowered
program looks like) is Herbrand's, in [`docs/herbrand/semantics.md`](../herbrand/semantics.md).

Nothing argus ships holds a value yet: no relation of `Argus.Schema` has a column of
a union type and no shipped program declares one. This is the machinery the first
such column lands on.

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
project gives, the chance of one is about one in 10^8 for each type and run.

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
