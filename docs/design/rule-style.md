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

```prolog
// Another process can remove the row between the presence check and a use
// that raises when the row is absent.
missing_row_race(func, check, use, remove, row) :-
  checks_row_exists(check),
  decides(func, check, use, row),
  fails_if_row_missing(use, func),
  on_shared_table(use),
  removes_row(remove, row),
  runs_in_another_process(remove, func).
```

Each line contributes one part of the argument. If a detection rule needs many
extractor details or unrelated conditions, give those concepts supporting relations.
Do not add an abstraction solely to meet a line-count target.

## The dialect

The rules are written in [FlowLog](https://github.com/flowlog-rs/flowlog)'s
dialect of Soufflé's language: declarations, components, `.include` and the
usual operators and functors, with these differences.

- An input's declaration ends in `mutable` (`.decl edge(a: symbol, b: symbol)
  mutable`), so that an engine kept between solves can retract its rows as well
  as add them. `mix argus.gen.dl` writes the
  schema's declarations this way.
- A file is included only by `.include "path"`, relative to the including
  file. There is no C preprocessor: `#` opens a line comment, as `//` does, so
  a `#include` includes nothing.
- There are no ADTs, records, `inline` relations or subsumption. A tagged value
  is a tuple whose first field is the tag, such as `("top", field)`.
- A relation that keeps only its best row per group declares that column a
  lattice: `.decl calls(root: symbol, func: symbol, depth: min<number>)` holds
  the least `depth` for each `root` and `func` (`max<number>` the greatest),
  and its rules derive candidates, `calls(r, h, d + 1) :- calls(r, g, d), ...`.
  A lattice may be recursive. A relation has at most one lattice column, a
  number or a `symbol`; a `symbol` lattice keeps the least (or greatest)
  string by its text.
- An aggregate is an expression in a rule's body: `n = count : { a(x, y), b(y) }`,
  `s = sum w : e(x, w)`, or `min`, `max` and `mean` over a target. A lone atom
  drops the braces, and the braces hold positive atoms and comparisons only.
  A variable bound outside the braces groups the aggregate; the others range
  inside it. It counts the distinct bindings of the variables the braces name,
  not their rows: `count : r(x, _)` is one for each `x`, unlike Soufflé.
  `count` and `sum` answer 0 for a group with no match, so
  `hub_spread(x, n) :- object(x), n = count : holder(f, x).` gives every object
  a row. An aggregate cannot read a relation of its own recursion.
- `count`, `sum`, `min`, `max` and `mean` are keywords: no relation, column or
  variable takes those names.
- An atom's arguments are variables, constants or `_`. Bind an expression first,
  as in `next = n + 1, reaches(next)`.
- Integer `/` and `%`, `to_number` and `substr` are partial: a binding that
  applies one outside its domain derives no row, wherever the expression sits
  in the rule, where Soufflé would abort, answer 0 or warn. A divisor is not 0;
  `to_number(s)` reads `s` only as Rust parses an `i32` (an optional sign and
  digits, nothing around them); `substr(s, start, len)` takes a `start` from 0
  to the length of `s` and a `len` that is not negative, and a `len` past the
  end takes the rest. A negated comparison is no exception: `a % b != 0` holds
  for no row whose `b` is 0.
- A negated atom's variables are bound by the rule's positive atoms, not taken
  apart from a tuple. When a negation needs part of a value, give that part a
  relation of its own and negate that.
- A rule needs at least one positive atom; restate a body made only of
  negations or constraints with the atom that ranges over its variables.
- There is no `.plan`: an engine plans its own joins. `.limitsize R(n=N)`
  stops a solve as `R` grows past `N` rows, and the solve fails as
  `{:limitsize, relation, rows, limit}`. Every engine, generic or compiled,
  counts `R`'s rows as it derives them, so a fixpoint past the budget stops
  as it grows rather than once it is done.

`mix argus.flowlog solve PROGRAM FACTS_DIR` runs a program over a directory of
`<relation>.facts` files and reports a compile error with the rule it is in. With
`--profile` it also prints the arrangements holding the most updates, each
named by its rule expression: a join holding millions of updates is the rule
to restate, for instance by negating before a join that brings in columns the
negation does not read.

A restatement must find the same rows. `mix argus.flowlog facts tmp/ash --checkout
ash-09f4259` extracts a corpus project's facts once, with every stage's outputs;
`mix argus.flowlog bench tmp/ash --save tmp/before.json` measures each program
over them, and after the change `--against tmp/before.json` prints the change in
time from scratch, in one-row edits and in the engine's peak and kept memory,
and names each output whose rows moved.

## Values across functions

A rule asking which literal a parameter holds reads the values stage
(`clientlib/staged_values.dl`): `param_value` for what it may hold from any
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
identity as `check_then_act.dl`'s `lift` renames it call by call inside a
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
refresh its generated declarations so the source and generated comments agree.
