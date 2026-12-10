# Changelog

Notable changes and upgrade notes for Argus. Entries describe the release in
which a change appeared; older names and APIs may have changed since then.

## Unreleased

## 0.28.0 — 2026-12-10

A design review, beside the analyses: code a project carries and no
longer needs, parameters nothing varies or reads, options and
configuration nothing reads or gives, servers that hold nothing, and
docs that name what is gone. Its findings are leads, never defects, and
the compiler's default analyses report the kinds that were found to
state nothing untrue ([reviewing a project's
design](docs/guides/design-review.md)).

Two analyses run where named: `performance`, for lists a loop appends
to or reads by position and receive loops that grow the stack, and
`options`, for a keyword option a call writes that nothing reads.

### Upgrading

A project that only runs argus changes nothing but the first two
items. The rest is for code that brings extractors or analyses of its
own.

- A project that names no analyses, or names `:default`, now reports the
  design review's `private_candidate`, `constant_argument`,
  `unread_parameter` and `unpassed_option` findings, each `:info`. A list
  without `:default` leaves them out, and `ignore:` takes them by name.
- presubmit is an optional dependency of argus, where it was a
  development one: a project that depends on both resolves one version
  of it (`~> 0.2.0`).
- An extractor of a package's own that spells a number as text
  (`Integer.to_string(pos)`) in a column the schema or its own
  `c:Argus.Extractor.declarations/0` declares a `:number`, `:int64` or
  `:label` hands the integer instead: text there fails the extractor on
  every module. `Argus.Extractor.Resolve.timeout_ms/3` answers the
  integer (`-1` for `:infinity`, `0` where it cannot be read) where it
  answered its digits, and `Argus.Priors.rows/2` a permille as an
  integer.
- Selecting an analysis of a package's own no longer calls its
  `c:Argus.Analysis.inputs/0`: the run that loads it does.
  `Argus.Analysis.Packaged.given/1` answers the rows the spec gives.

### Added

- `mix argus.design PATH` reviews a compiled Mix or rebar3 project and
  writes a report: exports nothing uses, exports only their own module or
  only tests use, parameters every call gives one constant, parameters a
  function only hands on that nothing down the line reads, options a
  function reads that no call gives, configuration keys no code reads
  (`Argus.Design.Config`), GenServers whose process holds nothing, and
  docs naming functions that do not exist (`Argus.Design`).
- A ratchet: `--update-baseline` holds the findings the project has
  decided about, each with its reason, and `--check` fails on a new one.
- `Argus.Design.Presubmit`, the ratchet as a presubmit rule, where
  presubmit is a dependency of the build.
- `Argus.Design.Analysis`, the same findings from the `:argus` compiler,
  `mix argus` and the `argus` command, each `:info` and under its kind's
  name. The `:default` set brings it: exports only their own module calls
  (`private_candidate`), constant arguments (`constant_argument`),
  parameters nothing reads (`unread_parameter`) and options no call gives
  (`unpassed_option`) run wherever `:default` does, which is where no
  analyses are named; the other kinds run where named beside it. The
  build keeps what each source file said, so a compile parses only the
  files that changed.
- `c:Argus.Analysis.project_inputs/1`: an analysis of a package's own
  reads rows from the project the run analyzes, once a run, and never
  where a configuration is read.
- `design:` in the argus configuration: the baseline's path, the projects
  that use this one, and whether the project is an application or a
  library. A rebar3 project writes it in
  `rebar.config`.
- `Argus.Config.Source.mix_file/1` reads a project's `argus:` keyword from
  its `mix.exs` without running it, for a project reviewed from outside.
- A `performance` analysis, run where named: lists a loop appends to
  (`append_in_loop`), lists a loop reads by position
  (`list_indexed_in_loop`) and receive loops that grow the stack
  (`receive_loop_grows`) ([performance](docs/analyses/performance.md)).
  Its facts are `loop_append` and `loop_index`, and `fixed_list`,
  `list_from` and `fixed_answer` for a fold over a list whose length the
  code fixes (`Argus.Extractors.Performance`).
- An `options` analysis, run where named: a keyword option a call writes
  and neither the function it calls nor any it hands the list to reads
  (`unread_option`) ([options](docs/analyses/options.md)). Its facts are
  `option_read`, `option_handed`, `option_open` and `option_given`, with
  `option_shared`, `option_listed` and `option_tail` for the list a call
  writes, and `param_tested` for a parameter a pattern or guard reads
  (`Argus.Extractors.Options`).

### Changed

- An extractor hands a column the schema declares a number (`:number`,
  `:int64`, `:label`) the integer, as it hands a union's column the
  value, and the pipeline writes it in decimal where it takes the
  extractor's rows (`Argus.Values.encode/2`): the facts written hold the
  same rows, though an extractor that sorts its rows now orders a number
  by its value, not by its digits. A cell of another kind than its
  column's, text in a number's column or an integer in a column of text,
  fails that extractor on the module, as an `extraction_error` that
  names the relation, the column and the row. `Argus.Extractor` ("What a
  cell holds") says what each column holds.

## 0.27.0 — 2026-12-08

Integers of two types meet in a rule wherever no value can be lost, and
what may lose one is written as a conversion. A solve answers the
relations it is asked for beside the outputs, and a linked program has
an identity a host keys its answers by. A row an input refuses says
what is wrong with it.

### Upgrading

A project that only runs argus changes nothing but the first item. The
rest is for code that brings rules of its own or calls into
`Herbrand.*`.

- The engine toolchain is built again: the FlowLog fork argus pins
  moved, for the integer conversions. A machine without Rust takes
  this release's prebuilt bundle, as before.
- An atom of an inline relation is held to its columns' types, as any
  atom is: an inline relation read at several integer widths is
  `H0401` where it was accepted and ran on one engine at most. Name
  the value the column's type before the atom (`wide = as(x, int64)`),
  or declare a relation for each type. An equality in an inline rule
  that gives a head's variable a value its column does not hold is
  `H0414`, and a variable of a negated inline atom of tests that
  nothing binds is `H0602`.
- `Herbrand.Program.given/2` answers `{:ok, program}` or
  `{:error, {:bad_input, message}}`, where it answered the program or
  raised `ArgumentError`.
- `Herbrand.FlowLog.Prepared` holds `columns` where it held `closed`.
- `Herbrand.IR.Compare` gains `argument`, so a rule module compiled by
  an earlier build is recompiled.

### Added

- Integers of two types meet in a rule with nothing written, wherever no
  value can be lost. The operands of an arithmetic operator, the sides
  of a comparison and the values of `min` and `max` are at the
  narrowest integer type that holds every value of both (a `number` and
  an `int64` at `int64`, a `number` and a `uint32` at `int64`), and an
  integer fills a head's column of a type that holds every value of
  its own. `1000 * q * p`, with `q: number` and `p: int64`, checks as
  it is written, where it was `H0407`. Each operator meets its own two
  operands, so `1000 * q` is of `number`s and has no value where it
  leaves one: `as(q, int64)` names an integer a wider type where a rule
  wants it sooner (`1000 * as(q, int64) * p`), and changes no value.
  A range's two ends are of one type as written, and a value of another
  integer type is held to its numbers as to any number
  (`wide = range(a, b)`, `as(y, int64) = range(x, 5)`): at the type the
  two meet at.

  What may lose a value is written, as a function named for the type it
  converts to: `to_int8`, `to_int16`, `to_int32`, `to_int64`,
  `to_uint8`, `to_uint16`, `to_uint32` and `to_uint64`. Each is the same
  number at its type and has no value where the type does not hold it,
  so the rule derives no row there, as it derives none from arithmetic
  that leaves its type. `uint64` and a signed type have no type that
  holds both, and one side is converted. An atom's column still binds
  or tests a variable at the column's own type (`H0401`), a function
  takes the types it names, and an integer and a float are converted by
  `to_float` and `trunc`. `docs/herbrand/semantics.md`, "Integers" and
  "Numbers of two types".

  The checker's elaboration writes each widening out as a cast, and a
  new lowering pass, `Herbrand.Pass.Widen` (the feature `:widening`),
  writes the cast as FlowLog's conversion. FlowLog gains the eight
  conversions for it: the engine pin moves to the fork's
  `ddf015febb37353eec14e0cd35cc1f599211d36d`, so every engine is built
  again on first use.

- `Herbrand.Program.digest/1`, the identity of a linked program: one
  digest over every statement of every rule module a program links,
  which is what a host keys a kept answer by. A program module holds
  its options and nothing of its rules, so its own
  `module_info(:md5)` stands through every edit of every rule, and a
  host that solved again when that moved went on serving the answers
  of the rules before the edit. (The rules a solve reads are always
  the ones the VM holds: only the key was at fault.) The digest moves
  when a rule, a fact, a declaration, a type, a limit, a directive or
  a constant changes, one read from a module attribute among them, in
  the entry or in any module it reaches, and stands through a build
  that changes no statement: a comment, a blank line, a `@doc`.
  `Herbrand.Program`, "What a program module holds" and "A program's
  identity".

- A solve answers the relations it is asked for, and not the outputs
  alone: `relations: :all` for every relation an output depends on, or
  a list of names for those relations beside the outputs. It is for
  finding why an output holds a row or lacks one, which took an edit of
  the rules to make each relation of interest an output.

  ```elixir
  Herbrand.solve(MyApp.Rules.Reach, inputs, relations: [:frontier])
  #=> {:ok, %{"reaches" => [...], "frontier" => [...]}}
  ```

  The option is one of the check's (`Herbrand.check/2`), and so of
  `Herbrand.solve/3` and `Herbrand.FlowLog.prepare/2`, and
  `Argus.FlowLog.solve/3` passes it through. The program solved is the
  one that declares each relation asked for an output
  (`Herbrand.Elaborated.answering/2`, which an elaborated program is
  given to directly), so both engines answer the same rows, each
  relation as the written program defines it: an instance's as
  `walk.reaches`, a demanded one at the keys asked of it, one with a
  lattice column or a preference as its readers read it. An inline
  relation has no rows and cannot be asked for, and a name the program
  does not have raises `ArgumentError` with the nearest it has.

  For FlowLog the relations asked for are outputs of the text the
  engine is given, which is another text than the program's own and so
  another engine; argus runs it in the generic engine, which builds
  nothing. A relation with a boolean or a record column is refused
  there, as an output with one is, and the reference engine answers it.

  `Herbrand.Reference.solve/3` had `relations: :all`, which
  `Herbrand.solve/3` did not document; it now takes names too, and
  `:all` leaves out an inline relation that a negation or an aggregate
  reads.

- `mean(x, over: body)` in a rule module: the mean of a target over the
  matches of a body, written as `sum`, `min` and `max` are. The IR, the
  reference engine and FlowLog had the aggregate (`m = mean x : { ... }`
  in FlowLog's text), and a rule module had no word for it. It is a
  float whatever number its targets are, an `f64` or an `f32` by the
  column or the comparison it stands in, and has no value over no
  match.

- A statement's own constants read a module attribute, as a rule's and a
  fact's values do: a limit's rows (`limit reaches, @closure_rows`), an
  output's file, a rule's tier, a type's `bound:`, a list's `max:` and a
  closed type's members. A row budget several relations are held to is
  written once, beside what it protects. A limit of an attribute was
  refused as "not `@closure_rows`".

- The reference engine solves every program that checks. A `sum` of
  floats, a float `**` and a `mean` were answered `{:error,
  %Herbrand.Reference.Error{kind: :unsupported}}` by `Herbrand.solve/3`
  after `Herbrand.check/2` had accepted the program. A float `sum` is
  the float nearest the sum of its targets in the real numbers: exact,
  then rounded once, as an integer `sum` is exact and then held to its
  width, so it does not depend on the order of its matches (`0.1 + 0.2
  + 0.3` is `0.6`). A `mean` is the float nearest the exact mean, and a
  float `**` is C's `pow` with the one zero. FlowLog adds a float sum
  one target at a time in an order of its own, so the two engines agree
  on it where every partial sum is exact and are within the additions'
  rounding otherwise: `docs/herbrand/semantics.md`, "Where FlowLog
  differs", and a conformance case pins FlowLog's answer.

### Changed

- An atom of an inline relation is as strict as any other atom: each
  argument is of its column's type, and an integer of another type
  than its column's is `H0401` where the atom stands, narrower or
  wider. It was accepted, since the checker read the relation's rules
  written in and found nothing wrong with the other type there, and
  then ran on one engine at most: each inline rule is widened once, by
  its relation's columns, and a reader of another width was given
  casts that were not its own (FlowLog refused the rule written in,
  `Int32 < Int64`). An inline relation read at several widths, as a
  condition of numbers of any type, is refused by this, deliberately:
  name the value the column's type before the atom
  (`wide = as(x, int64)`), or declare a relation for each type. Any
  other fault of the atom as an atom is said the same way (a constant
  of another kind than its column's, a column too many).

  In a rule of an inline relation, an equality that holds a variable of
  the head no atom binds to a value of a type the variable's column
  does not hold is `H0414`, as that value in the head would be: where
  a reader leaves the variable to the rule, the equality gives it the
  value. `v = x`, with `v` of an `int8` column and `x` a `number`,
  checked and ran nowhere once a reader left `v`: write
  `as(v, number) = x` to compare the two, or `v = to_int8(x)` to give
  `v` the number where an `int8` holds it. One variable of the head in
  two columns of two integer types is `H0401`.

- A negated atom of an inline relation of tests reads values something
  else gave, as any negation does: a variable of it that nothing binds
  is `H0602`. It was accepted where the negation written in is an
  equality (`not apart(x, y)`, with `rule apart(u, v), do: u != v`,
  is `x = y`), which gave the variable a value: FlowLog derived a row
  for every `x`, and the reference engine refused the rule.

- A reader's `_` against a value of an inline rule's head that always
  has one, such as `as(y, int64)`, reads nothing of the value's
  variables, as a `_` against a variable does: with
  `rule cast(as(y, int64), y), do: pair(_, _)`, the reader `cast(_, _)`
  is accepted and runs on both engines. The checker accepted it and
  FlowLog ran it, and the reference engine refused it as unsafe.

- A rule of an inline relation that holds a variable of its head in
  two columns and names it in no literal holds of anything its reader
  has there, as a column the rule says nothing of does: a reader with
  `_` in one of the two and a variable nothing else binds in the other
  (`dup(x, _, z)` or `dup(x, z, _)`, with
  `rule dup(x, y, y), do: n(x)`) is accepted and runs on both engines.
  With the `_` first it was `H0602`, and with it last the checker
  accepted it, FlowLog ran it, and the reference engine refused it.

- A rule that reads an inline relation with a constant where each rule
  of the relation has another (`one(x, 0)`, with `fact one(1, 5)`)
  derives nothing, and is checked all the same, as a rule that a
  comparison of constants makes impossible is. Written in, it was no
  rule at all, and the checker read none of it: a fault of its other
  literals went unsaid, and the reference engine, which reads the rule
  as it is written, refused the program the checker accepted. Such a
  rule is now held to everything a rule is, and a variable it leaves
  with no value is `H0614`: among them a variable a reader leaves to a
  rule of the inline relation that cannot hold of the atom's constant
  (`pick(x, 2)`, with `rule pick(x, 1), do: x < 3` beside the rule
  that binds `x`). Bind the variable in the reader.

- A conversion to an integer type of a lattice value read inside the
  recursion that derives it (`to_int64(d) < n`) is a monotone read, as
  `as(d, T)` is: the conversion is the number it is given, and is
  judged over the integers as arithmetic is. It was `H0703`, and so
  was the program lowered for FlowLog from a rule that compared such a
  value with an integer of a wider type, where the lowering writes the
  conversion.

- A row that is no row of its input is refused with what is wrong with
  it, where the refusal was the row and "is not a row of" its relation.
  The message says which row, the column by its place and name, the
  value and what the column holds, and for a whole number outside its
  type the type's bounds and the type to declare:

      7917245000 is given in column 2, `milli`, of the input `yield_value`
      (row 1: ["ArtisanRecipe/x", 7917245000]), and is outside the type: a
      `number` is a whole number from -2147483648 to 2147483647. Declare
      the column `int64` to hold it, or `f64` where it need not be exact

  A row of another width, a value of another kind, a string that is no
  member of a closed type and a value inside a union's value or a list
  are said the same way. `Herbrand.solve/3` and
  `Herbrand.FlowLog.inputs/2` read the rows through one module and say
  the same of the same rows, the first fault by input's name, row and
  column. `Herbrand.FlowLog.Prepared` holds `columns` where it held
  `closed`.
- The reference engine solves a rule that reads a `mean` nothing gives
  a width (`to_string(m)`, with `m` a mean held in no float column and
  compared with none): the mean is an `f64`, as the checker and FlowLog
  have it. The solve crashed with a `FunctionClauseError`.
- `H0415` says why a `min` or a `max` over a body takes no string, and
  what keeps the least or greatest string of a group: a lattice column
  (`min(symbol)`, `max(symbol)`), which orders strings by their bytes
  on both engines, past ASCII too. FlowLog's aggregates are of numbers,
  so an aggregate of strings would have no engine; the help was
  "aggregate a number, or `count` the matches".
- `Herbrand.FlowLog.inputs/2` answers `{:error, {:bad_input, message}}`
  for a row with a boolean, in a column or in a field of a union's
  value, naming the input and the column. No file of an engine holds a
  boolean, which the check says of a program's inputs when it is asked
  for an engine; a program prepared with `interface: false` raised
  `ArgumentError` from the row's text ("true in the row ... is no
  number and no text").
- `Herbrand.Program.given/2` answers `{:ok, program}`, and
  `{:error, {:bad_input, message}}` for rows that are none of an
  input's, where it raised `ArgumentError`: as
  `Herbrand.FlowLog.inputs/2` answers, and in the words
  `Herbrand.solve/3` refuses the same rows in (the row, the column by
  its place and name, what the column holds). It had a validator and a
  wording of its own. A caller matches `{:ok, program}`. An infinity
  and the NaN, which are rows of an input and no constant a fact holds,
  are refused as rows to write into a program; they were a
  `FunctionClauseError`.
- `H0407` and `H0404` say what to write where two number types that do
  not meet are computed with or compared, by the rule's own names. An
  integer and a float: the conversion (`to_float(q)`, and `trunc(p)`
  beside a `number`; both sides beside an `f32`). A constant of the
  other kind: how it is written (`2.0`). A `uint64` and a signed
  integer: the conversion of either side, and where each has no value.
  `H0414` and `H0504` name the conversion for an integer where a
  narrower type is held (`to_int32(x)`), and `H0401` says how two
  columns of two integer types are joined. The help was "convert one
  side: `to_float(n)` or `trunc(x)`" for all of them. The
  documentation of a column's type says that `number` is 32 bits.
- An expression of the wrong type as an atom's argument is reported at
  the argument, as a constant there is: `held(id: i, pos: "a" <> i)`
  with `pos: number` is `H0402`, "a string is given where `held.pos`
  holds a `number`", where it was `H0404`, "a `number` is compared with
  a `symbol`", of a comparison its author did not write.
  `Herbrand.IR.Compare` gains `argument`, the argument as written where
  the equality is one written out, so a rule module compiled by an
  earlier build is recompiled.

## 0.26.0 — 2026-12-08

The Datalog rules are Elixir modules. Every program argus solves is
written in Herbrand, a typed Datalog library that ships inside this
package (`Herbrand.Rules`, under `lib/herbrand`): the programs are linked
and checked when argus compiles, and lowered to the FlowLog text an
engine reads. `argus_beam` ships its own copy of the `Herbrand.*`
modules, so a project depends on it or on a `herbrand` package, not
both. The package holds no `priv/dl`, and no `.dl` file for a
program of yours to include. With the types come values: a function, a
module, where a value comes from and what names a table are union values
in the rules, where each was text or a kind beside a payload, and an
engine holds one as an interned 128-bit id. A package outside argus
brings analyses of its own (`Argus.Package`, an `Argus.Analysis` module
with `rules/0`), which run, report and are configured as argus's are.
Every finding says its kind. FlowLog is the only engine, as it has been
since 0.22.

### Upgrading

A project that only runs argus (`mix argus`, the `:argus` compiler, the
`argus` escript, `rebar3_argus`) changes nothing but what "Every
upgrade" says: the configuration and the flags are as they were, the
JSON report gains `"kind"`, and what is reported moves as "Changed"
and "Fixed" say. The rest of this section is for code
that reads argus's rows or facts, brings rules or an analysis of its
own, or calls into `Argus.*`.

#### Every upgrade

- The first run extracts every module and solves every program again.
  Stores are keyed anew, so what an earlier version kept is never read;
  `argus gc` collects it.
- The engine toolchain is built again (the FlowLog fork argus pins
  moved, and the engine protocol is 3). A machine without Rust takes
  this release's prebuilt bundle, as before.
- A facts directory written by an earlier version is refused by any
  program that reads a value from it: `{:error, {:facts_format, dir,
  found}}`, described as "Extract the facts again". Whatever writes a
  facts directory now writes `facts.format` beside the relations
  (`Argus.Facts.Format`); a directory made by hand with ids from
  `Argus.Values.encode/2` is marked with `Argus.Facts.Format.mark/1`.
- An analysis that degraded (a solve that failed or ran out of time) or
  whose finding builder raised on a row is an error wherever argus
  runs, where only the escript said so. Its notice is of error
  severity; `mix argus` exits with status 3, as the escript does, where
  it exited 0; and the `:argus` compiler fails the build, where it
  passed with a warning. A build that must pass while an analysis
  cannot run leaves that analysis out of its configuration.
- A machine that has no engine is not an analysis that degraded, and
  does not fail a build. No Rust where there is no prebuilt engine, a
  build of the toolchain that failed (a FlowLog that cannot be fetched,
  no C compiler) or a download that did: the `:argus` compiler reports
  one warning (`:engine_unavailable`, which was an info and covered a
  missing Rust alone) and `mix compile`, `mix test` and `mix run` go on,
  whatever `fail_on:` is; `engine: :require` makes it an error. A
  failed build used to degrade every analysis, which failed the build
  of every project that lists the compiler. `mix argus` and the escript
  report it once and exit with status 3 (`mix argus` raised, status 1).
  The message carries Cargo's `Caused by:` chain, where it had only the
  first line of the error, once for each analysis. A build of the
  toolchain that failed is not tried again for an hour (`mix
  argus.flowlog build` tries at once), as a download is not.
  `Argus.Driver.Result`'s notice is `{:engine_unavailable, reason}`,
  and `engine_unavailable/1` lists what had no engine;
  `Argus.FlowLog.available?/0` builds the toolchain where it is
  missing, where with Rust installed it answered `true` without trying.
- A report that follows an analysis that did not report says so in its
  last line (`0 findings, incomplete: ...`), and so does one whose
  analyses ran without some module's facts. A run asked for the
  findings (`mix argus`, the escript) ends with status 3 when a step of
  extraction failed on a module, where it printed the warning and
  exited 0: it gave fewer findings than there are. The compiler's
  diagnostic for it stays a warning, which fails no build.
- `fail_on:` written in a configuration gates every run, where only
  the `:argus` compiler read it: `mix argus`, the escript and `rebar3
  argus` exit with status 1 on a finding at that severity or above,
  and `--fail-on` says otherwise for one run. A `rebar.config` or an
  `argus.config` that named it was validated and then ignored. A
  configuration that does not write the key gates nothing there, as
  before: the compiler's default (`:error`) is the compiler's.
  `engine:` stays the compiler's alone, and its documentation says so.
- `mix argus` ends with the escript's exit statuses: 2 for a command
  line or a configuration that is wrong (it raised, status 1, and a
  configuration error came with a stack trace), 3 for a run that could
  not report. A misspelt option is answered with the one it resembles.
- No run collects the store, where each collected it once a day: run
  `mix argus.gc` or `argus gc` from whatever cleans the machine up, or
  the store only grows. What a run writes while it works is under
  `ARGUS_HOME` and no longer in the system's temporary directory.
  "Where argus keeps things, and collecting them", below, has both.
- Two findings are worded or graded anew, for whatever keeps a baseline
  by title or severity: `unsafe_input`'s "Request starts children under
  a supervisor with no child limit" (a new title, and a warning where
  it was an error), and `mailbox`'s "A {:call, from} clause never
  replies" where the clause tests nothing (placed at that clause, with
  its head in the text). "Fixed" has each.

#### A Datalog program of your own

argus ships no `.dl` library. A program that included argus's files is
written as a rule module that includes argus's rule modules, and is
named to argus by its module:

```
// before (0.25): rules/wide.dl
.include "<priv/dl>/clientlib/imports.dl"
.decl wide_function(func: symbol)
.output wide_function
wide_function(f) :- function_def(f, _, _, arity, _), arity > 6.
```

```elixir
# before
Argus.analyze(modules, {:custom, "rules/wide.dl"})

# after
defmodule MyApp.Rules.Wide do
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports

  relation wide_function(func: func_id)
  output wide_function

  rule wide_function(f) do
    function_def(func: f, arity: arity)
    arity > 6
  end
end

Argus.analyze(modules, {:rules, MyApp.Rules.Wide})
```

- `{:rules, module}` stands wherever `{:custom, path}` did:
  `Argus.analyze/3`, `Argus.FactsDir.run_rules/3`, `extract/3`,
  `input_relations/2`, `Argus.Debug.capture!/4` and `mix argus.debug
  capture MyApp.Rules.Wide DIR`.
- `{:custom, path}` is gone, and nothing takes its place: a rule module
  is the one way to give argus rules, and FlowLog text is the engine's
  format, written from one. `Argus.analyze/3` and `Argus.FactsDir`'s
  `extract/3`, `run_rules/3` and `input_relations/2` raise
  `ArgumentError` for a program's file (`{:dl, path}`), and
  `Argus.run_analyses/2` answers `{:error, {:unknown_analysis, {:dl,
  path}}}` for one in `analyses:`. A
  debug bundle alone still takes text (`mix argus.debug capture
  path/to/program.dl DIR`, `Argus.Debug.capture!/4` with `{:dl, path}`),
  because a bundle holds its programs as text to be edited: such text
  includes nothing, declares every relation it reads, and is refused
  any relation with a function's column or another union value's
  (`{:error, {:valued_relation, relation, path}}`), which is most of the
  facts.
- A relation the program reads that nothing gives it is
  `Argus.MissingRelationError`, where the query graph used to hand it an
  empty relation. `line_info` is one: no solve on the graph is handed
  it. Place findings with `Argus.locate/3` instead.
- The rules' vocabulary changed with the types: see "Rules that read
  argus's relations" below.
- Format rule modules with `import_deps: [:argus_beam]` in
  `.formatter.exs`, and check them on every compile with `compilers:
  Mix.compilers() ++ [:herbrand]` and a `use Herbrand.Program, entry:
  MyApp.Rules.Wide` module.
- `ord(s)` is no function of the rule language (`H0412`). Its value was
  an engine's own numbering of its strings, which no program can rest
  on; compare the strings themselves.

#### An analysis module of your own

`rules_file/0` named a file of argus's tree, and is gone. Every
analysis names its rule module with `rules/0`, argus's own among them,
and the callback is required:

```elixir
# before
def rules_file, do: "wide.dl"

# after
def rules, do: MyApp.Rules.Wide
```

Such a module no longer needs `Argus.analyze/3`, `Argus.Findings.build/2`
and a placing of its own: name it in `analyses:` and it runs as a
built-in does ("Added", below). `finding/2` and `evidence/2` are handed
values in the columns listed next.

`finding/2` answers a finding for every row it is given: the finding
itself, reported under the module's `name/0`, or `{name, finding}` in a
module that declares several names with the new optional `analyses/1`.
Any other answer is a fault of that row, which is then reported with
its raw columns, and the run says so. A module that answered `nil` for
a row to report nothing took the whole analysis down in 0.25; a row
that is no finding is one the rules do not write to an output relation.

#### Rows: `Argus.analyze/3`, `finding/2`, `Argus.Graph.Relations.rows/3`

A row was a list of strings. A column is now spelled by its type, one
way wherever argus hands a row out or takes one in (`Argus.analyze/3`,
`Argus.FactsDir.run_rules/3`, the row `finding/2`, `evidence/2` and
`kind/2` are handed, `Argus.facts/3`, and the rows `inputs:` gives a
program): a number is an integer, at the top of a row as inside a
value, a float is a float where it was the engine's digits as text
(`:nan`, `:infinity` and `:neg_infinity` where a rule computed what is
no number; a large or a small float given through `inputs:` no longer
fails the program with a syntax error), and a column
of a union type holds the value, a tuple that
starts with the constructor's name. A function, a module, what a
process runs and a points-to object are still the text they were
(`"Mod:name/arity"`, `"Mod"`, `"dynamic"`), and so is every column of
text. `Argus.Analysis`, "What a row holds", has the table.

```elixir
# before: a number was its digits
def finding(:sync_call_fan_in, [target, count, _waits]),
  do: fan_in(target, String.to_integer(count))

# after
def finding(:sync_call_fan_in, [target, count, _waits]), do: fan_in(target, count)
```

A clause that matched a number's digits (`[_, "0"]`) matches the
integer (`[_, 0]`), and a row interpolated into prose reads as it did.

| Type | A row holds | Was |
|---|---|---|
| `where` | `{:at, id}`, `{:nowhere}`, `{:somewhere}` | the ID, `""`, `"dynamic"` |
| `span_end` | `{:ends_at, id}`, `{:unended}`, `{:wrapper, func}` | the ID, `""`, a function's ID |
| `func_or_none` | `{:function, id}`, `{:none}` | the ID, `""` |
| `source` | `{:param, 0}`, `{:result, id}`, `{:self}`, ... | two columns, `var_kind` and `var` |
| `origin` | `{:param, 0}`, `{:call, func}`, `{:site, id}` | two columns, `kind` and `source` |
| `ident` | `{:literal, ":cache"}`, `{:param, 0}`, `{:field, key}`, ... | two columns, a source word and a value |
| `table_ident` | `{:named, name}`, `{:new, id}`, `{:handed_in, pos, func}`, ... | a kind and a glued text |
| `table_shown` | `{:by_name, name}`, `{:under_field, field}`, `{:in_param, pos}`, `{:an_argument}` | `"field F"`, `"param N"`, `"an argument"` |

The built-in analyses' outputs that changed:

- a `where`, in the `site`, `call`, `start` and `*_site` columns of
  `blocking` (`call_chain`, `unbounded_wait`, `call_cycle`,
  `call_cycle_path`), `coupling` (`sibling_dependency`,
  `dual_restart_authority`), `failure` (`exit_target_owner`), `mailbox`
  (`reply_defect`), `shutdown` (`teardown_touches_sibling`,
  `foreign_dynamic_children`, `foreign_children_starter`,
  `permanent_child_stops_normally`, `terminate_path`), `startup`
  (`blocks_on_peer`, `deferral_defect`, `unbounded_effect_in_init`,
  `init_lock_path`, `init_reaches_receive`, `post_start_initialization`)
  and `structure` (`consumer_supervisor_permanent_child`);
- a `span_end`, in `unhandled_failure.span_end`, `handling_site.guard_end`
  (`failure`) and `partial_noproc_catch.guard_end` (`blocking`);
- a `func_or_none`, in `orphan_process.callback` (`failure`) and
  `own_spec_registered_as_worker.via` (`structure`);
- in `races`, `registry_race` holds one `key` (an `ident`) where
  `key_source` and `key` stood, `ets_publish_order.published_in` and
  `completed_in` and `ets_missing_row.table` are `table_ident`s, and
  `ets_check_then_act.name` and `ets_broad_delete.name` are
  `table_shown`s.

```elixir
# before: the column was "" where there is no instruction
anchor =
  if site == "", do: Findings.at_func(func), else: Findings.at_instr(site)

# after
anchor =
  case site do
    {:at, id} -> Findings.at_instr(id)
    {:nowhere} -> Findings.at_func(func)
    {:somewhere} -> Findings.at_func(func)
  end
```

`Argus.Findings.at_site/2` and `at_site_in_func/3` take a `where` beside
the text they took; `at_where/1` and `at_end/1` anchor a `where` and a
`span_end`.

The number columns of the built-in analyses' outputs, each an integer
now: `permille` wherever a relation has one (`tooling` in every
analysis among them), `call_chain.depth`, `caller_ms` and
`downstream_ms` and `sync_call_fan_in.count` (`blocking`),
`rest_for_one_orphaned_children.owner_pos` and `holder_pos`
(`coupling`), `inconsistent_handling.agree` and `deviate` (`failure`)
and `supervisor_registered_as_worker.position` (`structure`).

`Argus.Graph.Relations.rows/3` answers a program's facts the same way,
and the new `Argus.facts/3` answers them in one call, with no session to
assemble. The facts' own text, ids and all, is the new
`Argus.Graph.Relations.raw_rows/3`.

#### Fact files, raw fact maps and `Argus.Facts.decode/2`

- **A fact file holds ids.** A function's column, and every column of
  a union type, holds the value's id, a 128-bit number in decimal. The
  values are in the given relations beside it, one for each constructor
  (`func_id__mfa__given`: id, module, name, arity;
  `where__at__given`; `source__param__given`; ...). Do not read a
  `.facts` file by hand: decode it, or use `mix argus.debug rows`.

  ```elixir
  # before: a row of text from the file
  ["Demo:run/1#3", "Demo:run/1", "Enum", "map", "2"]

  # after
  {:ok, raw} = Argus.Pipeline.extract(beams)
  typed = Argus.Facts.decode(raw)
  hd(typed.remote_call).caller
  #=> "Demo:run/1"
  ```

- **Decode, then cut; or cut with `Argus.Facts.project/3`.** A raw map
  cut down with `Map.take/2` has lost the given relations, and
  `Argus.Facts.decode/2` raises, naming the relation it lacks.

  ```elixir
  # before
  raw |> Map.take(relations) |> Argus.Facts.decode()

  # after
  raw |> Argus.Facts.project(relations) |> Argus.Facts.decode()
  # or: raw |> Argus.Facts.decode() |> Map.take(relations)
  ```

- **More decoded columns are `%Argus.InstrId{}`.** Every fact column
  that always holds an instruction's ID is typed `:instr_id` in
  `Argus.Schema`, where many were `:symbol`, so `Argus.Facts.decode/2`
  and `Argus.Pipeline.extract(paths, format: :typed)` give the struct
  there (`def_use.def_id`, `def_use.use_id`), not a string. Columns that
  always hold a function are `:func_id` and still decode to the ID's
  text; a module's name is `:module_name`.
- **Fact relations reshaped.** Each pair of a kind and a payload is one
  column, and a decoded fact holds the value as a row does (above):
  - `source` for `var_kind` and `var` in `call_arg_var`, `return_var`,
    `field_store`, `field_load`, `term_update_base`, `table_use`,
    `dictionary_put`, `unmodeled_use`, `task_operation_var` and the
    `process_*_var` relations;
  - `origin` for `kind` and `source` in the dependence relations
    (`site_depends`, `call_decided`, `call_arg_depends`,
    `returns_depends`, `returns_reads`, `site_reads`, `sink_reads`,
    `call_arg_reads`, `field_decides`, `field_compared`,
    `effect_decided`). The column is named `origin`, and
    `field_compared` holds a second one, `other`, where `other_kind` and
    `other_source` stood;
  - `ident` for a key, a table or a name, in one column where a source
    word and a value stood. A reader of a decoded fact by key, and a
    rule that names the argument, names the column that is left:

    | Relation | Was | Is |
    |---|---|---|
    | `ets_key` | `source`, `key` | `key` |
    | `ets_key_element` | `source`, `value` | `element` |
    | `ets_value` | `source`, `value` | `value` |
    | `ets_call_arg` | `source`, `value` | `value`; its `pos` is a number, where it was text |
    | `ets_table_path` | `source`, `root` | `root` |
    | `creating_operation`, `name_lookup`, `name_release` | `source`, `key` | `key` |
    | `mnesia_operation` | `table_source`, `table`, `key_source`, `key` | `table`, `key` |
    | `shared_store_operation`, `shared_store_lock` | `store_source`, `store`, `key_source`, `key` | `store`, `key` |
    | `shared_store_argument` | `source`, `value` | `value` |
    | `timer_cancel` | `source`, `key`, `param` | `ref`: the three columns are one |

    The new fact `arg_tuple` holds one in `value`;
  - `where` in `supervisor_site.site`; `span_end` in
    `bare_rescue.guard_end`, `try_call.guard_end` and
    `catch_class.span_end`; `func_or_none` in
    `shared_store_argument.transform`;
    `acts_through` (`{:callee, func}`, `{:own_code}`, `{:dynamic}`) in
    `raise_source.via` and `statem_returns_call.callee`.

  A module that may be `"dynamic"` or `"via:Name"` (`spawn_call.mod`,
  the `supervisor` columns), what a started process runs
  (`process_start.runs`) and a points-to object are values in the file
  and the text they were once decoded.
- **`branch`** has two columns, `id` and `fail`; `reserved` is gone.
  **`literal_value`** spells the empty list `[]`, where it was `nil`.
  **`dynamic_call`** holds `call_fun` and `apply` alone; the
  `dot_dispatch` rows are the arguments stage's `dispatch_call`.
  **`etf_decode_site`** has a fourth column, `bytes`: the argument that
  holds the bytes decoded.
- **Columns that hold one of a few words say which.** Such a column is
  declared `{:one_of, type}` (`Argus.Schema.closed/0`), and an extractor
  of yours that hands another word there fails where the fact is handed,
  naming the relation, the column and the word.

#### Fact relations that are now a stage's

What a call is, by the name of what it calls, is no longer an
extractor's verdict: the extractors write what each call is handed
(`Argus.Extractors.Arguments`), and a new stage, the arguments stage,
derives the rest from tables of facts. These relations keep their names
and are outputs of that stage, not facts. Their columns are as they
were but where "Rules that read argus's relations" below lists a
relation (`sync_call_site`, `sync_call_timeout`, `rpc_call`,
`rpc_target`, `socket_wait`, `socket_active`, `unknown_call` and
`exit_call` among them): `sync_call`,
`sync_call_site`, `sync_call_timeout`, `async_cast`, `async_cast_site`,
`supervisor_call`, `call_arg`, `call_arg_forward`, `call_arg_field`,
`call_arg_element`, `call_arg_tuple`, `infinity_arg`, `mfa_arg`,
`unsafe_atom_creation`, `unsafe_deserialization`,
`unsafe_decompression`, `code_execution`, `rpc_call`, `rpc_target`,
`rpc_arity`, `rpc_callee`, `rpc_mfa_param`,
`global_register`, `global_operation`, `node_operation`,
`distributed_store_operation`, `socket_active`, `socket_options_arg`,
`socket_wait`, `impure_call`, `unknown_call`, `protocol_dispatch`,
`trap_exit`, `untrap_exit`, `trap_flag_unread`, `exit_call`,
`exit_reason`, `started_as`, `monitor_call` and `monitor_type`; `call_tag` and `call_tag_arity` moved to it from
stage 0. `rpc_timeout_param` is not among them: it is gone, and
`rpc_call`'s `timeout` holds its position (`param(pos)`). The stage
publishes one relation that is new, `call_arg_made(caller, callee,
arg_pos, value)`: an argument that is a value its caller made (a tuple
built of named values, one instruction's result), under the `ident`
that names it in the caller, from the new fact `arg_made`.

- `Argus.Pipeline.extract/2` and a facts directory straight from the
  extractors do not hold them. Over a directory, derive the stage:

  ```elixir
  # before
  :ok = Argus.FactsDir.derive_stage0(dir)

  # after
  :ok = Argus.FactsDir.derive_stage0(dir)
  :ok = Argus.FactsDir.derive_arguments(dir)
  ```

  `Argus.FactsDir.extract/3` and `run_rules/3` derive it
  themselves.
- An `extractors:` list that named `Argus.Extractors.ApiCalls`,
  `Sockets`, `CallArgs` or `Purity` names `Argus.Extractors.Arguments`
  (and `Argus.Extractors.CallVerdicts` for `command_static` and
  `node_list_arg`).
- The `imprecision` facts those relations recorded are
  `call_imprecision`, which the stage publishes.
- `process_link` is gone: no rule read it, and its `to_mod` held
  `dynamic` in every row.
- `exit_call`'s `target` is `self` or `other` (it was `dynamic`), and
  the `exit_call_target` row of `call_imprecision` is gone: an exit
  sent to a pid is not something argus failed to read.
- The values stage no longer publishes `values_mode` or `arg_complete`
  (`param_complete` says of a parameter what the second said of an
  argument).
- `points_to_budget`, `points_to_overflow` and `values_overflow` are
  gone, with the `points_to_overflow.csv` and `values_overflow.csv` a
  solve of those stages wrote, and `Argus.StageFallback.overflow/2`. A
  stage's budget is its program's `limit` statements alone, which the
  engine enforces by refusing the solve. A relation that holds exactly
  its limit of rows now fits, where it ran the smaller program before:
  the stage falls back one row later.
- `stage_mode` is gone. Each of the points-to stage's programs states
  its `points_to_mode` itself, one fact, and the stage's shared rules are
  `Argus.Rules.Clientlib.PointsToStage`, which the three programs
  include (`Argus.Rules.PointsToSelective` no longer includes
  `Argus.Rules.PointsTo`). A rule of yours that read
  `stage_mode("selective")` reads `points_to_mode`.

#### Rules that read argus's relations

For a rule module written against the vocabulary 0.25.0's `.dl` files
had. `Argus.Rules.Types` declares the types, and
`docs/design/package-analyses.md` ("Writing a package's rules against
argus's") says what a package may rely on.

```
// before, as FlowLog text
sync_call(f, m), m != "dynamic"
ets_key(r, "param", p)
site_depends(a, h, "call", g)
supervisor_site(m, site), site != ""
```

```elixir
# after
sync_call(f, {:mod, m})
ets_key(r, {:param, p})
site_depends(site: a, func: h, origin: {:call, g})
supervisor_site(m, {:at, site})
```

- A function is `mfa(mod, name, arity)` (`func_id`) and joins only a
  function. A rule that glued a function's ID from text builds the term
  (`{:mfa, mod, name, arity}`), and one that matched the text matches
  the term (`{:mfa, _, "start_link", _}`). `func_text/2`,
  `module_text/2` and `runs_text/2` (`Argus.Rules.Clientlib.Functions`)
  spell one for a column of text.
- A module's name is the sealed type `module_name`: only
  `module_named/2` makes one from text.
- A constructor's name says what it holds and does not carry its
  type's name: a term is of the union its column asks for. A module that
  may be none is `mod(name) | via_registry(registry) | dynamic()`
  (`module`), what a process runs is `function(func) | module(mod) |
  dynamic()` (`runs`), a function or none is `function(func) | none()`
  (`func_or_none`), and what a function acts through is `callee(func) |
  own_code() | dynamic()` (`acts_through`). A word two types share is
  one thing in both (`dynamic`, `function`, `param`, `literal`, `self`:
  `docs/design/rule-style.md` has the table). Rules and host clauses
  written against an earlier build of this release named these
  otherwise:

  | Type | Was | Is |
  |---|---|---|
  | `module` | `dynamic_module()` | `dynamic()` |
  | `runs` | `runs_function(func)`, `runs_module(mod)`, `runs_dynamic()` | `function(func)`, `module(mod)`, `dynamic()` |
  | `some_func`, now `func_or_none` | `func(func)`, `no_func()` | `function(func)`, `none()` |
  | `via`, now `acts_through` | `dynamic_callee()` | `dynamic()` |
  | `table_ident` | `field(mod, path)` | `read_from(mod, path)` |
  | `ident` | `table(table)`, `part(index, of)` | `ets_table(table)`, `element_of(index, of)` |

  An id is computed from these names, so a facts directory an earlier
  build wrote is extracted again (the facts format is 14, for this, for
  the fact columns below that changed what they hold, and for the facts
  the rules now read that an earlier directory has none of:
  `untested_clause`, `arg_made` and the admission facts).
- A parameter's position and an arity are numbers wherever a relation
  holds one. Rules and host code that wrote
  one as text (`arg_pos: "0"`, `{:param, "2"}`, `arity: "3"`) write the
  number, and a `to_string` that met such a column goes:

  | Relation | Columns that were text |
  |---|---|
  | `call_arg_var`, `call_arg_untracked` | `arg_pos` |
  | `statem_target_param` | `pos` |
  | `term_allocation`, `field_load_match` | `arity` |
  | the `source` constructor `param` | `pos`, in every column of a `source` |
  | `param_value`, `param_complete`, `arg_value`, `param_origin` | `pos` |
  | `global_register` | `arity` |
  | `hands`, `passes`, `param_points_to`, `param_field`, `state_in`, `statem_data_in`, `targets_param`, `targets_field`, `arms_from_param`, `recv_timeout_param`, `untold_param`, `untold_arg`, `spelled_arg` | `pos` |
  | `term_shape`, `state_slot`, `statem_data_slot` | `arity` |
  | `handed_parameter` | `pos`, `param` |

  `field_insensitive_points_to`'s `reach` holds a shape's arity as a
  number, 0 where no shape is told, as `term_allocation` writes it. The
  ETS analysis's `table_param` is gone: `ets_operation_param` holds the
  same rows.
- The function a call calls is a function (`func_id`) wherever a
  relation named it as the text `Mod.fun/arity`. A rule matches its parts (`impure_call(api: {:mfa, ":gen_tcp",
  "connect", _})`) where it matched the text with `matches?` or `=`,
  and a table keyed by the text is keyed by the value
  (`{{:mfa, "System", "cmd", 2}}`). Host code is handed the function's
  ID (`":gen_tcp:connect/3"`) in these columns, and
  `Argus.Findings.api_name/2` writes it as a finding does
  (`:gen_tcp.connect/3`):

  | Relations | Column |
  |---|---|
  | facts: `spawn_call`, `code_template_site`, `html_output_site`, `process_remote_var`, `handle_dropped`, `etf_decode_site`, `upload_path_use`, `tls_connect` | `api` |
  | facts: `process_probe_var` | `bif` |
  | facts: `ignored_error_result`, `result_lost` | `callee` |
  | staged: `impure_call`, `unknown_call`, `protocol_dispatch`, `dispatch_call`, `unsafe_atom_creation`, `unsafe_deserialization`, `unsafe_decompression`, `code_execution`, `socket_wait` | `api` |
  | rules: `decoder_site`, `code_site`, `socket_wait_site`, `structural_call`, `released_at_exit`, `command_api`, `client_connect_api`, `socket_receive_api`, `connect_api` | `api` |
  | outputs: `effect_in_context`, `relies_on_default_verification`, `resource_dropped`, `cleanup_defect`, `cleanup_site`, `orphaned_os_process`, `unbounded_effect_in_init`, `init_reaches_receive`, `sink_reachable`, `sink_without_request_path`, `code_caller_fed`, `secret_gated_decode`, `artifact_decode`, `fixed_file_decode`, `runtime_template_evaluation`, `compressed_etf_from_input`, `unescaped_html_from_input`, `upload_filename_path_traversal` | `api` |
  | outputs: `remote_pid_probe` | `bif` |
  | outputs: `ignored_start_result` | `callee` |

  A column that named a function without its arity holds it with the
  arity of the call: `unsafe_deserialization`'s `api` for a decoder the
  table lists at every arity (`Plug.Crypto.non_executable_binary_to_term`),
  and `orphaned_os_process`'s (`System.cmd`). `unknown_call` holds the
  function once, as `api`: its `callee` column is gone. And a column
  that was named `api` and held no function is named for what it holds:

  | Relation | Was | Is |
  |---|---|---|
  | `unbounded_wait` | `api` | `subject`: the server, the rpc variant, the :global operation, or the socket function's ID (`":gen_tcp:recv/2"`) |
  | `unchecked_result` | `api` | `call`, of the closed type `unchecked_call` |
  | `remote_pid_probe`, `remote_origin` | `api` | `giver`, a `pid_giver`: `function(func)` or `syn_resolver()` |
  | `rpc_target` | `target`, the text `Mod.fun`, `dynamic` or `fun` | `target`, a `remote_target`: `named(mod, name)`, `dynamic()` or `fun()` |
- A number or a word that stood for something a column's values are
  not is a constructor of a union, and a rule that compared the column
  with the number does not compile:

  | Relations | Was | Is |
  |---|---|---|
  | staged: `sync_call_site`, `sync_call_timeout` | `timeout_ms`, milliseconds, `-1` for `:infinity`, `0` unread | `timeout`, a `timeout`: `ms(n)`, `forever()`, `param(pos)`, `bounded()` or `unread()` |
  | staged: `rpc_call` | `timeout`, the same numbers, with `rpc_timeout_param` beside it | `timeout`, a `timeout`; `rpc_timeout_param` is gone, and its position is `param(pos)` |
  | staged: `socket_wait` | `timeout`, one of `infinity`, `bounded`, `dynamic`, `param`, and `param`, `-1` but for the last | `timeout`, a `timeout` (`dynamic` is `unread()`) |
  | staged: `socket_active` | `mode`, a word, and `param`, `-1` but under the word `param` | `mode`, a `socket_mode`: `says(mode)` or `param(pos)` |
  | tables: `sync_call_api` | `timeout`, an argument or `-1`, and `default`, milliseconds or `-1` | `timeout`, a `timeout_form`: `arg(pos)`, `ms(n)` or `forever()` |
  | tables: `rpc_api`, `socket_wait_api` | `timeout`, an argument, `-1`, or `-2` and `-3` for a call of two forms | `timeout`, a `timeout_form`: also `unless_nodes(pos)`, `if_upgrade(pos)`, `unless_options(pos)`, `if_address(pos)` |
  | tables: `deserialization_api`, `propagator_api` | `arity`, `-1` for every arity | `arity`, an `arities`: `arity(n)` or `any_arity()` |
  | tables: `propagator_api` | `name`, `*` for every function of the module | such a row is a row of `propagator_module(mod, from)` |
  | tables: `exit_api`, `message_send_api` | `target`, an argument or `-1` for the calling process | `target`, a `process_arg`: `arg(pos)` or `self()` |
  | tables: `exit_api` (`reason`), `monitor_api` (`type`, `options`), `config_read_api` and `keyed_read_api` (`default`), `fun_result_api` (`accumulator`, `base`) | an argument, or `-1` for none | an `optional_arg`: `arg(pos)` or `absent()` |
  | tables: `socket_option_api` | `options`, an argument, `-1` for none, `-2` for `:ssl.connect/3` | `options`, an `options_place`: `arg(pos)`, `absent()` or `by_form(upgrade, host)` |
  | tables: `global_operation_api` | `retries` and `nodes`, each an argument or `-1`, with `retries_default` and `nodes_default` | `retries` and `nodes`, each an `arg_or_fixed`: `arg(pos)`, `fixed(value)` or `absent()` |
  | tables: `rpc_api` | `target`, one of `mfa`, `fun`, `dynamic`, `either`, and `mod_arg`, `-1` but under `mfa` | `target`, an `rpc_names`: `mfa_at(pos)`, `fun()`, `dynamic()` or `either_form()` |
  | tables: `option_merge_api` | `kind`, `into`, `key` (`-1` for a merge) and `from` | `builds`, an `option_build`: `merge(into, from)` or `put(into, key, from)` |
  | facts: `timer_arm` | `message`, one of `bare`, `param`, `dynamic`, with `param` (`-1`) and `literal` (`""`) beside it | `message`, a `timer_message`: `literal(value)`, `param(pos)` or `dynamic()` |
  | facts: `callback_open`, `callback_tag_shape` | `arity`, a tuple's size, or `-1` where the clause's head tests none | `arity`, an `arities`: `arity(n)` or `any_arity()` |
  | facts: `decoded_bytes_value` | `param` (`-1`), `callee` (`none()`) and `path` (`""`) | `value`, an `argument_value`: `param(pos)` or `projected(callee, path)` |
  | facts: `shorthand_arg`, `shorthand_option` | `at`, a position's text or a function's ID | `at`, a `start_place`: `listed(pos)` or `started_by(func)` |
  | facts: `sink_arg_bounded` | `list_param`, `""`, `atom`, `atoms` or a position's text | `bound`, an `argument_bound`: `by_values()`, `atom_name()`, `of_atoms()` or `by_list_param(pos)` |
  | facts: `code_arg_identity` | `kind`, one of `param`, `literal`, `unknown`, and `value`, a position's text, a literal or `""` | `value`, an `arg_identity`: `param(pos)`, `literal(value)` or `derived()` |
  | facts: `code_site_gate` | `param`, a position or `-1`, and `value`, a literal or `""` | `gate`, a `site_gate`: `when_equal(param, value)` or `ungated()` |
  | facts: `continue_return` (`clause`, `tag`), `timeout_return` (`clause`), `statem_insert` (`clause`, `type`, `content`), `returned_update` (`tag`), `state_return` (`clause`) | a tag's text, or `*` for every clause or a tag not spelled | a `clause_tag`: `tag(name)` or `any()` |
  | facts: `quoted_call` | `arity`, or `-1` where the quote does not show the arguments | `arity`, an `arities`: `arity(n)` or `any_arity()` |
  | facts: `name_lookup`, `creating_operation` | `scope`, a Registry's name, `""` for the node's registered names or `dynamic` | `scope`, a `name_scope`: `registered()`, `registry(name)` or `dynamic()` |
  | facts: `receive_pattern` | `message`, an atom's text or `any` for a pattern that is none | `message`, a `message`: `atom(name)` or `any()` |
  | facts: `catch_tuple_tag` | `tag`, an atom's text or `*` for any tuple | `tag`, a `clause_tag` |
  | facts: `catch_tag`, `catch_tuple_tag`, `catch_inner_tag` | `class`, a `catch_class`: one row under `*` for a clause that tests no class | `class`, an `exception_class` (`error`, `exit`, `throw`): such a clause has a row under each |
  | rules: `catches_class`, `site_catches_class`, `covered_by_catch`, `try_takes` | `class`, a `catch_class` | `class`, an `exception_class`; `try_takes(id, "*")` and `raised_as` are `takes_raised(id, way)` |
  | rules: `self_message`, `produced` (`part`, `tag`), `enters` (`part`), `requested`, `request_tag`, `kept`, `field_reset` | `tag` or `part`, a tag's text or `*`; `produced.part` the module's name under `start()` and `again()` | a `clause_tag`; `produced.part` is `any()` under `start()` and `again()` |
  | rules: `sync_request_at`, `async_request_at`, `reaches_sync_request`, `site_request`, `site_clause`, `once_request`, `holds_in`, `request_site`, and blocking's `clause_dependency`, `enters_clause`, `request_chain` and the relations beside them | `tag`, `clause` or `request`, a tag's text or `any` for a request that spells none and a site every clause shares | a `clause_tag`; `clause_of` is gone, its rule read by `global_path` itself |
  | rules: `global_operation`, `bounded_lock`, `lock_until_granted` | `retries`, text: `0`, a count, `infinity`, or `dynamic`; `nodes`, text: `local`, `cluster`, `unknown`, or empty for an operation with no node list | `retries`, a `lock_retries`: `once()`, `times(count)`, `until_granted()` or `unread()`; `nodes`, a `lock_nodes`: `local()`, `cluster()`, `unknown()` or `none()`. `retries_text` and `nodes_text` spell them as before; `retrying_lock` is gone; `waits_on_other_nodes` no longer holds of an operation with no node list |
  | outputs: `sink_reachable`, `sink_without_request_path`, `code_caller_fed` | `sink`, one of `atom`, `code`, `command`, `decompression`, `deserialization`, and `safety`, a deserialization's option class or `""` | `sink`, a `sink`: `makes_atom()`, `runs_code()`, `runs_command()`, `inflates()` or `decodes(safety)`; the `safety` column is gone |
  | rules: `sink`, `sink_call`, `exposed_sink`, `sink_value` | `kind` or `sink`, the same words, with `safety` beside it | a `sink`; `bounded_sink_input` holds the site alone |
  | outputs: `orphan_process`, `exit_target_owner` | `target`, a supervised child's module, `other` or `""` | `target`, an `exit_recipient`: `supervised(mod)`, `a_process()` or `nobody()` |
  | outputs: `sibling_dependency` | `witness` and `site`, each an instruction's ID or a function's | each a `code_place`: `at(site)` or `function(func)` |
  | outputs: `blocks_on_peer` | `dependency`, a module's text, `dynamic`, `via:` and a registry, a lock's node list (`local`, `cluster`, `unknown`) or `""` | `dependency`, a `waited_on`: `peer(module)`, `nodes(list)` or `unnamed()` |
  | outputs: `blocks_on_peer` | `detail`, one of `conditional` and `unconditional`, a glued `Api.operation`, a function's ID, an operation's name or `""`, by the row's kind | `detail`, a `peer_detail`: `conditional()`, `unconditional()`, `management(api, operation)`, `handler(func)`, `witness(func)`, `op(name)` or `sync_call()` |

  A synchronous call's literal timeout of `0` is `ms(0)`, where it was
  read as unread, and one that is the function's own parameter says
  which.
- A message is a value (`message`) where a relation held the text a
  finding shows. A rule matches the
  constructor it means where it compared the text, glued a tag into
  `"{" <> tag <> ", …}"` or tested for a tuple with `matches?`:

  | Relations | Was | Is |
  |---|---|---|
  | facts: `process_send_var` | `message`, the atom, `{:tag, …}` or `dynamic` | `message`, a `message`: `atom(name)`, `tagged(tag)` or `dynamic()` |
  | facts: `receive_shape` | `shape`, the atom, `{:tag, …}`, `{ref, …}`, `map`, `tuple` or `any` | `shape`, a `message`: `atom(name)`, `tagged(tag)`, `pinned()`, `map()`, `any_tuple()` or `any()` |
  | `send_target` | `message`, as `process_send_var`'s | `message`, a `message` |
  | outputs: `unhandled_info`, `unreceived_message` | `message`, the text shown | `message`, a `message`: also `literal(value)`, a timer's literal tuple, and `port_data()` |

  One message has one value: a tuple known by its tag is `tagged(tag)`
  whoever sends it, the runtime's among them (`tagged(":DOWN")`,
  `tagged(":EXIT")`, `tagged(":nodeup")`, `tagged(":tcp_closed")`), and
  an atom is `atom(name)`, never a `literal`. Host code is handed the
  constructor's tuple (`{:tagged, ":DOWN"}`), and
  `Argus.Findings.message_text/1` writes it as a finding does
  (`{:DOWN, …}`).
- `try_takes.class` is an `exception_class`, and a rule that asks
  whether a try takes what a call raises reads `takes_raised(id, way)`
  (`Argus.Rules.Clientlib.Exceptions`), the one place a call's
  `raise_way` meets a handler's class. `raised_as` is private to that
  module.
- These output columns are closed types, which a rule cannot compare
  with another word: `receive_in_callback.bounded` (`receive_bound`),
  `sync_call_fan_in.waits` (`fan_in_wait`), and the `aware` of
  `unredacted_secret` and `unredacted_secret_inferred` (`awareness`).
- A column of a closed type compared with a word the type does not list
  does not compile.
- A relation argus marks `private: true` cannot be read from another
  module, and a package may declare a relation of the same name.
  The helpers of the mailbox and races families are private: each
  family is a module under `Argus.Rules.Analyses.Mailbox` or
  `Argus.Rules.Analyses.Races`, and a relation only its own module
  reads is that module's. The outputs, and the relations one
  family reads of another, are named as they were.
- The reach components take type parameters: `instance holds =
  Backward[target: func_id], edge: holding_edge`
  (`Argus.Rules.Clientlib.Reach`). 0.21's `reach.dl` had a component for
  each walk over each edge, and a `cut` member for the edges to leave
  out. A walk is now one of four (`Backward`, `BackwardSet`, `Forward`,
  `ForwardSet`), and the edge is what its instance gives:

  | 0.21 | now |
  |---|---|
  | `CallReach`, `CallReachSet`, `ForwardCallReach`, `ForwardCallReachSet` | the walk, `edge: call_edge` |
  | `SameProcessReach`, `SameProcessReachSet` | the walk, `edge: own_stack_edge` |
  | `HoldingReach` | `Backward`, `edge: holding_edge` |
  | `IntraModuleReach`, `ForwardIntraModuleReach` | the walk, `edge: same_module_edge` |
  | a `...Cut` component and its `cut` | the walk, and a rule of the instance's `edge` that leaves the cut out: `rule walk.edge(f, g), do: call_edge(f, g) and not cut(f, g)` |

  0.21's `Backward` and `Forward` were the walks with no edge at all,
  which the others extended. They are the walks themselves now.
  `ForwardUnguardedSet` takes the type of the guard it is asked about:
  `instance exposed = ForwardUnguardedSet[kind: guard_asked]`.
- `CheckThenAct`'s members (and `CheckThenActOnNamed`'s) name their
  columns in words, the same word for the same thing in each: `func`,
  `check`, `act`, `resource`, `key` (`meets`, `met`, `carries`,
  `returns_check`, `acts_if`, `decides`), `act_resource` and `act_key`
  for the act's side of a pair not yet known to be one (`joined`,
  `deferred`, `lifted`), `caller`, `callee`, `ident`, `lifted` (`lift`),
  `func`, `ident` (`needs`), and `func`, `field`, `resource`
  (`under_field`). A rule of an instance that named `r:`, `k:`, `f:`,
  `c:`, `a:`, `g:`, `h:`, `s:` or `s2:` names the word.
- What a function's name says of it is a fact, and no rule tests a
  name's text: `function_kind(func, kind)` holds `closure`,
  `comprehension`, `lifted` (any other name a compiler wrote with a
  leading `-`), `macro`, `dunder` or `plain` for every function, and
  `closure_of(closure, parent)` the named function an anonymous one is
  written inside. `lifted_function(func)` is the first three kinds, and
  `erlang_atom(text)` the test for a text that spells an Erlang atom
  (both inline, in `Argus.Rules.Clientlib.Functions`).
- The calls an analysis named in its rules are tables
  (`Argus.Rules.Clientlib.SiteTables`: `port_program_api`,
  `port_open_api`, `handover_api`, `node_monitor_api`, `task_link_api`,
  `server_stop_api`, `loop_entry_api`, `start_ack_api`,
  `socket_read_api`, `ets_upsert_api`, `table_drop_api`,
  `counter_array_api`, `repo_transaction_name`, `transaction_api`), each
  read at a call by an inline relation of
  `Argus.Rules.Clientlib.SiteCalls` (`port_program_call`, `hands_over`,
  `node_monitor_on`, `links_task`, `socket_read_call` and the like). A
  package's own call that does one of these things is a fact of the
  table.
- `call_instr` is declared in `Argus.Rules.Clientlib.Functions`, which
  `Imports` includes as before.
- These relations of 0.25.0's `clientlib` are gone, and no relation is
  declared under their names: `table_source` and `has_known_table`
  (`tables.dl`), `name_kind` (`processes.dl`), `global_identity` and
  `module_identity` (`check_then_act.dl`), `store_identity_source`
  (`shared_store_claim.dl`) and `hub_holders` (`hub_objects.dl`).
- `raising_call_counted(reader, mod, name, arity)` is the calls a reader
  counts as raising, a rule of `Argus.Rules.Clientlib.RaiseTables` over
  its three tables. `Argus.Raises` reads its rows, where it joined the
  tables itself.

#### Labels

Every label argus writes is numbered inside its function, from 1 in the
order the function defines its labels: the `label` columns of `label_at`,
`jump`, `branch` and `select_branch`, `function_entry.entry`, and
`Argus.Cfg.Block.label`. They were the labels the compiler numbers
through the whole module, the `N` of the `{:label, N}` and `{:f, N}` a
disassembly prints, so a reader that joined a block's label to the
file's disassembly now finds nothing. The function's own numbering is
what keeps a function's facts when another function of its module is
edited. The way back is on the transcript:

```elixir
# before
block.label

# after
{:ok, disassembly} = BeamSpy.BeamFile.disassemble(beam)
transcript = Argus.Transcript.new(disassembly)
function = Argus.Transcript.function(transcript, :run, 1)
Argus.Transcript.Function.file_label(function, block.label)
```

#### Private helpers read at their callers

The analyses read a private function that only forwards (`defp
ask(server, request), do: GenServer.call(server, request, 5_000)`) or
only answers (`defp options, do: [verify: :verify_none]`) as its
callers' own code (see "Changed"). That is a reading of the analyses',
and a module has two:

- `Argus.Pipeline.extract/2`, `run/3` and `extract_module/2` read a
  module as its BEAM file holds it, as before: every function of the
  file has its facts and an instruction's index is its place in the
  file's function, so the facts join a disassembly of your own.
  `inline_helpers: true` asks them for the analyses' reading, which is
  what a facts directory handed to a solve should hold.
- The query graph extracts the analyses' reading: `Argus.facts/3`,
  `Argus.Graph.Relations.rows/3`, a debug bundle. `inline_helpers:
  false` on `Argus.run_analyses/2`, `analyze/3`, `locate/3`, `facts/3`
  and `Argus.FactsDir.extract/3` runs a call over the modules as
  compiled: for a program held row for row to one written for that
  reading. In the analyses' reading such a helper
  has no `function_def`, and its callers hold its instructions. The new
  relation `inlined` is the record of that: a row for each instruction
  that is a helper's and not its function's own, with the helper, the
  instruction's index there, and the index of the caller's call in the
  file. Read the functions the file holds and argus presents as none
  from its `helper` column, and count a caller's indexes back to the
  file's from `at`.

A finding at such a helper's call is reported at the caller, at the
caller's line. Where several callers are reported alike for the one
call, it is one finding, at the first caller, and each other caller is
a related frame of it.

`ignore: [findings: ...]` names the caller, since that is where the
finding is reported: an entry that named the helper itself
(`{:blocking, {MyApp.Client, :ask, 2}}`) matches nothing now, which the
unused-entry warning says, and the finding is back at the helper's
callers. An entry leaves out the caller it names and no other: where
the finding is one for several callers, it is reported at the first
caller that is not ignored, with the rest as its frames.

#### What is the API

The documentation holds the modules a caller is meant to rest on and no
other (`Argus`, "What is the API"): what a project runs and configures,
what a script reads back, what a package of analyses implements and
calls, what a reader of raw facts uses, the rule modules and the
schema. Every other module (the query graph, the pipeline's stages,
argus's own extractors and analysis modules, the engine host, the
command line's parser) says `@moduledoc false` and is changed without
notice; none of them was promised. A documented function or type names
only documented types, so a few types moved to the module that hands
them out: `t:Argus.Facts.raw/0` (the raw fact map),
`t:Argus.Pipeline.module_input/0`, `t:Argus.Analysis.packaged/0` (an
analysis module with its inputs and options), `t:Argus.FlowLog.value/0`
(what a column of a row holds), and a finding's `anchor`, `where`,
`span_end`, `message` and `failure` in `Argus.Findings`.
`Argus.Findings.build/2` takes no table of sites.
`Argus.FlowLog` documents what a caller of a solve uses (`run/3`,
`solve/3`, `available?/0`, `availability/0`, `not_found_message/0`,
`describe_error/1`, `decode_output/1`, the defaults of a run's
`:workers` and `:timeout`); `program_digest/2`, `manifest/2`,
`input_relations/2`, `input_files/2`, `toolchain/1`, `engine/2`,
`start_engine/2`, `builtin_programs/0` and `prebuild/2` are the engine
host's own and are documented no more. The
rows of a session a frontend keeps open are read with `Argus.facts/3`
given the session's `:store` and `:manifest`; the graph's database is
not API.

#### Removed and renamed functions

The left column holds 0.25.0's names, and beside them a few that only
an earlier build of this release had (`mix argus.changes`, `mix
argus.gen.rules`, `Argus.Changes`, `Argus.Analysis.valued?/1`,
`derive_arguments/2`, `Argus.Graph.located_timed/4` and
`stage_notices/3`), for code written against such a build.

| 0.25.0, or an earlier build of this release | Now |
|---|---|
| `Argus.Dirs.dl/0` | `Argus.RuleTree.unpacked/0`: argus's own rules are unpacked beside the engine toolchain (`ARGUS_FLOWLOG_DIR`), not in the blob store |
| `Argus.Dl`, `Argus.Dl.Embedded` | `Argus.RuleTree`, `Argus.RuleTree.Embedded`: where the tree of programs argus ships is on disk |
| `Argus.Dl.Program` | `Argus.FlowLog.Text`: a FlowLog program's text, its files and its digests |
| `mix argus.gen.dl` | `mix argus.gen.rules` |
| `Argus.Stages` | `Argus.StageFallback`: the program that stands in for a stage past its budget. `Argus.Staged` is what each stage publishes |
| `mix argus.pins`, the pinned analysis inputs | gone; `mix argus.changes` reports what moved in a program |
| `Argus.Extractors.ApiCalls`, `Sockets`, `CallArgs`, `Purity` | `Argus.Extractors.Arguments`, `Argus.Extractors.CallVerdicts` and the arguments stage |
| a finding's `concern` | its `analysis`, which it has equalled since 0.20 |
| `Argus.Dirs`, `Argus.Graph.store/0`, `Argus.Graph.store_root/0` | `Argus.Store`: `keep?/0`, `home/0`, `root/0`, `default/0`, `open/0`, `dir/1` |
| `mix argus.flowlog clean` | `mix argus.gc`, which collects the toolchains no run has used for a month with the store |
| `mix argus.changes`, `mix argus.corpus`, `mix argus.gen.rules`, `Argus.Corpus`, `Argus.Changes` in a project that depends on argus | gone from such a build: they are argus's own tools, compiled in argus's repository alone. `mix argus.flowlog facts --checkout` says so there |
| `Mix.Tasks.Argus.Gen.Rules.targets/0` | `Argus.Rules.generated/0` |
| `Argus.FlowLog.Toolchain.stale/1`, `Argus.FlowLog.Prebuilt.stale/0` | `Toolchain.all/1` and `used/1` (a collection goes by when a toolchain was last used; `stale/2` is what a status reports) and `Prebuilt.stale/2`, each given the toolchain root it reads |
| `Argus.Graph.located/4`, `located_timed/4`, `stage_notices/3` | `Argus.Run.Core.run/4`: a session's analyses run, built and placed, with the rows a builder raised on, what each cost and what the stages ran as, in one answer |
| `Argus.Analysis.extract_facts/3`, `run_rules/3`, `input_relations/2`, `valued?/1` | `Argus.FactsDir.extract/3`, `run_rules/3`, `input_relations/2`, `valued?/1`: the facts-directory route is a module of its own |
| `Argus.Analysis.derive_stage0/2`, `derive_arguments/2`, `derive_points_to/2`, `derive_values/2` and each stage's `*_relations/0` and `*_rules_path/0` | the same names on `Argus.FactsDir`; `arguments_rules_path/0`, `points_to_field_insensitive_rules_path/0` and `values_unknown_rules_path/0`, which nothing read, are gone |
| `Argus.Analysis.Extraction` | `Argus.FactsDir` |
| `Argus.Analysis.filter_to_outputs/2` | gone from the API: take the relations `Argus.Analysis.output_relations/1` names (`Map.take/2`) |

An option a call does not take (`Argus.run_analyses/2`, `analyze/3`,
`locate/3`, `facts/3`, `Argus.FactsDir.extract/3`, `run_rules/3` and
`input_relations/2`) raises `ArgumentError`, naming the ones it takes.
`Argus.FactsDir.extract/3` answers `{:error, {:unknown_analysis,
name}}` for a name that is no analysis's, as `run_analyses/2` does,
where it extracted the base facts alone. The options the batch
pipeline and Soufflé took are no longer answered with what replaced
each, and neither is a name argus retired in 0.17 in `analyses:`, a
`@pure` check's name or a `souffle:` key: each is an unknown name or
key, as any other. Configuration under scry's name (`scry:`, the
`:scry` compiler) is not looked for.

#### A solve the program's limits refuse

`Argus.analyze/3`, `Argus.FactsDir.run_rules/3` and
`Argus.FlowLog.run/3` answer `{:refused, refusal}` where they answered
`{:error, reason}` with the same term: a relation past its `limit`
(`{:limitsize, relation, rows, limit}`), more values of a type than its
`bound:` (`{:value_limit, type, rows, limit}`), a list built past its
`max:` (`{:value_bound, type}`). `Argus.FlowLog.Refusal` has the type.
A refusal is an answer about the facts, and a run keeps it as one; an
error is a solve that failed, and is tried again. A stage that falls
back to a smaller program keeps its larger program's refusal too, so a
warm run of a project that falls back solves neither.

```elixir
# before
{:error, {:value_limit, type, rows, limit}} -> ...

# after
{:refused, {:value_limit, type, rows, limit}} -> ...
```

An analysis whose solve is refused degrades as before, and its reason
(`degraded` in `%Argus.Findings{}`, a driver's `{:error, reason}`) is
`{:refused, refusal}`; a stage that is refused and has no smaller
program fails with `{:points_to, {:refused, refusal}}`. The engine no
longer writes what it had derived when a limit stopped it, which
nothing read.

#### Where argus keeps things, and collecting them

- **No run collects the store.** `mix compile` (the `:argus`
  compiler), `mix argus` and the escript used to collect it once a
  day, in the run, silently. Now `mix argus.gc` and `argus gc` do, and
  nothing else: add one to whatever cleans a machine up (a CI cache
  step, a weekly job). A run over a store not collected for a month
  reports it once a day (`:uncollected`, an info notice).
- `argus gc` and `mix argus.gc` collect the store the project they are
  run in names (`store:`), where they collected the environment's
  alone; they take the store's lock (`collect.lock`), stamp it, and
  also remove the toolchains no run has used for a month, the rule
  trees of other versions, the plans and logs of programs unsolved for
  a week, and the scratch directories of runs that were killed. Each
  line of what they print says how many went and from which directory.
- What a collection removes is decided by what is on the disk (when a
  run last used a thing, whether the process that made it is alive),
  never by the collecting process's own environment. A toolchain is
  kept by its last use, whichever Rust or version of argus built it: a
  collection from a job without Rust on its `PATH`, from another
  checkout or under another `rustc` takes no toolchain a run here is
  using. (Until this release's last builds, it removed every toolchain
  but the one the collecting process would build.)
- A run's scratch directories are under `ARGUS_HOME` (`scratch/`),
  where they were in the system's temporary directory whatever
  `ARGUS_HOME` said, and a collection removes those of runs that were
  killed from there and from the store itself (the store's own
  leftovers went only a day on). A collection removes nothing outside
  the directories it is given: it no longer reads the temporary
  directory at all. Scratch that earlier builds left there
  (`$TMPDIR/argus_*`) is the system's to clean, or yours.
- `argus gc` where no store has been made yet collects the toolchains
  and the scratch directories all the same, and makes no store.
- `ARGUS_HOME` moves everything argus keeps; unset, it is
  `$XDG_CACHE_HOME/argus`, else `~/.cache/argus`, where the store and
  the toolchain were. The priors' answers and the corpus's checkouts
  now follow `XDG_CACHE_HOME` as those do (they were under `~/.cache`
  whatever it said): move `~/.cache/argus/priors` there, or set
  `ARGUS_PRIORS_DIR`. An empty variable is an unset one, for every
  variable (`Argus.Env` lists them).
- A tree of rules 0.25 or an earlier argus unpacked inside the store
  (`<store>/dl/<digest>/`) is no longer removed by a collection:
  delete it by hand.

#### roux

argus requires roux `~> 0.4` (it was `~> 0.3.6`), and nothing in
argus's `lib` changes for it. roux 0.4.0 removes
`Roux.GC.mark_input_removed/3`: a consumer that removes a module from a
session of its own uses `Roux.Input.delete/3`, which raises for an input
that is not registered. A module removed through
`Argus.Graph.sync_program/4` (by `Roux.Sources.sync/5`, which removes
with `Roux.Input.delete/3` now) no longer runs every query of the
session again: the queries that did not read the module are cut off as
they are after an edit.

#### Breaks from 0.20 to 0.25 that still stand

The workspace's consumers met these against this release. Each is an
earlier release's, and its entry at the time gave no replacement, or
there was no entry.

| Since | What | Do this |
|---|---|---|
| 0.20 | The package and application are `argus_beam` (were `panoptes`). A dependency still named `:panoptes` resolves and fetches, then fails inside argus's modules with "module Roux.Query is not loaded" | `{:argus_beam, ...}` in `deps`, and `:argus_beam` wherever the application is named (`Application.spec/2`, `extra_applications`); with a path dependency beside another that brings argus, `override: true` |
| 0.21 | `Argus.Schema.version/0` is gone, with no replacement named | For a cache key or a provenance stamp, argus's version: `Application.spec(:argus_beam, :vsn)`. The store's keys already move with the schema |
| 0.22 | The `souffle:` configuration key | `engine:`, with the same values (`engine: :warn`) |
| 0.22 | `Argus.Driver.Result.souffle_missing?/1`, `Argus.Souffle.available?/0` | `Argus.Driver.Result.engine_unavailable?/1`, `Argus.FlowLog.available?/0` |
| 0.22 | `Argus.Config.all_analyses/0` | `Argus.Analysis.set(:all)`, which answers `{:ok, names}` where the old function answered the list |
| 0.22 | `Argus.Cfg.Function.region/2` was removed | It is back in this release, unchanged: the block and every block it dominates |
| 0.24 | The `port_open` fact relation is gone, with no replacement named | The `remote_call` facts whose `mod` is `":erlang"`, `func` `"open_port"` and `arity` 2 (`Port.open/2` compiles to that call) |
| 0.25 | `%Argus.Report.Entry{}` enforces `:ignore` (not noted at the time), so an entry built by hand does not compile without it | `ignore: nil`, or the hint `Argus.Config.ignore_hint/2` gives. `kind`, added in this release, defaults to `nil` |

### Added

- **Analyses from a package.** A module outside argus that implements
  `Argus.Analysis` with `rules/0` is an analysis as argus's own are: it
  is solved on the query graph, its findings are built by its
  `finding/2`, placed in the source and reported under its `name/0`,
  which `severity:`, `ignore: [findings: ...]`, `--fail-on` and `mix
  argus NAME` take.

  ```elixir
  # mix.exs
  argus: [analyses: [:default, MyApp.Analyses.Wide]]

  # or as a library
  Argus.run_analyses(modules, analyses: [:mailbox, MyApp.Analyses.Wide])
  ```

  - Its `extractors/0` are the package's own and run beside argus's, in
    the graph, kept in the store as argus's facts are. An extractor's
    relations are declared once, in the rule module, as inputs
    (`Argus.Extractor.Declarations.from_rules/2` answers the new
    optional `c:Argus.Extractor.declarations/0` from them).
  - The optional `inputs/0` gives the program's own input relations
    their rows (a threshold, names to leave out), and a caller replaces
    them where it names the analysis: `{MyApp.Analyses.Wide, inputs:
    %{at_least: [[3]]}}`.
  - One module may report under several names. The optional
    `analyses/1` declares them, each with what `--list` shows beside it
    (`doc:`) and whether it runs unasked (`default:`), and `finding/2`
    answers `{name, finding}`. Each name is selected, overridden,
    ignored, listed and timed as an analysis is; the module is one
    program, solved and built once whichever names a run wants. A
    finding for a name the module does not declare is a fault of its
    row: it is reported with its raw columns under the module's own
    name, and the run says so, so a row is never dropped between
    categories and never reported twice. The module's own name stands
    for its names as a set does for its members (`mix argus tensors`,
    `severity: [tensors: :info]`). The optional `kind/2` says what
    tells a relation's kinds apart.
  - `Argus.Package` gives a package one name and its options in its
    user's words: `analyses: [:default, {MyPkg, unsupported_types:
    [:c128]}]`. `analyses/1` lists its analysis modules, one for each
    program, and `inputs/1` turns the options into rows once for all of
    them: each module is given the rows of the inputs its own program
    declares, and a relation that is an input of none of them is refused
    where the package is selected (an `Argus.ConfigError` at the entry,
    with the module, the relation as written and the inputs nearest
    it), as rows written beside an analysis module (`inputs:`) for a
    relation its program does not declare are. The names are read from
    the rule modules as compiled (`Argus.Package.declared_inputs/1`,
    `Herbrand.Rules.inputs/1`), with nothing linked. The options reach
    each module's own `analyses/1`, so whether
    a name is default may follow them; a name that is not runs when it
    is named (`mix argus NAME`, `--all`, or beside the package in
    `analyses:`).
  - A module's program is written once for a run and not at all when
    nothing moved. The same module named twice with different rows or
    options is an error, not two solves.
  - The `argus` escript and the rebar3 plugin hold argus's code alone
    and load no package's module.

  `docs/design/package-analyses.md` has the design, and `Argus.Analysis`
  ("An analysis of a package's own") the reference.
- **`Argus.analyze/3` and its kin take a rule module, its extractors and
  its inputs**: `Argus.analyze(modules, {:rules, M}, extractors: [E],
  inputs: %{threshold: [[200]]})`. `Argus.FactsDir.run_rules/3` and
  `extract/3` take the same. A row given is spelled as a row
  answered is ("Rows" above): an integer for a number, a function's ID
  for a function, a tuple for any other union's value, so a row one
  program answers is a row another is given.
- **`Argus.locate/3`** places findings a caller built from rows it
  solved itself (`Argus.Findings.build/2`): the file, the line and the
  line a span ends on, for each finding and each related frame
  (`Argus.Located`). `Argus.Located.from_finding/1` takes a placed
  finding apart again.
- **`Argus.run_analyses/2`**:
  - takes the list a configuration takes: a set's name stands for its
    members inside a list (`analyses: [:default, MyPkg]`), and a package
    stands for its modules' default names (`Argus.Analysis.Selection.resolve/2`
    is the one expansion the configuration, the command line and this
    call share);
  - answers `notices` (`t:Argus.Findings.notice/0`): the points-to stage
    ran selective or field-insensitive, or the values stage ran knowing
    no value. A library caller learned of it only from a logged warning;
  - counts a program's writing in each `ran` entry (`load_ms`, inside
    `duration_ms`).
- **Every finding says its kind.** `kind` is a stable name of what sort
  of finding it is within its analysis: the output relation that
  reported it and, where the relation reports several sorts, what tells
  them apart (`"task_result_defect/never_awaited"`,
  `"sink_reachable/atom/transitive/live_view"`). Findings of one kind
  have one title, and a title can be reworded without moving a kind, so
  a test or a filter names the kind. `mix argus --format json` writes
  `"kind"` after `"analysis"`, and `Argus.Report.Entry` has the field.
- **`mix argus --timings`** (and `argus --timings`) prints, after the
  report and on stderr whatever the format, what each analysis took, the
  part of it spent writing a package's program, and the findings it
  placed. `Argus.Driver.Result` carries the same as `timings`.
- **`mix argus --list`** lists the names the analysis modules of the
  packages the project's configuration names report under, after
  argus's own, each with what its module says of it, and `--all` runs
  them.
- **`store:` in a project's `argus:` configuration** names the blob
  store its runs keep their facts, solves and written programs in.
  `Argus.FactsDir.run_rules/3` takes `store:` too. A run that names its
  store reads and writes no other: "What a run writes, and where" in
  `Argus.Run` lists each place and the variable that moves it.
- **Herbrand**, the typed Datalog the rules are written in, ships in
  this package and is usable on its own terms:
  - rule modules (`use Herbrand.Rules`: `input`, `relation`, `output`,
    `rule`, `fact`, `type`, `component`, `instance`, `include`) and
    programs (`use Herbrand.Program, entry: ...`), with nominal, closed
    and sealed types, union values and lists, components with type
    parameters, inline and private relations, demand, preference,
    lattice and witness columns, ranges, and limits and bounds;
  - `Herbrand.check/2` and `check!/2` (which raises
    `Herbrand.Check.Error` with the diagnostics), `Herbrand.solve/3`
    (the reference engine: the written semantics made to run) and
    `Herbrand.explain/1`. Every
    diagnostic has a four-digit code (`H0101`) in one table,
    `Herbrand.Diagnostic.Codes`, with what to write instead and a
    program that shows it;
  - the `:herbrand` Mix compiler (`compilers: Mix.compilers() ++
    [:herbrand]`), which links and checks every program a project
    defines and reports each fault at the rule it is in, and `mix
    herbrand.nominal`, which infers the nominal types of a project's
    derived columns;
  - `Herbrand.Rules.facts/2`, `relations/1` and `inputs/1`, which read
    a rule module's tables, declarations and inputs for host code, and
    `Herbrand.Program.given/2`, which writes rows into a program as
    facts;
  - `Herbrand.Vocabulary`, the language's words as data (statements
    and their options, primitive types, operators, built-in functions),
    which the macros and the checker read: a statement given an option
    it does not take says which it takes;
  - `Herbrand.Link.private_name/2`, the name a private relation has in
    a linked program, and `Herbrand.Link.written_name/2` and
    `private_relation/2`, which read a program's name back as its
    module wrote it;
  - `Argus.FlowLog.solve/3`, which runs a Herbrand program on FlowLog
    in one call over rows or a facts directory. `solve/3` answers and takes Herbrand's values, as
    `Herbrand.Reference.solve/3` does; rows as argus spells them are
    what `Argus.analyze/3` answers.

  `docs/herbrand/reference.md` is the reference,
  `docs/herbrand/semantics.md` says what a program means row for row,
  and `docs/herbrand/porting-from-souffle.md` how each Soufflé construct
  is spelled. Herbrand is 0.x: the `Herbrand` module's documentation
  says which modules are promised.
- **Union values in facts and stages.** `t:Argus.Schema.field_type/0`
  gains `{:value, type}`, `{:one_of, type}` and `:module_name`;
  `Argus.Schema.types/0`, `valued/0` and `closed/0` list the types, and
  `Argus.Values` writes and reads them. An extractor outside argus may
  declare union types of its own and hand values in its facts.
  `docs/design/union-values.md` has the design.
- **`Argus.Graph.extend/2`** gives a session extractors and stages of
  its own beside argus's.
- **`Argus.Sites`** is where an instruction is looked up. An
  instruction's ID is opaque past the extractors: `Argus.Findings.build/3`
  takes a program's table of instructions, and `build/2` reads each ID
  as it is spelled, as before.
- **`Argus.Transcript`**: a module's functions in a form that does not
  depend on where each stands in the module, which is what extraction
  reads.
- **`Argus.facts/3`** reads one fact relation of some modules through
  the query graph, values read: `Argus.facts([MyApp.Cache],
  :function_def)`.
- **`Argus.Facts.project/3`** and **`Argus.Graph.Relations.raw_rows/3`**
  ("Upgrading").
- New fact relations: `instr_at(id, func, index)`, where each call
  instruction stands in its function; `receive_marker`, the compiler's
  receive marker for the reference a call answers;
  `callback_return_opaque`, a callback's return that it did not build
  with a literal tag; `monitor_option`, a monitor's `tag:` and `alias:`;
  and the argument facts of `Argus.Extractors.Arguments` (`arg_term`,
  `arg_param`, `arg_result`, `arg_cells`, `arg_field`, `arg_element`,
  `arg_tuple`, `arg_row_key`, `apply_site`, `term_element`, `term_size`,
  `term_tail`, `term_fun`, `atom_name`, `integer_text`, `closure_param`,
  `closure_param_origin`, `runtime_module`).
- Tools for working on argus:
  - `mix argus.facts diff A B` compares two facts directories as their
    values spell, across a change of shape (`--renaming`,
    `--extractor`, `--only`);
  - `mix argus.changes` reports the programs whose plan, inputs or
    outputs moved since a commit;
  - `mix argus.coverage` reports, of a mutation run, which whole rules
    a scenario holds and which survive;
  - `dev/gate.sh` runs every check a branch's tip must pass, once, in
    one order, and is what CI calls;
  - `mix argus.corpus milestone` is `diff` over the checkouts that
    between them hold every kind of finding the corpus holds, and
    `mix argus.corpus diff` takes `--base REV`, `--allow-degraded` and
    `ARGUS_CORPUS_SETS`;
  - `mix argus.debug` shows a column that holds a value as its
    constructor's term, filters on it (`--where source='param("0")'`),
    and `capture` takes a rule module's name.
- A rule or a fact reads a module attribute as the constant it holds:
  `points = @quest_cost * count(done(who, quest))`, `fact cost("quest",
  @quest_cost)`. The value is the one the attribute has where the
  statement is written, as in the module's own Elixir, and is an
  integer, a float, a string or a boolean. An attribute that holds
  anything else (a list, an atom, a map), or that is not set there, is
  a `CompileError` that names it and what it holds. It was refused as
  "not a value a rule can compute".
- A rule's atom takes an expression as an argument where it binds:
  `level_xp(l + 1, next)` and `own_gap("Equip/" <> item, gap)` are the
  atom with a variable there and the equality that holds the variable
  to the expression (`level_xp(value, next)` and `value = l + 1`, the
  variable named for the field where the argument names one). A
  positive atom of a rule's body takes one, and so does an atom of an
  aggregate's body, which holds the equality inside the aggregate. The
  expression's variables are bound by other literals, and a rule that
  leaves one unbound is refused at the expression as it is written. A
  negated atom still takes none, since it binds no column to hold to
  the value (`H0610`), and its refusal says where the value is read
  from instead. These were refused with "bind the expression first".

### Changed

- **The rules are rule modules** (`Argus.Rules`, under
  `lib/argus/rules/`), linked and checked on every compile of argus
  (`Argus.Programs`, the `:herbrand` compiler). The `.dl` text an engine
  reads is written from them, one self-contained file for each analysis
  and each stage program (`Argus.Rules.tree/0`), carried in the code and
  unpacked beside the engine toolchain. No finding changes for this.
- **Ids are interned 128-bit values.** A union value, a list and a
  function are held by an engine as the first 128 bits of a SHA-256 of
  their contents, in a column type of its own that the engine interns.
  Two values are taken never to share an id
  (`docs/herbrand/semantics.md`, "Identity", states the chances).
- **The calls argus knows by name are tables of facts**, and what each
  means of a call is rules. The lists the extractors held (the calls
  that start a process, raise, read by a key, send, monitor, release a
  handle, take TLS options, run a command and the rest) are facts of
  rule modules under `Argus.Rules.Clientlib` (`ApiTables`,
  `SocketTables`, `EffectTables`, `StartTables`, `ProcessTables`,
  `RaiseTables`, `KeyedReads` and their like), which a package extends
  by stating facts of the same relations. Host code that asks the same
  questions is generated from them (`Argus.Apis`, `Argus.Tables`,
  `Argus.EffectModel`, `Argus.Starts`, `Argus.Raises`).
- **A stage between stage 0 and points-to**, the arguments stage
  (`Argus.Rules.Arguments`), derives what a call is and what it hands
  its callee from the argument facts and those tables. An edit that
  moves the inputs of stage 0 or of this stage alone solves that one
  alone.
- **A helper handed one term by every caller is read with that term.**
  A parameter of a function the module neither exports nor makes a fun
  of, where every call hands the same term, is that term to the
  extractors (`Argus.Extractor.Handed`): a server started by `defp
  start(module, arg), do: GenServer.start_link(module, arg)` is the
  module its one caller names, and a decode's, a socket's or an rpc's
  options spelled by the caller are the call's. A pid every caller
  hands as `self()` is the function's own process. Findings appear at
  calls made through such helpers, and a finding that named the caller
  who spells a table's or a server's name names the helper that uses it
  when every caller spells the same name.
- **A helper that only forwards, or only answers, is read where it is
  called.** A private function whose whole body places its arguments and
  constants and makes one tail call of another module's function (`defp
  ask(server, request), do: GenServer.call(server, request, 5_000)`),
  or runs one straight line with no call and returns (`defp options, do:
  [verify: :verify_none]`, `defp timer(state), do: Map.fetch!(state,
  :timer)`), is read by every extractor and rule as the compiler would
  leave it inlined (`Argus.Pipeline.Forwarders`): its callers hold its
  code. What turned on the place (under a `try`, before the
  acknowledgement, in `init/1`, beside the monitor of its answer, in the
  options a connect is handed) is decided at each caller,
  and a finding that stood at such a helper stands at its caller, at the
  caller's line, once for the call however many callers are reported for
  it. "Private helpers read at their callers", under "Upgrading", says
  what a reader of facts sees.
- **A request's tag is read off the argument facts too**, so a GenServer
  call whose request the compiler builds first and swaps into place (a
  closure over the server, `def fetch(key, server)`) is put down to its
  server's clause by every analysis that reads requests.
- **Raises and exits are read alike by every walk.** `erlang:error/3`
  (what Elixir compiles `raise` to) and `erlang:nif_error/2` raise;
  `erlang:exit/2` sends a signal and returns; an `exit/2` or a `link/1`
  at a literal atom, which the VM refuses, is no signal and no link. A
  handler raises again only where it raises what it caught under the
  class it caught it as: `catch :exit, reason -> raise MyError,
  inspect(reason)` and a `rescue` that raises a clearer exception are
  catches.
- **A monitor's options are read.** `Process.monitor/2` and
  `:erlang.monitor/3` are monitors to every analysis; with `tag: t` the
  message `{t, ref, ...}` is the monitor's `:DOWN`, and with `alias:
  :reply_demonitor` a receive that takes a message carrying the
  reference releases it. A monitor whose options are not one literal
  list is reported by neither `mailbox` finding.
- **The result of every remote procedure call is followed** (`:erpc`'s
  calls and `:rpc.nb_yield/2` among them), a `try` around any
  synchronous call or rpc is recorded, a `GenStage.call`'s answer is the
  stage's reply, and a `GenStage` call or cast at a `nil` process fails
  as the other behaviours' do.
- **`Task.Supervisor.async/5`, `async_nolink/5` and `start_child/5`**
  (options after an MFA) are process starts: the task's body is read and
  its handle followed.
- **`ARGUS_NO_CACHE`** holds for a program written with no store named
  (`Argus.FactsDir.run_rules/3`, `input_relations/2`): it is written in
  a temporary store that goes with the call.
- **Why an analysis did not run is said in words.** Every reason a
  solve's path answers has a description
  (`Argus.FlowLog.describe_error/1`); none falls back to an inspected
  term.
- **`mix argus.corpus diff`** compares whole findings: one whose detail,
  help or related frames changed is listed, and a degraded analysis or a
  missing baseline fails the task.
- **`argus gc`** also removes the written programs of rule modules no
  run used for a week.
- `Herbrand.FlowLog.prepare/1` takes what `Herbrand.solve/3` takes: a
  rule module, a program module, a linked program or a program built as
  data, as well as an elaborated one. It checks what is not checked and
  answers `{:error, diagnostics}` for a program the checker refuses,
  where it raised `ArgumentError` and said to check first. The check is
  the one an engine's program needs (`interface: true`, where
  `solve/3`'s reference engine checks without), and `prepare/2` takes
  the check's options for a host that asks otherwise. A program a pass
  refuses is still `{:error, {:unlowered, message}}`.

### Removed

- `priv/dl` and every `.dl` library file (`base.dl`, `layer2.dl`,
  `priors.dl`, `project.dl`, `clientlib/*.dl`, an analysis's parts). The
  tree `Argus.RuleTree.root/0` names holds one file for each program and
  nothing to include.
- `Argus.Dirs.dl/0`, `mix argus.gen.dl`, `mix argus.pins` and the
  extractors `Argus.Extractors.ApiCalls`, `Sockets`, `CallArgs` and
  `Purity` ("Upgrading" names what replaces each).
- `c:Argus.Analysis.rules_file/0`. An analysis names its rule module
  (`rules/0`), and a built-in's file is found from it
  (`Argus.Rules.path/1`).
- The values stage's `values_mode` and `arg_complete`, and `branch`'s
  third column.
- The rule arms for calls the Elixir compiler rewrites
  (`Process.monitor/1,2`, `Process.link/1`, `Process.send/3`,
  `Port.open/2`, `Port.connect/2`): the rules read the `:erlang` calls
  they compile to. A module in another language that calls Elixir's
  wrapper by that name is no longer read as the `:erlang` call is.

### Fixed

Each changes what is reported. Most were found by generated scenarios
and by relations between the fixtures, and each has a fixture pair.

- `mailbox`: `timer_cancel_without_flush` is reported for a watchdog
  `init/1` arms with a tuple (`{:watchdog, :init}`) and cancels without
  a flush, where a `handle_info/2` clause takes the tuple by its first
  element. Only an atom message's clause was found.
- A program past the points-to budget (the field-insensitive pass)
  resolves a server's state that is a start's own `{:ok, pid}`, handed
  on by `init/1`, as the full stage does: a call a callback makes to
  that state has its target.
- A handler clause that names a reason and tests no class (Erlang's
  `catch _:{noproc, _}`, Elixir's `catch _kind, :badarg`) is read as a
  clause of each class it takes. It was read by no rule that asked for
  an exit's or an error's tag, so: `failure` (`unchecked_result`, the
  escaping raises) and `races` (`registry_race`) take such a clause for
  `:badarg` as a handler; `shutdown` (`teardown_touches_sibling`) takes
  one for `{:noproc, _}` as a guard; `blocking` reports
  `partial_noproc_catch` where such a clause names `{:noproc, _}` and no
  stop of the peer's own; and `failure` reports `erpc_transport` where
  one unwraps `{:exception, _, _}` with no clause for `{:erpc, _}`.
- `blocking`:
  - A hand-off server that may answer in the handler is a bottleneck: a
    `handle_call/3` clause that returns what a fun it is handed answers,
    or a term read from the state, no longer counts as deferring every
    reply.
  - `call_chain` (`budget`) follows a task awaited with no bound, and
    `partial_noproc_catch` is reported where the guarded call is in an
    arm that raises.
  - `unbounded_wait` (`socket`) is reported for `:gen_tcp.connect/2`,
    which takes a socket address and its options and waits for ever.
  - `:gen_tcp.connect/3` is read as either of its forms. A
    `connect(socket_address, options, timeout)` waits as long as its
    third argument says, so `unbounded_wait` is no longer reported for
    one with a timeout, and its options are its second argument, so an
    active socket's close is reported (`unhandled_info`). A call no
    argument tells the form of is a `connect(address, port, options)`,
    as before.
- `coupling`:
  - `sibling_dependency` (`cached_pid`) knows a sibling by the name its
    own start registers (`GenServer.start_link(__MODULE__, arg, name:
    :bus)`), and follows a kept pid into a helper of the handler's
    module.
  - `dual_restart_authority` is reported where the `:DOWN` clause
    follows a clause for a wider tuple.
  - `sibling_dependency` (`restart_isolation`) no longer reports a
    server that registers again in code its handler runs whatever the
    message (a catch-all clause, a handler of one clause), where the
    handler has no clause of its own for the `:DOWN` or for the request
    the restarted sibling makes it.
  - Nor a server the restarted sibling tells with a message it computes
    (`GenServer.cast(owner, Keyword.get(opts, :news))`), where every
    clause of the server's handler registers again.
- `effects`: `effect_in_context` follows a transaction's body through a
  wrapper that hands its own parameter to `transaction/1,2`.
- `exposure`:
  - A socket upgraded with `:ssl.connect/2` is a TLS connect: its
    `verify: :verify_none` is reported (`disables_verification`)
    whatever another connection of the module verifies, and its options
    are read as the longer arities' are.
  - A `verify_none` merged into a listener's options with
    `Keyword.merge/3` or `Map.merge/3` is the server's, which asks its
    clients for no certificate: `disables_verification` is no longer
    reported for it, as it is not through the arities that take no fun.
- `failure`:
  - A dropped answer is noted (the facts `ignored_error_result` and
    `result_lost`) at every arity of the calls whose result is to be
    checked (`Agent.start/3,4`, `File.open/3`, `File.read` and
    `:file.read_file` with options, `:file.write_file/3`,
    `:gen_tcp.connect/2`). The finding that reads them is `startup`'s
    `ignored_start_result`, for a start: it is reported for
    `Agent.start/3,4` and `Agent.start_link/3,4`.
  - `rpc_undefined` is reported for an `rpc:multicall/4` to a function
    its module does not define.
  - A guard around `GenServer.stop/2` or a monitor taken with options is
    a guard of a peer's failure, and a cleanup that closes a port with
    `Port.close/1` is a release, not code that can raise.
  - `unhandled_failure` is no longer reported for taking the pair of
    `:rpc.multicall` apart: it never answers `{:badrpc, _}`.
  - `unhandled_failure` (`erpc_transport`) is reported for a rescue
    around `:erpc.call/2,3`, the arities that take a fun.
  - A catch-all around `:file.delete/2` alone guards a release, as one
    around `:file.delete/1` does, and `unhandled_failure` is reported a
    step down for it.
  - `resource_dropped` is reported for a socket opened with
    `:gen_tcp.connect/2` or `:socket.open/1`, and for one handed to
    `:socket.getopt/3`, `:socket.setopt/4` or `:inet.send/2` and then
    dropped: each leaves the socket its opener's to close.
  - `rpc_undefined` is reported at the caller of a wrapper that hands
    its parameters to `:rpc.multicall/3`.
  - `orphan_process` (`exit`) is reported for an exit signal sent with
    `:erlang.exit/3`, and a spawn its caller links to with
    `:erlang.link/2` is watched, so it is no orphan.
  - `unchecked_result` (`whereis`) is no longer reported for a lookup
    compared with what a spawn with options (`Process.spawn/2,4`,
    `:erlang.spawn_opt/2..5`) or `node/1` answers, which is never `nil`.
  - `unhandled_failure` is no longer reported for a catch-all around
    `:erlang.exit/3`, `:erlang.link/2` or `:gen.stop/1,3` alone: what it
    takes is the other process's failure.
- `mailbox`:
  - `unhandled_info` is reported for the `:EXIT` of a process a server
    that traps exits links to with `:erlang.link/2`.
  - `unhandled_info` (`socket`) is reported for the close of a socket
    connected active with `:gen_tcp.connect/2`.
  - `unhandled_info` is reported where a `:DOWN` is flushed on one of
    two paths only, and where the one receive in the server's own code
    waits for another message. It is no longer reported for a timer or
    a send whose message is an element of another call's answer.
  - `repeated_subscription` is reported for a subscription behind a
    test of a state field against atoms whose clause hands the state
    back as it came, spelled in the clause as from a closure.
  - `timer_loop_rearmed`, `timer_cancel_without_flush` and a timer's
    unhandled message are reported through a helper that arms the timer
    for the pid it is handed, where every caller hands `self()`.
    `timer_loop_rearmed` is reported where the reference is stored by a
    put that is a function's last expression, and not for a loop whose
    references are kept in a map under a computed key.
    A timer's reference is followed past a call it is no argument of
    (`ref = Process.send_after(...)`, a log line, then `%{state | timer:
    ref}`, in the storing function or in a helper that answers it):
    the timer's findings are reported there, where the reference was
    read as going nowhere known.
  - `reply_defect` (`dropped_from`) is reported where one branch after
    the clause's first call returns `{:noreply, state}` without `from`
    and a sibling keeps it.
  - A linked task whose body calls the resolver with a timeout
    (`:inet.getaddr/3`, `getaddrs/3`, `gethostbyname/3`,
    `gethostbyaddr/2`) or `Exception.normalize/2` is not read as one
    that can exit abnormally for that call, as the shorter arities are
    not.
  - `monitor_leak` follows a monitor taken in a one-line helper into the
    caller's wait for its `:DOWN` (kind `wait`), and no longer reports
    a clause that drops a monitor's record where a closure it hands to a
    call demonitors.
  - A clause for a message a wrapper broadcasts from a task runs again
    each time another process broadcasts; it was taken to run once.
  - A task's reply taken by a clause for the reference the state holds,
    `handle_info({ref, result}, %{ref: ref} = state)`, as the
    documentation of `Task.Supervisor.async_nolink/3` spells it, is a
    reply taken: such a server was reported for the reply
    (`unhandled_info`) and for a task it never awaits
    (`task_result_defect`), a clause being read as a reply's only where
    it tests `is_reference`.
  - A message a server sends itself is taken by a clause whose head is
    the whole literal (`handle_info({:loaded, :defaults}, state)`), as
    a timer's message was: `unhandled_info` was reported for it.
  - A cast through `{:via, Registry, key}`, or to another module's
    name, is no cast to the caster's own server: `reply_defect`
    (`unhandled_tag`) was reported where the caster's module has no
    clause for the request, as it was not for a call.
  - `timer_cancel_without_flush` is not reported where the reference
    is handed down two helpers and the callback flushes after the
    first returns: the helper in the middle, which only passes the
    reference on, was asked for a flush of its own.
- `races`:
  - `registry_race` is reported for a lookup followed by
    `:supervisor.start_child/2`, and for a lookup of the name a
    `DynamicSupervisor.start_link/1,3` then claims. It is no longer
    reported for `Supervisor.start_link(module, init_arg)` where the
    init argument holds a `name:`: that names no process.
  - `ets_check_then_act` is reported where a helper handed the table
    makes the lookup or the insert, and at the earliest read where
    several reads decide a write at one rank (by function and index,
    not by the IDs' text).
  - An ETS operation whose table is known only as the field it is read
    from is given another module's table only where its module makes
    that table or reads one from the field. A claim in a module that
    merely has a field of the same name is no longer a race on another
    module's public table.
  - A task started in a `handle_call/3` clause that is asked for only
    by `:gen_server.send_request`, `multi_call` or `abcast` is followed.
  - A row a process keeps under its own pid is apart from a row under a
    tuple key: a rival that writes `{self(), ...}` rows no longer makes
    a pair keyed by a tuple an `ets_check_then_act`. Held by a generated
    scenario (`row_rival`).
  - `ets_publish_order` is reported where the reader is a private
    function whose key an export hands it at another position than the
    export takes it (`def fetch(opts, id), do: get(id, opts)`). The
    key's open origin was filed under the caller's parameter, and met
    the reader only where the two positions were the same. Held by a
    generated scenario (`published_read`) in place of a fixture pair.
  - A check and an act on a process's own row (`self()` as the key)
    meet where they are in two functions: `ets_missing_row` and the
    other check-then-act findings were reported for such a pair only
    where one function held both. Held by a generated scenario
    (`row_missing`).
  - A check and an act under a key their function builds meet where
    the key is handed to a helper that holds one of them, or to two
    that hold both (a rate limiter's `full_key = {key, window(scale)}`
    looked up by `read_row(full_key)` and inserted under): `ets_check_then_act`
    and the other check-then-act findings were reported for such a
    pair only where one function held the lookup and the write. A
    callee's key that is its parameter was translated to the caller's
    parameter, a literal, a field or an element, and to no value the
    caller made. Helpers handed two keys the function builds are no
    pair. Held by a generated scenario (`row_harm`) and a fixture's
    twins.
  - A start's `name:` option is read where the compiler swaps the
    options into place, as it does after a fun
    (`Agent.start_link(fn -> %{} end, name: name)` in a helper): the
    lookup-then-start race was not reported there, the name being
    taken for one the code does not show.
  - `ets_publish_order` is reported where the reader's key is read out
    of a persistent term, the environment or the configuration: such a
    value is made of no argument of its read, and had no origin to
    call open.
  - `ets_check_then_act` (`minted`) is reported where the minted value
    is written by a helper it is handed to, and the function that
    mints it answers with it.
  - `mnesia_check_then_act` inside a dirty activity
    (`:mnesia.async_dirty/1`): a claim and a record taken are reported
    where what the read decided leaves by the activity's answer, and a
    record a plain `:mnesia.read/1,2,3` found names its table and key
    where it is written back, as one `dirty_read` found does, so a
    counting rival inside an activity is one.
- `shutdown`:
  - `kills_monitored_child` is reported for a monitored process stopped
    with `Agent.stop`, `:gen_server.stop`, `:gen_statem.stop`,
    `:proc_lib.stop` or `:supervisor.terminate_child`, and not where the
    monitor is released in a helper beside the one that stops the
    process.
  - `unhandled_exit_signal` is no longer reported for a server whose
    `trap_exit` is set in a helper that a spawned closure calls.
- `startup`: `unbounded_effect_in_init` is no longer reported (`recv`)
  for a socket read after `:proc_lib.init_ack` in the acknowledging
  function, and is reported (`connect`) where the module's only deferral
  never connects again. A UDP socket opened in `init/1`
  (`:gen_udp.open`) is no connect: it reaches no service.
- `state_machine`:
  - `unreachable_state` takes a state with no way in for a possible
    first state, where `init/1` computes the first, also in a machine
    whose transitions all go through a helper handed its target.
  - `terminal_without_stop` reads a state function's bare `:stop` as the
    machine stopped.
- `structure`: `supervisor_registered_as_worker` and
  `own_spec_registered_as_worker` count a module that is a
  `DynamicSupervisor` as a supervisor.
- `unsafe_input`:
  - `Code.eval_string/1,2,3` and `Code.compile_string/1,2` handed a
    literal string are no code execution sink.
  - `compressed_etf_from_input` is no longer reported at the caller of a
    private delegate whose decode is itself reported as unsafe, and a
    decode's delegate is one whichever of its parameters holds the
    bytes.
  - `Ash.Helpers.non_executable_binary_to_term/1,2` is a validating
    decoder, as Plug.Crypto's is.
  - `System.cmd("mksh", ["-c", script])` and the same with `yash` run
    what their arguments say.
  - A sink is no longer fed by "the request" for a verified cookie read
    with `Map.fetch!/2`; the route of a sink a controller action holds
    itself, and of a code or command sink, is reported.
  - A file read whole with options (`:file.read_file/2`, and
    `File.read/2` and `File.read!/2` under Elixir 1.20) is read as the
    shorter arity is: a decode of one at a literal path is
    `fixed_file_decode`, and an upload's file name joined into the path
    one is handed is `upload_filename_path_traversal`.
  - A function handed by name to `Enum.find/3`, `Enum.sort_by/3` or
    `Enum.group_by/3` is called on each element, for every analysis
    that reads call sites, and the keys `Enum.group_by/3` answers carry
    what its key fun returns.
  - A request's data is followed (`sink_reachable`, `fed`) through
    `:lists.zip/3`, `Stream.into/2,3`, `Keyword.new/1`,
    `Keyword.put_new/3`, `Keyword.merge/3`, `Keyword.update/4`,
    `struct/1` and `struct!/1`. A slice of a bounded binary
    (`:erlang.binary_to_list/3`) is bounded, so an atom made of one is
    no longer reported.
  - A MAC that goes through `:base64.encode/2` or `:base64.decode/2`
    before its constant-time compare gates the decode
    (`secret_gated_decode`).
- A dropped `GenServer.stop/1,2,3` is no longer noted as an ignored
  result (`ignored_error_result`, `result_lost`), nor counted as an
  unread call (`ignored_result_unknown_api`): a stop answers `:ok` or
  exits. No finding read it.
- The tables of calls drop the rows that named no function a compiler
  writes a call to. Gone are `File.rename/3` and `File.rename!/3`,
  `:erlang.cancel_timer/3`, `:gen_server.stop/2`, `:erlang.spawn/5`,
  `:erlang.spawn_link/5`, `:erlang.spawn_monitor/5`,
  `:erlang.spawn_opt/1`, `:lists.sublist/1`, `:logger.warn`,
  `:filename.find_src`, and the removed `:crypto.hmac/3,4` and `:pg2`.
  None matched a call, so nothing reported moves.
- `Node.monitor/3` is a node operation (`node_operation`), as
  `Node.monitor/2` is. No finding reads a monitor of a node.
- `PartitionSupervisor.stop/1,2,3` is a wait on the supervisor it names
  (`supervisor_call`), as the other supervisors' stops are.
- `Supervisor.start_link/2` handed a callback module is followed to the
  process it starts (`process_start`), as `Supervisor.start_link/3` is.
- A spawn that takes a node first or options last
  (`:erlang.spawn_opt/3,5`, `:proc_lib.spawn/2,4`,
  `:proc_lib.spawn_link/2,4`, `:proc_lib.spawn_opt/2,3,5`) starts a
  process (`process_start`) where what it runs is not known, a fun the
  function is handed or an argument list of no known length: a monitor
  or a link of what it answers watches that process, and
  `orphan_process` is no longer reported for it.
- A fun handed to `:timer.apply_after/2,3`, `:timer.apply_interval/2,3`
  or `:timer.apply_repeatedly/2,3` runs in a process of its own
  (`process_start`), as the MFA of the longer arity does. Its writes
  race with the arming process's (`ets_check_then_act` and the other
  `races` kinds are reported), and what it does is no longer read as
  the arming callback's: a `trap_exit` it sets
  (`unhandled_exit_signal`) or a receive it waits in
  (`receive_in_callback`).
- A state a `gen_statem` helper is handed as a constant and builds its
  transition with is read as the state: a tuple's element that holds one
  atom or integer on every path is that constant to the readers of what
  a function returns.
- TLS options are read through the copies between the list and the
  call, so `:ssl.connect(host, 443, [])` and a list another argument's
  shuffle places are read, where only a literal moved into the call's
  own register was.
- A shared store or key named at two sites by the same pure call of one
  value and constants (`Keyword.get(opts, :name, :cache)`) is one
  store: a claim whose check and mark each computed the name was missed.
- A fun handed to `Task.start/1` and also to a call that may run it is
  no longer taken to run only in the task.
- A module with no Docs chunk at a path longer than 255 characters
  extracts cleanly on OTP 28, where every such module was an extraction
  error. An Erlang module named `tr` is extracted.
- Under `ARGUS_NO_CACHE`, `mix argus`, the `:argus` compiler and the
  escript read and write no manifest; they wrote one that named entries
  of a temporary store the run had removed.
- `mix argus`, the `:argus` compiler and the escript say when an
  analysis's finding builder raised on a row: a `builder_crashed` notice
  names the analysis and the first row, and the run exits 3, as it
  does for an analysis that degraded. The row was shown with its raw
  columns and nothing said why; `Argus.run_analyses/2` already answered
  it in `degraded`. Both now make one run (`Argus.Run.Core`), and
  `Argus.Driver.Result` carries the rows as `failures`.
- `Argus.FactsDir.extract/3` leaves no half-written directory
  behind when a stage fails.
- `mix argus.flowlog facts` refuses a directory that holds more than
  facts, `mix argus.priors` refuses an option it does not have, and
  `mix argus.corpus accept` fails where a checkout kept its old
  baseline.
- An extractor that writes a value with a constructor its type does not
  declare (a name the type has none of, or another number of fields)
  raises out of the run, naming the relation, the column and the value.
  It was recorded as an extraction error of every module the extractor
  read, a notice each and no rows, though no module's content causes
  it. An extractor that raises on a module, or hands a term that is no
  value at all, is still that module's extraction error.
- `mailbox`, "A {:call, from} clause never replies" (#18):
  - A `gen_statem` call that falls to a clause testing nothing
    (`handle_event(_type, _event, _state, _data)`, a state's last
    `state(_type, _event, _data)`) is placed at that clause, and the
    finding names its head. It was placed at the function's first line,
    which in `handle_event_function` mode is whichever clause was
    written first, and worded as "a clause that takes any call", so it
    read as a report of a clause that answers. The head is read from the
    module's debug information, by an extractor that is handed the beam
    (the new fact `untested_clause(func, head)`, and `reply_defect`'s tag
    is `_`, a space and the head); a module without it keeps the
    function's place and says the clause is another.
  - A clause named by a literal of its head (`:draining`) is looked for
    among the lines that head a clause. The first line that spelled the
    literal was taken, which is often the body of the clause before.
  - `from` captured by a fun (a reply sent from a spawned process), kept
    in a field of an Erlang record (`Data#data{from = From}`) or handed
    to a fun that is called is kept, and its clause is not reported.
    `from` and the event are followed through every copy, and a test on
    what a call answered into the event type's register is the clause's
    own, both of whose arms are read.
- `mailbox`, three cases its generated shapes listed:
  - `repeated_subscription` is not reported for a subscription a fun
    makes (`Enum.each(state.topics, fn topic -> subscribe(topic) end)`)
    under a test of the callback's state: a call that is handed a fun
    the function builds is decided by a parameter as a call into the
    program is (`param_decided`).
  - `timer_cancel_without_flush` is reported where the timer is armed
    under a helper that holds the reference across other work before it
    returns it (`ref = schedule(); log(); ref`): `returns_call` has a
    row for a result returned after it waited in a stack slot, where it
    had one for a tail call and for a call just before the return.
  - `timer_loop_rearmed` is not reported where the request cancels the
    kept timer two helpers down (`cleanup(state)`, which calls
    `release(state)`, which cancels) before it arms. A helper that
    reaches the cancel on one branch alone is still no cancel.
- `unsafe_input`, a request's children under a supervisor with no
  `max_children` (#19):
  - The finding is not reported where every path from the request to
    the start passes an admission control: a count compared with a
    bound with the start below it (a `:counters` or `:atomics` cell, an
    ETS counter or a table's size, a supervisor's count of its
    children, a registry's count), a `Semaphore.acquire/2` that
    answered true, a fun run under a pool's worker
    (`:poolboy.transaction/2,3`, `NimblePool.checkout!/3,4`,
    `Semaphore.call/3`, `:jobs.run/2`), or the answer of a function of
    the program that gives it only on the admitting side of such a
    count (`case Limiter.admit() do :ok -> start ... end`). The control
    is read in the function that starts or around a call on the way to
    it; a control on one of two paths admits nothing, and neither does
    one asked once above a loop that starts a child for each element.
  - Where it is reported, it says what was established: the title is
    "Request starts children under a supervisor with no child limit"
    (it was "Dynamic supervisor starts children without limit, on
    request"), and the detail says that the supervisor sets no
    `max_children`, that no admission control of a kind argus reads was
    found on some path, and that a limit of another kind (a rate
    limiter, a limiter process, a bound outside the program) was not
    evaluated. It is a warning, where it was an error: what it names
    is a place to look, since a limit argus did not evaluate may bound
    the starts. A build under the default `fail_on: :error` no longer
    fails on it; `fail_on: :warning` still does. The kind is unchanged;
    whatever matches findings by title or severity (a baseline, a script
    over the JSON report) sees the new ones.
  - New facts, of `Argus.Extractors.Admission`: `admitted_start`,
    `admitted_call`, `admitted_start_if`, `admitted_call_if` and
    `admits_by_answer`, with the closed type `admission_control`. A
    facts directory is of format 14.
- `Herbrand.explain("H0610")` said to bind a computed value first and
  give the atom the variable, which is the rule the code refuses. It
  says what does work (a relation that holds the value as a column for
  a negated atom, the expression as the atom's argument for an
  aggregate), and shows a program at fault and put right, which it said
  no rule module could show.

## 0.25.0 — 2026-10-22

### Upgrading

- The fact relations, their columns and the points-to stage's vocabulary
  are renamed, with no aliases: this touches a custom Datalog program
  (`{:custom, path}`) and code reading the rows of `Argus.analyze/3`.
  The report, its JSON, finding titles and the configuration are
  unchanged. `docs/glossary.md` defines the new words.
  - Abbreviations are spelled out in relation and column names: `recv`,
    `dep`, `op`, `dict`, `sup`, `opts`, `msg`, `sel` and `alloc` are
    `receive`, `dependency`, `operation`, `dictionary`, `supervisor`,
    `options`, `message`, `selector` and `allocation` (`ets_op` is
    `ets_operation`, `table_alloc` `table_allocation`, `send_msg`
    `send_message`); columns `proc`, `src`, `obj`, `lit`, `cnt` and `n`
    are `process`, `source`, `term`, `literal` and `count`. Layer 1's
    columns, and `func`, `mod`, `id`, `pos`, `arg` and `param`, stay.
  - Points-to uses the literature's words: a source is a variable and a
    leaf an object. `source_pts`, `field_pts`, `param_pts` and
    `returns_pts` are `var_points_to`, `field_points_to`,
    `param_points_to` and `return_points_to`; `process_*_source` and
    `task_op_source` are `process_*_var` and `task_operation_var`;
    `value_object`, `value_field`, `value_load`, `value_base`,
    `value_sets`, `value_arg`, `value_return`, `value_result` and
    `value_escape` are `term_allocation`, `field_store`, `field_load`,
    `term_update_base`, `term_update_overwrites`, `call_arg_var`,
    `return_var`, `call_result_var` and `unmodeled_use`. A variable's
    kind `obj` is `term`, `proc` `process` and `dict` `dictionary`; the
    columns `src_kind` and `src` are `var_kind` and `var`.
  - The stage's modes are `full`, `selective` and `field_insensitive`
    (were exact, bounded and coarse); `points_to_bounded.dl` is
    `points_to_selective.dl`; a pervasive leaf is a hub object
    (`hub_object`, `clientlib/hub_objects.dl`).
  - The races findings `ets_check_act` and `mnesia_check_act` are
    `ets_check_then_act` and `mnesia_check_then_act`.
  - calls.dl's `resolved_arg` is gone: read the values stage's
    `param_value`.
- The first run after upgrading extracts the modules again: their producers
  and relations changed.

### Added

- `ignore: [findings: [{analysis, module_or_mfa}]]` leaves one analysis's
  findings in a module or a function out of the report (a set names its
  members, as in `severity:`), covering the funs and comprehensions
  written in the function; the module's facts still feed every analysis.
  Every finding ends with the entry that ignores it, spelled for mix.exs
  or rebar.config, and a run warns of an entry that matched none of its
  analysis's findings (unless that analysis, or one of a set's, did not
  run or degraded).
- `shutdown` reports an external program a killed task leaves running
  (`orphaned_os_process`): a task running `System.cmd`, `:os.cmd` or a
  port, killed with `Task.shutdown` or an exit signal. Closing the port
  does not stop the program. An exit signal of reason `:normal`, which
  stops no process that does not trap exits, kills nothing here, nor in
  `failure`'s orphaned processes and `races`' deletes after a kill.
- A values stage (`priv/dl/values.dl`): which literals each parameter may
  hold through any chain of callers, which call spells each
  (`param_origin`), and whether the set is complete. Timer messages, ETS
  and Mnesia table names, a wrapper's call target, a state machine
  helper's target state, a stored timer's message and an `:infinity`
  socket timeout's caller read it, so each follows any depth of wrappers
  and every argument position, not the first four. Past its budget it
  publishes no value, and a notice says so.
- A third points-to program, `points_to_field_insensitive.dl`, for a
  program that outgrows even the selective stage: it resolves every
  object field-insensitively, and the notice says any finding about a
  process may be a false alarm.
- `unsafe_input`:
  - `Code.eval_quoted`, `compile_quoted` and `:erl_eval` are code sinks,
    and a code sink a caller's data decides is "Dynamic code execution of
    a caller's input", an error, listing the exports that feed it
    (`code_caller_export`).
  - A process reading an active raw TCP, UDP or SSL socket in
    `handle_info/2`, or an acceptor pool's handler, takes an outside
    party's bytes (libcluster's gossip strategy).
  - A sink run on each element (`Enum.map(names, &String.to_atom/1)`) is
    a call of it; so is any function handed by name to such a call, for
    every analysis that reads call sites.
  - A message sent to a server reaches its `handle_info/2`, and a
    client's call reaches the server that call reaches, not every server
    the function names.
  - A decode reached only past a constant-time compare of a MAC digest
    the function computes is `secret_gated_decode`, a warning, not the
    error; a checksum or a CSRF token compared so is no gate.
  - A decode of a file at a literal path is `fixed_file_decode`, at the
    deserialization's own severity, naming who can write that path
    (`/tmp` and other shared directories are called out).
- `races` follows `GenServer.whereis/1` as a name lookup, and takes a
  `Registry.lookup` compared with `[]` for a check.
- `Argus.analyze/3` and its kin take `dependencies: [module]`, and `mix
  argus` with `include_deps` says which analyzed modules are a fetched
  dependency's (layer 4 of the schema, `dependency_module`). An umbrella
  child's siblings are the program's own.
- `docs/glossary.md` defines the terms the code, rules and docs use.
- New layer-2 relations (schema shape change): `call_arg_untracked`,
  `error_branch_call`, `exit_reason`, `field_load_match`, `option_value`, `release_function`,
  `rescue_returns_error`, `send_arg_param`, `statem_enter_stops`,
  `statem_target_param`, `try_pure_runtime`, `try_release_call`,
  `try_releases` and `verification_gated`. `decoded_origin` gains a
  `path` column and a `file` origin; `socket_active`'s mode may be
  `dynamic_active`.

### Fixed

- `shutdown` no longer reports a LiveView, LiveComponent or channel
  handing work to a pool of an application of the program's own, an
  umbrella's other children included, nor misses an application whose
  `start/2` lists its children itself. A pool no application roots, or a
  fetched library's application's, is still reported, once per start with
  every process making it as a related frame.
- `mailbox`:
  - A target the selective stage resolves field-insensitively is a
    server a message reaches only when every process it may be is one of
    that module's servers (ex_mcp: 659 findings to 26). A send reaches a
    spawned loop only when every target is that loop.
  - An unanswered `{:call, from}` in a gen_statem is placed at the clause
    that takes the call (a catch-all included), one finding per clause.
    A state whose every enter call stops is not reported, unless the
    stop depends on a map key the data may lack.
  - A periodic timer loop that re-arms only while it has work is
    reported again where another callback arms it beside the running
    one (sequin#371's producer, re-armed only while demand remains),
    which 0.24.0 missed. A re-arm reached only once a value matched
    `:error` or `{:error, _}` is a retry, not a loop; a second arm whose
    helper does nothing while the loop's timer is held (`when
    is_reference(ref)`) arms no second loop; and a shared arming helper
    arms, on each path, the message that path hands it.
- Points-to holds its budget on more programs, and so more analyses
  report: a term a helper builds is each keeping call's own; a match's
  shape filters the tuples an element read or a later read takes in; a
  keyword or map lookup under a literal key reads that key alone; an
  update copies fields only from a base of its own kind; a literal name
  points to the process registered under it, kept in a field, in state
  or in the process dictionary. On ex_mcp the full stage holds 120,000
  field rows and solves in 4 seconds (2.3 million and a minute before);
  on Phoenix LiveView 102,000 (566,000, over budget).
- `unsafe_input` no longer reports:
  - a value a raising validator accepted (`validate!(role);
    String.to_atom(role)`);
  - a callback the build runs (template engines, Mix SCMs, tasks and
    compilers, `@on_definition` and `__after_compile__` hooks), and such
    a module is tooling for every analysis;
  - a request starting tasks under a `Task.Supervisor` whose child spec
    caps them;
  - a map's field as an option's value.
- `effects` counts a task a transaction waits on, by its handle, as part
  of the transaction, and no other task started beside it.
- `state_machine` follows a helper building `{:next_state, target, ...}`
  from its parameter, so one such helper no longer turns
  `unreachable_state` off for the module.
- `failure`: a catch-all around a runtime call handed a fun is not taken
  for one around pure runtime calls.
- `coupling` calls a pid cached only where `init` keeps a lookup's answer
  in the field the call reads.
- `tls`: a comparison against `:verify_none`, or one naming both modes,
  sets no verify mode.
- A timer armed through an exported helper may carry any message, so a
  flush waiting for another is not reported as hanging.
- In an umbrella, a child's findings come under its `==> app` header.

### Changed

- `failure` reports a catch-all at info where its `try` only releases a
  resource (a runtime close, delete or cancel, or a function named for
  one whose heads cannot fail) or its handler returns an error value
  around pure runtime calls alone.
- `unsafe_input` reports an atom made of an option's value (a
  `{key, value}` entry matched by key, or a `proplists` or `Keyword`
  lookup under a literal key) at info, its source `option`.
- The points-to notices call hubs objects: "hub objects (processes or
  tables)".

## 0.24.0 — 2026-10-15

### Removed

- The `@pure` purity contracts: `use Argus.Purity`, `@pure true`, and the
  verified, violated and unprovable checks with their findings
  (`purity_verified`, `purity_unprovable`, `impure_closure_to_pure`, and
  `effect_in_context` with `context=pure_contract`). They were an
  experiment: on argus itself they made 21 of 58 findings, none a real
  violation. The `effects` analysis and the `:effects` set remain, and
  check only effects inside transactions.
- Upgrade: delete `use Argus.Purity` and every `@pure true`; `use
  Argus.Purity` no longer compiles. A configuration naming `:purity`,
  `:purity_verified`, `:purity_unprovable`, `:purity_violated` or
  `:impure_closure_to_pure` fails, saying the checks were removed.
- The `pure_contract` and `port_open` relations. `effect_in_context` keeps
  its columns; its `context` is always `transaction`.
  `Argus.Purity.Effects` is `Argus.EffectModel`, with the same functions.

### Added

- `races` reports a delete by key that takes rows other processes made for
  themselves (`ets_broad_delete`): after reading the key's rows, or after
  killing the process they were for, where another process inserts a row
  holding its own `self()` under the key. Found roux's lost wakeup and its
  cancellation's deletes of a newer claim. New layer-2 relation
  `ets_table_field` (schema shape change).
- `Argus.Graph.Pack.inline_limit/0`: the stored size up to which a
  producer's segment is held in its module's pack.
- `--fail-on error|warning|info` on the `argus` escript and `mix argus`:
  exit 1 (raise, for the task) on a finding at that severity or above, as
  the configuration sets it, where `--fail-above` counts every finding.

### Fixed

- beam_spy `~> 0.2.2`: on OTP 29, a module an OTP 27 or 28 compiler built
  whose type table holds a union of an atom and a bitstring is extracted,
  its operands' types as `any`, instead of failing whole (OTP 29.1
  converts such an entry to a bitstring of unit 0 and then refuses it).
- `String.to_atom(Atom.to_string(a))`, and other reads of an atom's own
  name back, are no longer reported as atom creation.
- An exported decoder the program only ever hands literals (an `@payload`
  built at compile time) is no longer reported.
- A deserialization without `:safe` is reported once per call, its
  finding covering the compressed-ETF form too.
- `receive_in_callback` reads a receive's timeout from the callback that
  passes it: an `after` whose parameter a callback passes as `:infinity`
  is untimed, a warning, rather than "timed, so it cannot hang" (new
  `timeout` column).
- `races` tells apart the tables one `:ets.new/2` site makes per element
  (in a closure or a comprehension) by the struct field each is read
  from, so a read of one table no longer pairs with writes to another:
  on roux, three of nine race findings were such pairs. Such a table is
  named "the table kept under :field".
- `races` counts no `:ets.setopts/2` or `:ets.give_away/3` as a rival
  write: they write no rows.
- An engine whose memory report (`Argus.FlowLog.Engine.usage/1`, which
  `mix argus.flowlog bench` reads) times out stops, rather than reading
  that late reply as the answer to its next request.

### Changed

- `System.cmd`, `:os.cmd` and `System.shell` are their own sink,
  "Subprocess execution", reported only where a request or an exported
  function's caller hands in what runs: a constant program with constant
  arguments (`rustc -vV`) is not. A quoted positional parameter of a
  literal `sh -c` script is data, not code.
- `binary_to_term` of a BEAM file's chunks, or of a file under the build
  directories, is its own finding (`artifact_decode`), at info, with the
  advice to analyze untrusted code in a short-lived VM: such bytes hold
  atoms and funs `:safe` refuses.
- An unsafe_input finding's frame says whether an export's caller's
  argument reaches the sink or the export only calls into it (`via`
  column of `sink_export`).
- New facts `command_data_args` and `decoded_origin`
  (`Argus.Extractors.DecodedOrigin`), a schema shape change.
- High synchronous fan-in counts the modules that call a server directly
  (a client module's wrapper is one caller, not its callers), and only a
  server its callers share and that answers in its own handler: a
  process per start (unnamed, or one per key) or one that hands each
  request to another is not a bottleneck. `sync_call_fan_in` gains a
  `waits` column; where every call waits `:infinity`, the finding no
  longer says callers start timing out.
- A `:global.trans` over the local node alone is no longer reported as a
  lock without a retry bound: it releases the lock when its function
  returns, raises or dies, so retries would only turn waiting into a
  spurious `:aborted`. A local `:global.set_lock` still is.
- `yield_linked` is reported only where the code expects a crash from
  the yield (an `{:exit, _}` match in the yielding function, its callees
  or its callers): `Task.yield(t, ms) || Task.shutdown(t)` is the
  timeout idiom, not this bug. A library task's exit names `Task.yield`
  beside `Task.await`.
- New layer-2 relations `recv_timeout_param` and `compares_exit` (schema
  shape change).
- A run writes about half the files it did: a module's per-producer fact
  segments up to 4 KB stored are held in its pack rather than as files of
  their own, and module traces join the module's trace pack (a cold run
  over roux, 82 modules: 2,271 files and some 7,000 file-system events
  before, 1,050 and 3,400 after). Relation digests, kept solves and
  finding identities are unchanged, and packs written before still read.
- Contributors: the test suite keeps its blob store under
  `$XDG_CACHE_HOME/argus/test/<checkout>/store`, out of the working tree
  editors watch, rather than in `_build/test/argus/store`
  (`ARGUS_TEST_STORE` names another); the daily collection removes the
  stores of checkouts whose build is gone. Remove an old
  `_build/test/argus/store` by hand. Where a checkout has no `tmp/` yet,
  the suite links it into the same directory, so `@tag :tmp_dir` tests'
  files stay out of the tree too; remove an existing `tmp/` to have it
  linked.
- roux `~> 0.3.6`: the blob store's collection drops a root not retained
  for 30 days, and the entries only it named, though its manifest is
  still there (a project nobody has built since: another checkout, an old
  worktree), and removes trace directories left empty, which a store
  gathered by the hundred thousand. A user's store stayed at 63 GB after
  collections; the first collection after upgrading removes what those
  kept.
- roux `~> 0.3.5`: a demand waiting on a query another process computes is
  woken also when the key's previous claimant failed meanwhile, and
  cancelling a task leaves a newer claim of its key alone; both could
  leave a long-lived caller (planchette's LSP, an IEx session) waiting for
  good.

## 0.23.1 — 2026-10-13

### Fixed

- A system without CA certificates (a slim container) no longer crashes the
  run that downloads the prebuilt engines: the download fails, saying so
  and how to install them, and is tried again an hour later.
- A remembered failed download names the file that keeps it, so the
  escript's and the rebar3 plugin's users, who have no `mix argus.flowlog
  build`, can try again at once by removing it.
- The `:argus` compiler says `:noop` for a run that found nothing new
  though it rewrote its manifest: a beam merely touched, or read again
  (with roux 0.3.4) because it was written too soon before the last run
  to trust its stamp, which every compile after an edit did once.

### Changed

- The rebar3 plugin, `rebar3_argus` 0.1.1, carries 0.23.0's `--offline`: it
  downloads no escript, and passes `ARGUS_OFFLINE=1` to the one it runs.
- roux `~> 0.3.4`, which reads a file again when its stamp was taken
  within the timestamp's granularity of its write, where an edit in that
  window could go unseen.

## 0.23.0 — 2026-10-13

### Added

- Offline mode: `ARGUS_OFFLINE=1`, or `--offline` on `mix argus`,
  `mix argus.flowlog`, the `argus` escript and `rebar3 argus`, makes no
  network call (`Argus.Offline`). argus downloads no prebuilt engines (one
  already downloaded is used), Cargo builds with `--offline`, and
  `priors: :live` answers from the cache alone, as `:cached_only` does.
  The rebar3 plugin downloads no escript, and passes `ARGUS_OFFLINE=1` to
  the one it runs. The `:argus` compiler reads `ARGUS_OFFLINE`.

### Changed

- The prebuilt engines for Linux are built for musl and linked static
  (`x86_64-unknown-linux-musl`, `aarch64-unknown-linux-musl`), and every
  Linux of the architecture uses them. 0.22.0's, linked against glibc 2.34,
  did not run on NixOS without nix-ld, on Alpine, or on Debian 11, Ubuntu
  20.04, RHEL 8 and Amazon Linux 2, which needed Rust instead. A release's
  CI checks each Linux bundle is static, and that its tool runs on Alpine,
  NixOS and Debian 11. `mix argus.flowlog bundle` on Linux needs
  `ARGUS_FLOWLOG_TARGET` set to the musl target, which every build then
  uses. A glibc Linux still takes a glibc bundle when a package offers no
  static one (0.22.0's).

### Fixed

- A machine without Rust runs the analyses on the release's prebuilt engines,
  as 0.22.0 meant it to (#12). `mix compile`, `mix argus` and the escript
  asked only whether Rust was installed, and skipped every analysis when it
  was not, or when `rustc -vV` failed (a version manager's shim with no
  version set) or named a release older than 1.88. When neither Rust nor
  the bundle can be used, the message gives both reasons.
- Prebuilt engines that do not run on the machine are no longer used. Their
  executables are linked for a generic system, which NixOS cannot load
  without nix-ld: `mix argus.flowlog build` failed there with
  `{:flowlog_tool, 127, ""}`, even with Rust installed. argus now runs the
  bundle's tool before using the bundle; with Rust it builds the toolchain
  and engines instead, and without it says why the bundle cannot help. A
  tool already installed from such a bundle, which does not run, is replaced
  along with the engines beside it.
- A failing `argus-flowlog-tool` is described by its exit status and output,
  not as a raw `{:flowlog_tool, status, output}` term.
- A failed download of the prebuilt engines is not tried again for an hour.
  A machine without Rust or a network tried at every compile, waiting out
  the connection each time. `mix argus.flowlog build` tries again at once.
- A no-op `mix compile` is several times faster than on 0.21 and 0.22 (the
  argus compiler over a 268-module project: about 0.5s, where it took 2.5s
  with a fresh manifest and 5.5s with one grown by edits), and the
  compiler's manifest no longer grows (#11). Since 0.21 the manifest kept
  every per-function extraction entry, about 360 per module, under keys that
  move with the compiler's generated function names. It grew with every
  edit and every switch between argus versions, and every run restored all
  of it. Those entries now live only in memory for the session: content
  traces in the blob store already carry their rows across runs. A manifest
  written by 0.21 or 0.22 shrinks on the first run after the upgrade. Needs
  roux 0.3.3, which drops the entries a run restores outdated and never
  demands; before it, they were kept forever and rewrote the manifest on
  every run.
- argus checks that its FlowLog cache directory is the user's own before
  downloading a prebuilt bundle into it or running the bundle's tool, as it
  already did before building or running an engine there.
- When the prebuilt engines could not be used (a failed download, offline, a
  bundle that does not run here), the message leads with that, and names Rust
  as the other way, rather than opening with "install Rust". A failed
  download is said in words ("cannot connect to github.com:443: non-existing
  domain"), its URL once.
- A tool that does not run says why: the dynamic loader it names is not on
  the system (NixOS), the system's glibc is older than the one it needs, or
  (permission denied) the cache is on a filesystem mounted noexec.
- A build of the FlowLog toolchain that fails is tried once per run, not once
  per analysis, and its error leads with the cause: without a C compiler,
  "linker `cc` not found" and how to install one, not a "could not compile"
  line per crate.
- `mix argus.flowlog build`, `status` and `clean` no longer compile the
  project, which ran its analyses first. `status` says whether the prebuilt
  bundle is downloaded, and why it is not used.
- Without a home directory (`HOME` unset), argus keeps its caches under the
  system's temporary directory, in a directory of the user's own, rather
  than failing. A cache directory argus cannot create says so and names the
  variable to set: for the engines, rather than calling it untrusted, and for
  the blob store, a run goes on with a temporary store (a Nix build's
  sandbox). An empty `XDG_CACHE_HOME` is ignored, as the specification says,
  rather than putting the store in a relative path.
- A download of the prebuilt engines stopped part way (a VM killed) no longer
  leaves its partial file behind for good: the next download or
  `mix argus.flowlog clean` removes it an hour on. The next engine build
  removes the crates a killed build generated.
- `mix argus` in a project with the `:argus` compiler reports each finding
  once; the compile it runs printed them too.
- An engine that stops reading before it answers (one that fails as it
  starts, on a busy machine) is reported as its exit, with what it logged,
  rather than as `:epipe`.
- The escript's error when it cannot run its analyses no longer says it was
  "configured with engine: :require".

## 0.22.0 — 2026-10-08

### Changed

- Argus solves its rules with [FlowLog](https://github.com/flowlog-rs/flowlog)
  instead of Soufflé, on Differential Dataflow. A program runs in the generic
  engine, which plans it as it starts and needs no build, or in an engine
  compiled for it, a native executable cached under `~/.cache/argus/flowlog`
  (`ARGUS_FLOWLOG_DIR`) once built (`ARGUS_FLOWLOG_ENGINE` chooses). The
  query graph keeps an engine running between solves, for as long as its
  database is open, and sends it only the rows that changed, so a rerun
  after a small edit in the same VM (an editor's session, `iex -S mix`) costs
  in proportion to the edit. Building the toolchain, or an engine, needs Rust
  1.88 or newer (`cargo` on `PATH`, in `~/.cargo/bin`, or named by
  `ARGUS_CARGO`); a release's prebuilt bundle carries the toolchain and
  argus's own engines. Soufflé is no longer used.
- Rename the `souffle:` configuration key to `engine:`, the
  `:souffle_missing` notice to `:engine_unavailable`, and
  `Argus.Driver.Result.souffle_missing?/1` to `engine_unavailable?/1`. The old
  key is rejected with a message naming the new one.
- Remove the `:souffle_bin` and `:souffle_timeout` options; use `:timeout`
  and `:workers` (engine threads, `ARGUS_FLOWLOG_WORKERS`). A solve that
  runs out of time fails as `:flowlog_timeout`.
- Rename `Argus.Schema.souffle_decls/0` to `datalog_decls/0`. Input
  declarations end in `mutable`; a custom rules file's inputs must too.
- Custom rules use FlowLog's dialect: no ADTs, `inline` relations,
  subsumption, body aggregates or `.plan`. `.limitsize` stops a solve as a
  relation grows past its limit, and a program that declares one runs in the
  generic engine. The [rule guide](docs/design/rule-style.md#the-dialect)
  lists the differences.
- The points-to stage still stops its exact program at the row budget
  (`.limitsize`) and falls back to the bounded one. The stage chosen depends
  only on the facts.
- `.facts` files escape a byte that is not part of valid UTF-8 as `\xHH`
  (`Argus.Tsv`), because engines hold symbols as UTF-8 text. `Argus.Tsv.decode/1`
  restores the bytes.

### Added

- `mix argus.flowlog build`, `status`, `solve` and `clean`: build engines
  ahead of time, show the toolchain and what is built, run a program over a
  facts directory, and remove the toolchains this argus no longer uses.
- Releases ship prebuilt engines for macOS and Linux on arm64 and x86_64
  (`Argus.FlowLog.Prebuilt`): argus downloads its platform's bundle once,
  checks it against the SHA-256 the package names, and runs its own
  analyses without Rust. `ARGUS_FLOWLOG_PREBUILT=0` turns it off. `mix
  argus.flowlog bundle` and `prebuilt` make a release's bundles.
- Engines missing from the cache are built in one Cargo build that compiles
  them side by side (`ARGUS_FLOWLOG_BUILD_JOBS`), and so are the engines
  asked for while another build runs, whoever asks for them
  (`Argus.FlowLog.Builder`).
- The generic engine (`argus-flowlog-tool serve`) runs any program argus can
  host without compiling it: argus's own, an edited copy, or a rules file of
  your own, at once and without Rust where a release's bundle supplies the
  toolchain. On a 544-module project it gives the compiled engines' results
  on every built-in program, its first solve within 1 to 2.4 times theirs
  and a one-row edit as fast. It keeps each program's plan by digest, so it
  starts again in milliseconds. `ARGUS_FLOWLOG_ENGINE=compiled` (or
  `Argus.FlowLog.engine/2`'s `:engine`) builds an engine for every program
  instead; the generic engine has no averages,
  user-defined functions, or columns other than symbols, numbers, booleans
  and tuples of them, and a program using one is built.
- An engine keeps no copy of its inputs' files: a commit names the file each
  changed input was last committed from (`Argus.FlowLog.Engine.commit/6`
  takes `{path, previous}`), which the engine checks against a digest and
  diffs. A held input whose file the store has collected is loaded by a new
  engine. On Ash's dependencies each analysis's engine holds 8 to 24 per cent
  less.
- A run that ends with its session (a compile, `mix argus`, an escript,
  `Argus.Run`) stops each engine as its solve returns, rather than holding
  every one until the run ends (`Argus.FlowLog.Pool.keep/2`): on a
  544-module project its engines peak at 400 to 590 MB together instead of
  1.2 GB. A session kept open (an editor's) keeps them.
- An engine runs a worker thread per 8 MB of its program's input, from one to
  four (`Argus.FlowLog.workers/2`), instead of always four: every worker
  holds its own copy of the dataflow's operators, about 60 MB of the largest
  analysis's over no rows at all. Over 96 modules the engines of every
  analysis keep 1.15 GB instead of 2.1 GB; over 18, 490 MB instead of 1.66 GB.
  `ARGUS_FLOWLOG_WORKERS` and `:workers` still name a count.
- Argus reads its rules, a solve's facts and outputs, the beams it
  disassembles and its priors cache directly (`Argus.RawFile`) rather than
  through the VM's file server, the one process that otherwise serves every
  file read of the VM in turn. Runs side by side in one VM (an editor's, a
  test suite's) queued there; a beam is read once instead of three times, and
  `mix argus.debug` copies a bundle's rules and facts directly.
  The `rustc` and `cargo` found for a `PATH` are kept for the VM, as the
  toolchain already was, so a run no longer searches the `PATH` and runs
  `rustc -vV` to learn whether it can solve.
- Finding the built-in analyses loads only the modules named
  `Argus.Analyses.<Name>`, not every module of the application: a fresh VM's
  first query, such as each `mix compile`'s, no longer loads all of argus
  first. Under the test build, whose fixtures are compiled into it, that was
  2,900 modules and three seconds of every peer's first graph.
- `mix argus.flowlog solve PROGRAM FACTS_DIR --profile` (and
  `Argus.FlowLog.run/3`'s `:profile`) reports where a solve's memory and
  time went: the arrangements holding the most updates and the operators
  that ran the longest, each named by its relation or rule expression
  (`σ(call_edge by 0)`, `(σ(a by 1) ⋈ σ(b by 0))`). It reports a solve a
  `.limitsize` stopped too, as far as it got.
- Engines report their starts and commits as telemetry
  (`[:argus, :flowlog, :engine, :start]` and `:commit`, with durations).
- `ARGUS_FLOWLOG_BUILD_PROFILE=quick` builds the engine of a program argus
  does not ship (a rules file of your own) unoptimized: about three times
  faster to build, and about three and a half times slower to solve. argus's
  own programs are always built optimized. argus's test suite builds its
  tests' programs so.
- `mix argus.flowlog bench FACTS_DIR` measures each program over a facts
  directory in fresh engines: its time from scratch, its one-row edits' commits,
  the engine's peak memory and what it kept, and a digest of every output.
  `--save` keeps a run and `--against` compares with one, naming each output
  whose rows moved (`Argus.FlowLog.Bench`). `mix argus.flowlog facts OUT_DIR`
  extracts the facts it reads from a corpus checkout or from beams.
- `Argus.FlowLog.Engine.usage/1` reports the memory an engine holds now and has
  held at most: its footprint on macOS, its resident set elsewhere.
- `mix argus.corpus diff` lists every finding a change added or removed
  across the corpus's checkouts since their baselines, by title, with each
  checkout's function and line; `mix argus.corpus accept` takes the findings
  as they are as the new baseline. The first run of a checkout records its
  baseline, and the corpus test says in brief what moved after each run.
  `ARGUS_CORPUS_ONLY` narrows `fetch`, `tally`, `diff` and `accept` as it
  does the test. An analysis that degraded in a run (a solve that timed out
  on a loaded machine) is named, and its findings are neither compared nor
  taken.

- Extractors `Argus.Extractors.Docs` (`doc_hidden`: the functions that
  `@doc false`, a default argument's extra arities or a `@moduledoc false`
  module hide) and `Argus.Extractors.Quoted` (`quoted_call`: the calls a
  macro's quoted code makes, and whether each runs in a function the quote
  defines or where the macro expands). New relations `call_tag_arity` and
  `fun_built` (stage 0), `raise_source`, `command_fixed`,
  `call_arg_config`, `sink_arg_config`, `decoded_bytes_value`,
  `ets_key_element`, `ets_written_when_found` and
  `mnesia_written_when_found`. Extractor helpers `Argus.Extractor.AnswerSides`,
  `Argus.Extractor.Argv`, `Argus.Extractor.NeverReturns`,
  `Argus.Extractors.ErrorHandling.RaiseSources` and
  `Argus.Extractors.ParamFlow.Counters`, and the functions
  `Argus.Extractor.Helpers.beam_source/1`,
  `Argus.Extractor.Identity.key_elements/4` and `tuple_element_elements/5`,
  `Argus.Extractors.ApiCalls.deserialization_sink?/1` and
  `fixed_command?/3`, `Argus.Extractors.ProcessRegistry.returns_to/2`, and
  `Argus.Extractors.ParamFlow.Propagators.element_call/1` and
  `counted_call/1`.

### Removed

- `Argus.Extractor.Helpers`'s deprecated delegates (`add_fact/3`,
  `resolve_register/3`, `spell/1` and the rest moved by concern in 0.20):
  call `Argus.Extractor.Facts`, `Resolve`, `Identity`, `Terms` and `Shapes`
  directly. `Argus.Extractor.Helpers.register/1` went too: it is
  `Argus.Instr.register/1`. `Argus.Extractor.Dispatch.labels/1` is
  `Argus.Instr.labels/1`.
- `Argus.Pipeline.Emit.emit_module/6`'s imports and attributes, which it
  ignored: it is `emit_module/4`, and `Argus.Pipeline.Emit.emit/1` emits a
  module's disassembly.
- `Argus.Pipeline.Normalize.func_id/3`, a delegate: call
  `Argus.InstrId.func_id/3`.
- `Argus.Analysis.concerns/0` and `Argus.Analysis.Sets.concerns/0`, a list
  kept by hand of the built-in analyses' names: call
  `Argus.Analysis.builtin_analyses/0`.
- `Argus.Report.Notice.config_renamed/2`: only `Argus.ConfigError` used it,
  and it says the same.
- `Argus.Config.all_analyses/0`: pass `analyses: :all`, or read
  `Argus.Analysis.set(:all)`.
- `Argus.Report.severity_rank/1`: it is `Argus.Findings.severity_rank/1`.
- `Argus.Analysis.Catalog.priv_dl/1`, which forwarded to `Argus.Dl.path/1`.
- Functions nothing called: `Argus.Pipeline.rows_iodata/1` (use
  `Argus.Tsv.encode/1`), `Argus.Pipeline.Writer.append/2`,
  `Argus.Priors.derive/2` and `read_facts/2`, `Argus.Specs.shapes/2`,
  `Argus.Cfg.Function.region/2`, `Argus.Instr.Reaching.prepare/2`,
  `Argus.Purity.Effects.protocol_modules/0` and `pure_modules/0`,
  `Argus.FlowLog.Pool.discard/1`, `Argus.FlowLog.Engine.manifest/1`,
  `Argus.FlowLog.Toolchain.available?/0` (use `Argus.FlowLog.available?/0`)
  and `min_rustc/0`, `Argus.Dl.Embedded.size/0`, `Argus.Driver.cache_dir/0`,
  `Argus.Extractors.ParamFlow.Bounded.literal_lists/4`, and
  `Argus.Extractors.ParamFlow.Propagators.bif?/1` (use `bif_positions/2`).

### Other changes

- False-positive fixes from a triage of 53 Hex packages' findings:
  - `unsafe_input`: an export hidden from the docs that the program itself
    calls is not a way in (its callers decide), nor is a `__name__` hook
    only a macro's expansion calls; a command whose arguments are literal
    on every path (through joins, `++` and private helpers) is fixed, and
    so is `mix` with a literal task that runs no code its arguments name;
    bytes an authenticated decryption or MAC check (`Plug.Crypto`,
    `Phoenix.Token`, `MessageEncryptor`, `MessageVerifier`) returned are
    the server's; a sink only the application's config reaches is not the
    request's; and a helper only Mix tasks or test support reach is
    tooling.
  - Bounded sinks: a bound survives any call on bounded values that reads
    no state, dispatches no protocol and runs no code of its choosing
    (String, Integer, Atom, Base and the like), though no longer a bound
    that describes a fun; a key found in a literal map is bounded to its
    keys; and the counter `Enum.with_index`, `Stream.with_index` or
    `:lists.enumerate` pairs an element with is no caller's data.
  - `mailbox`: a timer loop's rearm is followed only along calls made on
    every path, so a retry armed behind a `case` is not periodic; a
    clause open to a request's shape (`cmd when is_atom(cmd)`) takes the
    module's own requests of that shape; and a yielded linked task is
    reported only when its body can fail.
  - `shutdown`: a stop reached only from `terminate/2` does not pair with
    a monitor, nor does one a function hands to a spawned process after
    it demonitors;
    a dynamic child of a tree member is a member, with its own lifetime;
    a server trapping exits needs an `{:EXIT, ...}` clause only beside a
    link other than its parent's; and a `start_link` into code argus does
    not analyze starts a process of its own.
  - `startup` and `coupling`: DETS is local, not distributed; a stored
    local capture is a fun, not a call; a start that compares
    `:already_started` adopts its running child; a caller that makes its
    registrations again on the keeper's restart loses none; and a task
    started under a `Task.Supervisor` in `init/1` acknowledges first.
  - `failure`: the level gate Elixir's `Logger` compiles is part of its log
    call; a `whereis` a private function returns is judged at its
    callers, a cast of it is no use that can fail, and a comparison with
    a value that is never nil decides it; and a call to a local function
    that never returns raises.
  - `races` and `exposure`: ETS tuple keys of another arity or literal
    are another row; a write that only the read finding the row decides
    is an overwrite, not a claim; and a secret's name followed by a word
    about it (`_jti`, `_id`, `_prefix`, `_last4`, ...) is metadata.
- Extraction precision fixes: an init/1 that spawns on another node is a remote
  wait at startup (Elixir compiles `Node.spawn` to the `:erlang` spawns that
  take a node, which were not read); `:rpc.multicall/4` is told
  `multicall(Nodes, M, F, A)` from `multicall(M, F, A, Timeout)` by any
  argument that says which, and a call that says neither names no parameter
  its timeout; a task held under a literal key of a map that `Map.update/4`
  or `Map.update!/3` updates by a key it does not know stays in the map,
  and is reported when the map is dropped, rather than escaping into the
  update's fun; a gen_statem's `{:ok, state, data}` and a gen_event handler's
  `{:ok, reply, state}` arm no idle timeout; and `length/1` of a list built
  onto a tail nothing resolved is unknown, not its cells' count.
- Add a Breeze terminal explorer with `mix argus.debug explore`: search relations,
  filter and page through rows, inspect column and producer descriptions, follow
  IDs and rule references to source, and browse retained successful solves.
  Save each new solve's metadata for accurate historical inspection. Breeze is
  an optional dependency for projects using Argus.
- Add `mix argus.debug` and `Argus.Debug` for retaining editable analysis bundles,
  inspecting relations by named columns, probing intermediate rules, resolving
  IDs to source, and rerunning solves. Add executable contributor walkthroughs.
- Separate CFG-derived extraction from pipeline lifecycle management and organize
  shutdown rules by defect family. Share named-column row selection between
  debugging and fixture assertions.
- Create empty fact files for declared custom extractor outputs, including when
  the extractor emits no rows.
- `shared_store_site_lift` derives only the sites and values a claim asks
  about. On large projects it had enumerated every pairing, which made the
  `races` analysis take minutes and gigabytes.

## 0.21.0 — 2026-10-06

### Added

- Detect unenforced cryptographic verification, compressed ETF allocation,
  runtime template evaluation, SQL injection, unescaped HTML, upload filename
  traversal, and non-atomic shared-store claims. Real EEF CNA advisory revisions
  join the corpus, with fixed revisions checked where the vulnerable path is removed.
- Follow actual same-module helper and callback returns when tracking input.
  Security facts retain exact value/field identities, guards and verification-result
  uses, so unrelated checks cannot suppress a finding.
- Extraction now uses the function query graph and reverse dependency tracking
  by default. Unchanged functions reuse their facts and prepared data; unrelated
  input edits skip validation. Packed traces reduce small-file storage overhead.
  Fact assembly merges only requested relations and deduplicates rows in one pass.
- Returning to a cached module version reuses the finished fact pack after
  checking its code, schema and specs, avoiding function validation and merging.
- Restored module queries check their completed trace before visiting function
  queries. Fact assembly caches a small pack descriptor instead of another copy
  of the rows, and name-specific extractors skip functions that cannot emit facts.
- Cold extraction shares the specs source context and discovers packed traces
  once per module. Handle, socket, TLS and process-registry extractors skip
  functions whose instructions cannot produce their facts.

### Changed

- Rename `Argus.Extractors.PidFlow` to `TermFlow`.
  General `pid_{arg,return,result,object,field,base,sets,load}` relations become
  `value_*`; process `pid_{call,message,register,send,signal,remote,probe}`
  relations become `process_*_source`. Update custom extractors and fact consumers;
  the old module and relation names are removed.

### Removed

- `Argus.Schema.version/0` and the schema version number. Nothing in argus
  read it; schema changes are recorded here instead.

### Fixed

- On Elixir 1.20, Ecto's generated `Repo.query/1,2` (the default-argument
  versions of `query/3`) were no longer recognized as generated: argus reported
  them as SQL injection and stopped checking the SQL their callers build, such
  as `MyRepo.query!("SELECT ... '#{name}'")`. A module's own default-argument
  functions also looked macro-generated. Both are fixed, on 1.19 and 1.20.
- "Async task never awaited" now follows each task itself, not the function that
  starts it (#10). Awaited tasks started in a comprehension or an `Enum`
  callback, such as `tasks = for a <- as, b <- bs, do: Task.async(...)` followed
  by `Task.await_many(tasks)`, are no longer reported; dropped ones are now
  caught, such as `_ = Enum.map(urls, fn url -> Task.async(...) end)`, or tasks
  started beside another task the function does await. A task handed somewhere
  argus cannot follow (a send, an unmodeled call, a public function's return) is
  not reported.
- A task stored in a map under a literal key and read back with a dynamic one,
  such as `Map.get(jobs, key)` after `Map.put(jobs, :a, Task.async(...))`, is no
  longer reported as never awaited. argus cannot tell which value such a read
  returns, so it treats the task as handed somewhere it cannot follow.
- An `async_nolink` task's reply and `:DOWN` are reported as unhandled only when
  that task is not collected: collecting it in a helper, or after `Enum.map`, no
  longer triggers "No handle_info/2 clause", and collecting a different task no
  longer hides it. `Task.Supervisor.async/3` and `async_nolink/3` are now
  recognized.
- Deadlock and startup checks treat a function as waiting on exactly the tasks
  it awaits, wherever they were started: `init/1` awaiting tasks a comprehension
  started now waits on their work, and awaiting one task no longer counts as
  waiting on another.
- "Task.async in library code" is noted only when the program collects that
  task, not any task.
- Monitors taken in an `Enum.map` callback, such as `refs = Enum.map(pids, fn
  pid -> Process.monitor(pid) end)`, and released by a later `Enum.each` that
  receives each ref's `:DOWN` (or demonitors it), are no longer reported as
  "Monitor left live". A wait that may give up (a receive with a timeout), or a
  call that may stop early (`Enum.find/2`), still is.
- A socket handed to another process by a helper (`defp give(sock, pid), do:
  :gen_tcp.controlling_process(sock, pid)`), from around a closure, or through a
  captured `&:gen_tcp.controlling_process/2`, now counts as handed off: its
  close messages are no longer reported as unhandled. Ports handed off with
  `port_connect` likewise.
- Start results thrown away are reported as "Start result ignored" (and a capped
  `Task.Supervisor.start_child` as unchecked) wherever they are discarded: in an
  `Enum.each` or `Enum.any?` callback, or in a list from `Enum.map`, a
  comprehension (any number of generators, or a filter) or a fold that the
  caller, or a helper's caller, drops, such as `_ = for a <- as, b <- bs, do:
  Agent.start_link(...)`. A list whose elements are matched, or that a public
  function returns, is the caller's to check.
- A monitor ref thrown away by any library call that ignores its callback's
  result, such as `Enum.filter(pids, fn pid -> Process.monitor(pid) end)`, is
  now reported as dropped, not only one thrown away by `Enum.each` or
  `:lists.foreach`.
- Processes spawned in an `Enum.map` callback and monitored afterwards, as in
  `Enum.each(pids, &Process.monitor/1)`, are no longer reported as "Unlinked
  process spawned".
- Count a `trap_exit` set by a function a `proc_lib` start runs when that
  function goes on to enter its own module's loop
  (`gen_server:enter_loop(?MODULE, ...)` or `gen_statem:enter_loop/4,5,6`):
  the process becomes that module's server, so its trap is the server's.
  Servers started this way (the pattern ranch documents for protocols) were
  reported as never trapping exits, and their `terminate/2` cleanup as skipped
  on shutdown.
- Accept `--color always` and `--color never` in the escript. Both crashed with
  "not an already existing atom", which broke `rebar3 argus` in a terminal,
  since the plugin passes `--color always` there.
- Preserve map/access defaults, send results and fields of dictionary-held
  containers in value provenance. Recognize compound literal map keys and
  reject cyclic positional list summaries. Intraprocedural value
  flow converges without a fixed iteration cutoff; explicit solver budgets
  fail visibly rather than returning incomplete facts.
- Recognize finite atom values passed through private helpers, recursive
  non-executable term validation, and context-specific HTML escaping. Unknown
  callers, incomplete validation, and unchecked alternatives remain reportable.
  A validated compiler copy no longer stands in for an unchecked sibling.
  Finite lists retain their bounds through reversal; custom protocol output is
  not assumed finite merely because its input is fixed.
  Character bounds survive recursive helpers and tuple returns, and numeric
  equality preserves the distinct values that can produce different atom names.
- Treat generated Ecto Repo query wrappers as SQL APIs and check statement
  construction at their callers, including default-argument calls. Bound query
  values do not count as statement construction. SQL joins retain caller-supplied
  separators independently of escaping in their mapping callbacks.
- Keep captured ETF decoders reportable when direct callers reject compression.
- Exclude known boolean schema policy flags from secret-exposure findings.
  Hash-named secrets retain a lower severity redaction warning without being
  described as reusable credentials.
- Exclude fully literal shell commands from unsafe-input findings. Deserialization
  warnings now state when custom recursive validators are unproven.
- Refresh cached specs when a transitive remote type changes, including recent
  equal-size BEAM replacements with the same modification timestamp.
- Recognize exception data returned as maps, closures or the exception class,
  avoiding false reports that a catch handler swallows the exception.
- Follow tuple values to actual returns when classifying callbacks. Overwritten
  tuples and call arguments no longer count as callback return values.
- Recognize `from` retained in the callback state or used after constructing a
  `:noreply` tuple, avoiding false reports of missing replies.
- Silence Souffle warnings during analysis and fix singleton-variable warnings
  in the shipped rules. A separate compile check keeps warnings visible in CI.
- Follow process starts through wrappers when checking monitor lifetimes.
  Monitoring a process the caller just started no longer looks like a repeated
  monitor leak. A wrapper must return the start's result on every path.
- Recognize task factories that return their task after doing other work, so
  `task = Task.async(fun); log(task); task` is not reported as an unawaited task.
- Distinguish gen_statem clauses by both event type and content. Separate
  `:internal` events no longer share state updates, and `:info` clauses handling
  `:DOWN` are recognized correctly.
- Tie a monitor's bookkeeping to the fields, ETS writes, or returned values
  that actually keep its ref or pid. Resetting an unrelated counter or buffer
  no longer looks like dropping the monitor's record.
- For monitors created only when a lookup fails, check whether the store used
  by that lookup loses the entry. Removing a separate record no longer implies
  that the next lookup will create another monitor.
- Detect monitor leaks when a state reset discards the only retained reference.
  Resetting one field remains safe when another still holds the ref.
- Keep unread options unknown instead of treating them as absent defaults.
  This applies to child restart/type settings, DynamicSupervisor limits,
  exit trapping, ETS options, and GenServer registration. Child-spec options
  and overrides are resolved from the arguments supplied at each start.

### Schema changes

Custom Datalog consumers must account for:

- New TermFlow relations: `element_fun` (the program's fun a library call runs
  on each element), `task_op_source` (what a Task operation is handed) and
  `value_escape` (a value handed where value flow cannot follow it). TermFlow
  now follows every value through the standard library's collection calls
  (`Argus.Extractors.TermFlow.Library`), emitting `element` `value_arg`s,
  `value_result`s naming the fun a call runs, and objects for what calls answer.
  Enumerating a map yields `{key, value}` pairs (`pair <map>` in points-to), a
  map key that is not a literal is held under `@key`, and `**` reads any field.
- `element_fun`'s `answers` column says whether the library call keeps or drops
  what the fun answers.
- `result_lost` (ErrorHandling): a call to an ok/error API (or
  `Task.Supervisor.start_child`) whose result is never read, in place or
  wherever it is handed back (`Argus.Extractor.ResultFate`).
- The points-to stage stages `task_handled` (which Task operation is handed
  which task) and `task_escapes` (tasks whose handle goes where value flow
  stops), from `clientlib/task_handles.dl`.
- `answers_call` and the replacement of `monitor_started` with
  `monitor_answer`, which follows results through wrappers.
- `clause_event`, the `statem_insert.content` column, and gen_statem clause tags
  that include the event content.
- `child_spec_option`, `shorthand_arg`, `shorthand_option`, and explicit `own`
  or `dynamic` values in child specifications.
- `trap_flag_unread` for exit-trapping settings that cannot be resolved.
- `returned_field_from`, `returns_from`, and `monitor_kept`, replacing
  `monitor_clause`. The final `monitor_kept` column, `holds`, distinguishes
  retained refs from retained pids.
- `acquired_if_absent`, which links an acquisition to the store it checked.
- `call_arg_param` and `call_arg_runtime` for parameter and runtime-callback origins.
- `security_arg_*`, `security_value_*` and `security_result*` for exact argument
  identities, field provenance, safety/limit proofs and checked or discarded results.
- `etf_decode_site`, `etf_compression_rejected`, `code_template_site`, `code_call`,
  `code_arg_identity`, `code_site_gate`, `sql_input`, `sql_input_safe`,
  `html_output_site`, `html_input_escaped`, `upload_path_use`, and
  `upload_path_leaf_safe` for operation-specific security evidence.
- `shared_store_*` relations for store/key identities, conditional claims,
  locks and callback returns.
- `decoded_term_validated` for a recursive validation proof tied to the exact
  decode result, and `sql_call_input` / `sql_call_input_safe` for SQL construction
  at callers of generated query APIs. The unsafe-input analysis consumes these
  relations; compressed ETF allocation remains a separate check.

## 0.20.1 — 2026-09-29

### Changed

- Require Elixir `~> 1.19`, up from `~> 1.18`. OTP 28 remains required.
- Upgrade roux to `~> 0.2.3` for concurrent cache access and dependency-tracking
  fixes.

### Fixed

- Restore finding locations on OTP 29, whose disassembler returns resolved
  line locations. Correct function-boundary detection on OTP 29 and for the
  first function in each module on OTP 28.
- Read OTP 29 native-record instructions and Elixir 1.20's membership and
  `Process.send_after` calls correctly.
- Sort analysis results consistently across Souffle versions.
- Re-extract modules when cached blobs disappear, instead of repeatedly
  failing the run or losing finding locations.
- Skip corpus pairs whose pinned toolchain is missing or whose repository
  cannot be fetched, with the reason shown. Existing checkouts remain usable,
  and Git no longer waits for interactive credentials.

## 0.20.0 — 2026-09-27

### Upgrade notes

- **Package and application rename:** replace `{:panoptes, ...}` with
  `{:argus_beam, "~> 0.20"}` and application references or configuration for
  `:panoptes` with `:argus_beam`. Modules remain under `Argus`. Install the
  escript with `mix escript.install hex argus_beam`; its command, the Mix
  compiler, `mix argus`, and the `argus:` project setting keep their names.
- **One analysis backend:** Scry's incremental query graph is now part of
  Argus. `Argus.run_analyses/2`, `Argus.analyze/3`,
  `Argus.Analysis.extract_facts/3`, and `Argus.Findings.run/2` use it. The old
  batch options now raise `ArgumentError`:

  | Removed option | Replacement |
  |---|---|
  | `backend:` | There is one backend. |
  | `cache:` | `store:` for the blob store; `manifest:` to retain the graph between calls. |
  | `solve_cache:` | Solves are cached in the store automatically. |
  | `facts_dir:` | Use `Argus.Analysis.run_rules/3` to solve an existing extraction. |
  | `extractors:` | Remove the override; use `Argus.Pipeline.extract/2` for a custom extraction. |
  | `relations:` | The Datalog program determines its inputs. |

- `Argus.Souffle.run/3` also rejects `solve_cache:`, and
  `Argus.Souffle.input_relations/2` no longer accepts `programs:`.
- Removed the batch cache APIs (`Argus.Cache` and its submodules,
  `Argus.Souffle.Cache`), `Argus.Findings.Runner`, `Argus.BeamDigest`,
  `Argus.Symbols`, and interned facts (`Argus.Facts.intern/2`,
  `materialize/2`, `decode/2`). `Argus.Facts.decode/1` remains. Use
  `Roux.Code.beam_digest/2` for BEAM digests, `Argus.Graph.Code.closure/1` for
  code dependencies, and `Argus.Graph.Reads` for graph schema reads.
- Removed `Argus.Pipeline.Shards`, `run_shards/3`, `extract_shards/3`, and
  `Argus.Pipeline.Writer.digests/1`. Use `Argus.Pipeline.extract_module/2`
  for per-producer extraction. `Argus.Specs.interface_digest/2` replaces
  `environment_digest/1`.
- Removed the analysis aliases introduced in 0.17 and `mix argus.migrate`.
  Upgrade from 0.16 or earlier through 0.19, or use the name mapping below.
  A finding's `analysis` and `concern` now always match.
- Replace `mix argus.corpus prune` with `argus gc` or `mix argus gc`.
  Old `<checkout>/.argus-facts` stores are unused and can be removed.
- Cache roots must belong to the current user and must not be writable by
  other users. For an older cache rejected with `Roux.Blob.TrustError`, run
  `chmod go-w <root> <root>/FORMAT`, or remove it and let Argus recreate it.
- Fact schema advances to 154, with positional changes to facts and analysis
  outputs. Regenerate facts and update custom consumers against the schema
  declarations. Removed bytecode relations `move`, `allocate`, `deallocate`,
  `try_end`, and `module_attribute` must be read from disassembly instead.
  Fact fields now escape backslashes, tabs, newlines, and
  carriage returns; use `Argus.Tsv` when reading or writing them. Missing
  relation files raise `Argus.MissingRelationError` instead of meaning an
  empty relation. Relations used only by in-process passes are exported only
  when a selected custom program reads them.

### Added

- Incremental extraction, solving, and finding construction backed by roux.
  Unchanged inputs reuse cached results; extractor edits invalidate the affected
  producer. Standalone rule comments and blank lines do not invalidate solves.
  The store uses `ARGUS_CACHE_DIR`, then `$XDG_CACHE_HOME/argus/store`, then
  `~/.cache/argus/store`; `ARGUS_NO_CACHE` uses a temporary store.
- The `rebar3_argus` plugin is available on Hex.
- Process and ETS identity tracking through parameters, return values, state,
  closures, messages, registrations, and the process dictionary. A bounded
  fallback prevents large points-to analyses from exhausting their budget.
- A `races` concern for registry, ETS, and Mnesia check-then-act races, including
  lost updates, missing-row crashes, stale refills, uniqueness checks, and
  publishing an index before the referenced row exists. Findings identify the
  competing operation and the harm it can cause, including across helpers.
- Mailbox findings for messages a server or spawned process cannot handle,
  repeated timer loops and subscriptions, and message registrations during a
  LiveView's static render. Sources include timers, monitors, sockets, ports,
  node events, linked exits, task results, and late replies to timed receives.
- Findings for local-only BIFs applied to potentially remote pids, RPCs to
  unexported functions, and files, sockets, or ports dropped without closing.
- Findings for named ETS tables created in a server's `start_link`, socket
  calls without timeouts inside callbacks, synchronous calls to self, and
  Broadway producers that keep fetching while draining.
- Unsafe decompression checks and request entries for Phoenix controller
  actions, WebSock handlers, and ThousandIsland handlers. Input tracking now
  follows regex results, template assigns, helper returns, and more conversions.
- Optional priors for a value's source, whether a peer answers locally, and
  whether code is used only by tools or tests. Findings retain their structural
  evidence and label any heuristic severity adjustment.
- `Argus.Driver` and `Argus.Located` provide shared project execution and
  source locations for frontends. Findings and related frames carry `file`,
  `line`, and `end_line`.
- Corpus support for pinned OTP/Elixir versions, project subdirectories,
  umbrella apps, and Git submodules.

### Changed

- Coupling findings now identify state or registrations lost when a sibling
  restarts. Calls between siblings alone no longer imply restart coupling.
  ETS restart checks ask whether the reader outlives the owner; owner-lifetime
  uncertainty stays at `:info`.
- Monitor findings are unified as `mailbox.monitor_leak`, with evidence that
  repeated execution leaves a previous monitor live. `unconsumed_monitor` and
  `monitored_entry_removal` are removed. Timed-wait leaks are now warnings.
- Retire `mailbox.partial_handler`: a missing catch-all alone is no finding.
  `unhandled_info` reports concrete message sources, and `unhandled_timeout`
  reports gen_statem timeouts with no matching clause.
- Code execution reachable from a request is at least a warning; proven input
  flow remains an error. Recognized tooling and test-support code is graded
  one severity lower, subject to that floor.
- `reply_defect` kinds `self_call`/`self_cast` become
  `unhandled_call`/`unhandled_cast`. In
  `coupling.rest_for_one_orphaned_children`, `confidence` becomes `basis`,
  and its `named` value becomes `resolved`.
- Shared models distinguish process ownership, code that runs once or repeats,
  startup before acknowledgement, exit trapping at a call site, and named or
  unnamed ETS tables. Analyses use these definitions consistently.

### Fixed

- Supervision extraction handles more Erlang and Elixir child-spec forms,
  runtime list construction, helpers, overrides, and shorthand restart/type
  settings. OTP starts also identify callback behaviours when an attribute is
  absent.
- Startup and blocking checks distinguish local locks from cluster locks,
  finite retries from unbounded retries, and a caller's work from spawned work.
  Awaited tasks still contribute dependencies; acknowledged startup work does
  not hold the parent. Call cycles may contain more than two servers.
- Shutdown checks follow the supervisor's `:shutdown` reason through helpers,
  respect stop order, and require the relevant call to be protected by its
  exception handler. Cleanup of an owned ETS table that dies automatically is
  not reported as lost cleanup.
- Task and monitor checks account for the actual reply handler, release path,
  process, and ref. An unrelated handler or demonitor no longer suppresses a
  leak. Ignored Task.Supervisor starts matter only when a child limit may apply.
- gen_statem extraction follows event redispatch and helper transitions;
  self-loops no longer hide terminal or unreachable states. Only returned
  timeout actions count as armed.
- Unsafe-input checks respect finite allowlists while preserving findings for
  input that escapes them. Literal commands found on `PATH` stay safe, while
  dynamic shell or interpreter arguments remain code-execution sinks.
- Effects checks recognize `Repo.transact`, more network and broadcast APIs,
  and effectful BIFs. They associate each transaction with its own closure and
  report spawned work at the spawn, rather than duplicating its later effects.
- Secret classification distinguishes secret values from public keys and
  references to secrets. TLS checks use each connection's options instead of
  an unrelated `:verify_peer` elsewhere in the module.
- Findings and evidence point to the relevant call, clause, field, or module
  declaration. One malformed result row degrades that row without discarding
  the rest of its analysis.
- Extraction handles improper literals, register lifetimes, exception paths,
  and binary construction consistently. A failed extractor preserves the
  module's other facts and reports the failure. Facts are deterministic across
  VMs and do not invoke the analyzed code's `Inspect` implementations.
- Souffle processes stop when their caller dies or their deadline expires.
  Concurrent derivations no longer overwrite or remove one another's outputs.

## 0.19.0 — 2026-09-22

### Added

- Track request data into unsafe operations through `call_arg_derived` and
  `sink_arg_derived`. Proven flow is an error at any call depth; unproven paths
  retain their distance-based severity.
- Detect process API calls that differ from the program's prevailing result
  or exception handling (`failure.inconsistent_handling`).
- Detect registry and ETS check-then-act races. Atomic updates and handled
  `{:error, {:already_started, pid}}` outcomes avoid the corresponding finding.
- Optional model priors for secret fields, input sources, and process roles.
  `priors: :off` is the default; `:cached_only` is offline and deterministic,
  while `:live` requires `TYPESAFE_API_KEY`. `mix argus.priors` manages cached
  answers. Priors may add findings or adjust severity, never remove structural
  findings. Results gain `provenance` and `confidence` fields.

### Changed

- Fact schema advances to 42. `name_lookup` replaces `whereis_call`; new facts
  cover data flow, result handling, guarded creates/writes, and priors.
  `sink_reachable` gains `source` and `permille`; `sibling_dependency` gains
  `basis` and `permille`.

### Fixed

- Preserve dataflow through binary construction and matching.

## 0.18.1 — 2026-09-21

### Fixed

- Remove compiler warnings from interleaved callback clauses and misplaced
  function documentation.

## 0.18.0 — 2026-09-21

### Changed

- Consolidate output relations by defect, using columns to distinguish
  variants. Custom consumers must update to these relation names:

  | Concern | Previous relations | Replacement |
  |---|---|---|
  | `coupling` | `one_for_one_coupling`, `suspect_nonpermanent_dependency`, `cached_sibling_pid` | `sibling_dependency` |
  | `effects` | `purity_violated`, `effect_in_transaction` | `effect_in_context` |
  | `failure` | `swallowed_error`, `erpc_transport_unhandled`, `rpc_result_unhandled` | `unhandled_failure` |
  | `failure` | `unchecked_start_child`, `whereis_race` | `unchecked_result` |
  | `failure` | `unlinked_spawn`, `exit_in_callback` | `orphan_process` |
  | `shutdown` | `cleanup_never_runs`, `cleanup_unclear`, `terminate_may_be_truncated` | `cleanup_defect` |
  | `shutdown` | `trap_exit_without_handler`, `trap_exit_without_exit_clause` | `unhandled_exit_signal` |
  | `shutdown` | `terminate_calls_sibling`, `callback_stops_sibling` | `teardown_touches_sibling` |
  | `shutdown` | `deliberate_termination_while_monitored` | `kills_monitored_child` |
  | `mailbox` | `handle_info_without_catchall`, `handle_info_partial`, `nolink_messages_unhandled`, `statem_timeout_unhandled`, `state_missing_info_catchall` | `partial_handler` |
  | `mailbox` | `leaked_monitor`, `monitor_never_released`, `monitor_ref_discarded` | `unconsumed_monitor` |
  | `mailbox` | `leaked_async_task`, `yield_on_linked_task`, `linked_task_in_library` | `task_result_defect` |
  | `mailbox` | `unhandled_self_message`, `never_replies`, `call_never_replied` | `reply_defect` |
  | `blocking` | `timeout_chain_risk`, `blocking_cast_handler`, `timeout_insufficient` | `call_chain` |
  | `blocking` | `infinity_timeout_in_chain`, `rpc_without_timeout`, `rpc_in_genserver_callback`, `global_blocking_op` | `unbounded_wait` |
  | `blocking` | `blocking_receive_in_callback`, `receive_in_callback` | `receive_in_callback` |
  | `startup` | startup dependencies, ordering, supervisor calls, locks, and remote operations | `blocks_on_peer` |
  | `startup` | `blocking_recv_in_init`, `connect_in_init_without_backoff` | `unbounded_effect_in_init` |
  | `startup` | `init_timeout_deferral`, `continue_crash_loop_risk` | `deferral_defect` |
  | `startup` → `blocking` | `mutual_continue_deadlock` | `call_cycle`, with `phase = continue` |

- An init call to a later sibling produces one deadlock finding, with the
  supervision tree as evidence, instead of separate deadlock and order findings.
- Call-cycle edges, bottleneck callers, and sink endpoints become related
  evidence rather than standalone findings. Use `Argus.Findings.build/2` to
  attach them and `Argus.Analysis.finding_relations/1` to list finding outputs.
- Support per-variant deduplication keys and empty leading/trailing CSV columns.

## 0.17.2 — 2026-09-21

### Fixed

- Preserve Unicode and comments when `mix argus.migrate encore` rewrites pinned
  counts. Zero counts spanning multiple concerns now migrate to each concern.
  `--analyzer` limits which analyzer maps are changed.

## 0.17.1 — 2026-09-21

### Fixed

- Include `mix argus.migrate` and `Argus.Migrate`, omitted from the 0.17.0 tag.

## 0.17.0 — 2026-09-21

### Changed

- Group analyses by the defect they report. Old names remain aliases for two
  minor releases, and findings gain a `concern` field. The migration is:

  | Previous analysis | Concern |
  |---|---|
  | `atom_safety`, `request_surface`, `unbounded_dynamic_children` | `unsafe_input` |
  | `secret_exposure`, `tls_verification` | `exposure` |
  | `purity`, `transaction_safety` | `effects` |
  | `timeout_chain`, `call_cycle`, `process_bottleneck`, `callback_receive` | `blocking` |
  | `one_for_one_coupling` | `coupling` |
  | `sync_call_in_init`, `deferred_startup_deadlock` | `startup` |
  | `shutdown_safety` | `shutdown` |
  | `unlinked_spawn` | `failure` |
  | `message_contract`, `reply_contract` | `mailbox` |
  | `unsafe_task` | `failure` for ignored starts; `mailbox` for task lifetime/replies |
  | `monitor_leak` | `shutdown` for deliberate termination; `mailbox` for leaks |
  | `process_registry` | `structure` for duplicate names; `failure` for unchecked lookups |
  | `gen_statem` | `state_machine` for state structure; `mailbox` for replies/messages |
  | `supervision` | `coupling`, `structure`, `startup`, `shutdown` |
  | `distributed` | `blocking`, `structure`, `startup`, `failure` |
  | `error_handling` | `blocking`, `startup`, `shutdown`, `failure`, `mailbox` |

- Add named analysis sets: `:all`, `:default`, `:security`, `:effects`, `:otp`.
- Add `mix argus.migrate encore MANIFEST` to migrate pinned counts and identify
  counts that require review because their old analysis spans several concerns.

## 0.16.0 — 2026-09-21

### Changed

- Consolidate shared call-reachability, closure, receive, exception, effect,
  process, supervision, and startup definitions in the Datalog client library.
  Finding behavior is unchanged.

## 0.15.0 — 2026-09-16

### Changed

- Match timer cancellation to the timer's actual state field, including helper
  functions. A flush must accept that timer's message. Findings name the field
  and message, with separate verdicts for distinct timers.
- Schema 36 adds `timer_ref`, `timer_cancel`, `timer_store`, `returns_call`,
  `recv_pattern`, and `call_arg_field`; `timer_arm` gains `literal`.

## 0.14.1 — 2026-09-16

### Fixed

- Recognize blocking receives as timer flushes, including a receive used only
  when `cancel_timer` returns `false`.

## 0.14.0 — 2026-09-16

### Added

- Findings for unchecked RPC failure results, timer cancellation without a
  flush, unhandled `async_nolink` task messages, startup connects without a
  deferral path, callbacks stopping supervised siblings, and cached sibling
  pids under `one_for_one`.
- Schema 35 adds `rpc_result`, `callback_ref_head`, and `timer_arm`.

### Fixed

- Recognize gen_statem generic timeouts built at runtime or returned as a
  single action. Match their event type correctly and count them as a
  reconnect path.

## 0.13.2 — 2026-09-16

### Fixed

- Count a gen_statem timeout as armed only when the action reaches the
  callback's return.
- Require dual-restart-authority findings to monitor the child that was
  started, and resolve the correct argument of `:erlang.monitor/2`.
- Classify monotonic-time calls as time effects, avoiding cleanup warnings for
  terminate callbacks that only timestamp and log.

## 0.13.1 — 2026-09-16

### Fixed

- Read callback catch-alls across clause heads and shared tests without
  mistaking state patterns or body fallbacks for message coverage.
- Count Elixir's `send/2`, as well as Erlang's send instruction, as a source of
  self-messages.

## 0.13.0 — 2026-09-16

### Added

- A corpus of before/after bug-fix pairs, with `mix argus.corpus fetch|tally`
  and `mix argus.pins` for maintaining corpus inputs.

### Changed

- Schema 34 records catch tags per clause and exception class; `catch_tag`
  gains `class`, and unused `catch_handler` is removed.
- Missing-catch-all findings require an identifiable mailbox source. Catch-all
  detection asks whether every message is accepted, independent of state shape.
- Follow ETS table names through helper parameters and attribute work to the
  process whose callbacks run it.
- Startup checks include bare receives; foreign-child checks include
  Task.Supervisor. Calls protected by a matching `:noproc` catch stay quiet.
- Resolve dynamic process targets more conservatively from message tags.
  Cycle-edge and timeout-chain outputs gain an inference column (`tag` or
  `static`), and findings identify inferred edges.

### Fixed

- Preserve gen_statem caller/event aliases when revisiting control-flow blocks.

## 0.12.1 — 2026-09-16

### Fixed

- Attribute foreign children and ETS reads to the process running the code,
  including work in helper modules.
- Recognize gen_statem replies deferred by retaining `from` in a tuple or a
  saved event register.

## 0.12.0 — 2026-09-16

### Added

- Resolve dynamic process-call targets from unambiguous message tags, staged
  in `call_tag.facts`.
- Findings for partial message handlers, terminate callbacks calling siblings,
  foreign dynamic children, permanent ConsumerSupervisor children, competing
  restart authorities, and shared state initialized after children start.
- Findings for incomplete `:noproc` catches, unhandled erpc transport errors,
  ETS reads during owner restarts, unbounded socket/receive waits in init,
  gen_statem calls with no reply, and linked-task lifetime mistakes.
- Schemas 32–33 add unreplied gen_statem calls, child restart policies,
  post-start calls, `:DOWN` matching, and exception-handler facts.

### Changed

- Call-chain and message analyses read staged tags instead of positional
  bytecode relations, reducing unnecessary recomputation.

### Fixed

- Do not treat a dynamic call handled by another module as a self-message.

## 0.11.0 — 2026-09-16

### Upgrade notes

- The package and OTP application become `panoptes`; update dependencies and
  application references from `:argus` to `:panoptes`. The `Argus` namespace
  stays the same. This rename is superseded by `argus_beam` in 0.20.
- Remove `mix argus`, `scripts/analyze_project.exs`, and `Argus.Report`.
  At this release, Scry provides project integration and Argus provides the
  engine API. `mix argus.gen.dl` remains a maintainer task.

## 0.10.0 — 2026-09-16

### Added

- Interned fact storage through `Argus.Symbols`, a pluggable symbol store, and
  `format: :interned` in `Argus.Pipeline.extract/2`. `Argus.Facts.intern/2`,
  `materialize/2`, and `decode/2` convert between fact representations.

## 0.9.1 — 2026-09-16

### Fixed

- Report unchecked `Process.whereis/1` results rather than every lookup.
  Schema 31 adds the `whereis_call.checked` column.
- Treat literal commands with dynamic argv as safe from shell injection.
  Shells and interpreters with dynamic arguments remain sinks.

## 0.9.0 — 2026-09-12

### Changed

- Stream extracted facts per module instead of holding the whole program's
  facts in memory. Stage only relations used by the selected analyses.
- Replace full call-graph closures in built-in analyses with searches seeded
  by the operations each rule needs. `call_reachable` remains available to
  custom programs; `same_process_reaches` is removed.
- Limit concurrent Souffle solves to four by default; `:concurrency` overrides it.

### Fixed

- Remove `mix argus` work directories after a run.

## 0.8.1 — 2026-09-12

### Changed

- Fail before extraction when Souffle is missing and show installation guidance.

## 0.8.0 — 2026-09-12

### Changed

- Consolidate shared Datalog definitions, call-site indexing, and API extraction.
  Extractors declare their relations through `relations/0`.
- Schemas 29–30 move `tuple_literal` to layer 1 and standardize `rpc_call`
  timeouts: `-1` for infinity, `0` for unknown.
- Return only declared analysis outputs and clean up generated directories.
  `Argus.Findings.run/2` accepts an existing `:facts_dir`.

### Fixed

- Recognize Erlang application-owned ETS tables and resolve gen_statem state
  function IDs correctly. Do not treat unresolved via targets as modules.

### Removed

- Autoresearch tooling and batch harness scripts.
- `Argus.Origins`, `Argus.Resolution`, `Argus.Pipeline.read_facts/1`,
  `Argus.Facts.canonicalize/1`, the report `:facts` option, and
  `Argus.Schema.fetch!/1`, `arity/1`, `field_names/1`, `souffle_decl/1`.
- Souffle's `:fallback_rules` option and `_argus_mode` result key.
- The unused CFG client library and relations `module_info`, `import_ref`,
  `recv_end`, `make_fun`, `tuple_field_access`, `unhandled_op`,
  `deferred_reply`, `delayed_message`, `sync_call_via`, `via_tuple`,
  `registry_op`, and `gen_event_handler`.

## 0.7.3 — 2026-09-11

### Changed

- Lower the Elixir requirement to `~> 1.18`; OTP 28 remains required.

## 0.7.2 — 2026-09-11

### Changed

- Startup waits on a running server require an unbounded operation in its
  handler; starting a child alone no longer qualifies.
- Grade deliberate normal stops of permanent children as `:info`.
  Orphaned-child findings are warnings for resolved holders and informational
  when the holder is inferred.

## 0.7.1 — 2026-09-11

### Added

- Detect discarded monitor refs through schema 28's `monitor_ref_dropped` fact.

### Changed

- Follow monitor-lifetime helpers through closures and recognize bookkeeping
  removal outside callbacks.

## 0.7.0 — 2026-09-11

### Added

- Schema 27 records supervisor management calls, callback stop reasons and
  timeouts, gen_statem event clauses, and `handle_info` message coverage.
- Recognize calls/casts through gen_statem, GenStateMachine, and GenStage, and
  callback behaviours used by Connection and Postgrex wrappers.
- Findings for trapped exits without a handler, permanent children stopping
  normally, interruptible init timeouts, monitor lifetime mistakes, growing ETS
  tables, orphaned dynamic children, startup waits on supervisors, and
  unhandled gen_statem timeout events.

### Fixed

- Preserve child-spec order when literal and runtime elements are mixed,
  resolve default child modules from options, and form valid state-function IDs.

## 0.6.1 — 2026-09-11

### Changed

- Extract supervision trees outside Supervisor modules, follow child specs
  through helpers and comprehensions, and read runtime-built strategy options.
- Resolve callback modules in explicit start specs and reject unrelated tuples
  or behaviour modules mistaken for children.

## 0.6.0 — 2026-09-11

### Changed

- Schema 26 adds `conditional_call`; stage 0 adds `unconditional_call_edge`.
  Consumers projecting fact directories must supply the new stage output.
- `sync_call_in_init` gains `kind` (`conditional` or `unconditional`) and
  distinguishes optional blocking paths in its wording.

## 0.5.1 — 2026-09-11

### Changed

- Distinguish call and cast coupling. Cast-only dependencies are informational,
  and findings point to the coupling call.
- Startup calls with unknown ordering are informational; proven deadlocks
  remain errors. Modules with a `handle_info/2` are treated as task consumers.
- Omit embedded `file`/`line` metadata from literals to avoid invalidating
  semantic facts after source-only edits.

## 0.5.0 — 2026-09-11

### Added

- Structured findings through `Argus.run_analyses/2`, with source anchors,
  related locations, anchor labels, remediation help, and deterministic
  deduplication.
- Purity contracts through `Argus.Purity`, with verified, violated, and
  unprovable outcomes; callback-receive checks; and unsafe-operation checks
  rooted at request handlers.
- Generated Souffle declarations through `mix argus.gen.dl`, instruction-ID
  helpers, and line resolution through `Argus.Lines`.
- In-memory BEAM extraction, public `Argus.Pipeline.write_facts/2`, and
  `Argus.Analysis.run_rules/3` for consumers managing their own facts.
- Port extraction, broader DynamicSupervisor/via-name support, and
  post-dominators/control dependence in `Argus.Cfg`.
- Autoresearch commands for measuring and comparing corpus results.

### Changed

- Split positional data from stable facts: `function_entry` replaces the
  entry column of `function_def`; `supervisor_site` holds the tree location;
  `call_arg` loses its site and gains a separate `call_arg_forward` relation.
- Call and receive facts carry their enclosing function. Stage 0 materializes
  `call_edge` and `call_site`; built-in analyses no longer read `instruction`.
- Analysis outputs gain call-site and witness columns. Custom row consumers
  must update their positional readers, including the leading `id` in atom
  safety and `whereis_race` outputs.
- `line_info` resolves actual source lines for each instruction, including
  OTP 28 debug markers. `statem_state` gains `site`; `global_register` gains
  arity; `spawn_call` and other call facts carry more context.
- Extraction order and finding deduplication are deterministic.
- Use the workspace beam_spy dependency for its Line-chunk fixes.

### Fixed

- Do not verify purity through unknown protocol dispatch. Classify Path
  operations individually, honor local purity contracts, and resolve literal
  `apply` targets.
- Preserve dataflow through call arguments and results; handle improper lists
  and unknown values without crashing or emitting false literal identities.
- Avoid Souffle partial string conversions whose safety depended on evaluation
  order. Remove unused CFG materialization from ordinary solves.
- Recover supervisor children from runtime-built lists and keep same-module
  children with distinct registered names separate.
- Correct state discovery and initial-state extraction, avoid false synchronous
  chains through pure helpers, recognize propagated/re-raised exceptions, and
  require actual process interaction for startup ordering findings.
- Detect ignored start results and dependencies on temporary children. Do not
  report equal default timeouts as insufficient or global registration with a
  conflict resolver as lacking one.
- Give concurrent VMs separate temporary directories so runs cannot overwrite
  one another's facts.

### Removed

- Duplicate coupling/order findings, unused state-machine coverage output, and
  `Argus.Schema.Pin`. Schema versioning remains available to consumers.

## 0.4.0 — Unreleased

### Added

- Opt-in `coverage` analysis for unresolved extraction and missing detail:
  supervisors without children, servers or registered names without traffic,
  unused ETS tables, and state machines without transitions.
- `imprecision` facts and tracing helpers record where extractors fall back to
  unknown values. Tracing is disabled for ordinary analysis runs.

## 0.3.0 — Unreleased

### Added

- Deferred-startup checks for `handle_continue` cycles, later-sibling calls,
  parent-supervisor calls, and caught deadlocks that can become restart loops.
- gen_event calls, DynamicSupervisor children, PartitionSupervisor child specs,
  closure call edges, via names, delayed messages, and deferred replies.
- Better parameter, destructuring, and pure-BIF resolution. `:global` lock
  checks distinguish retrying operations from zero-retry attempts.

### Changed

- Include deferred-startup checks in the default correctness set.
- Remove the unused `process_monitor` relation.

## 0.2.0 — Unreleased

### Upgrade notes

- Rename `Argus.Extract`, `Argus.Normalize`, and `Argus.Emitter` to
  `Argus.Pipeline`, `Argus.Pipeline.Normalize`, and `Argus.Pipeline.Emit`.
- Remove the generic dataflow analyses (`cfg`, `callgraph`, `callgraph_ctx`,
  `reachability`, `reaching_def`, `liveness`, `dominators`, `loops`,
  `tail_call`, `constant_propagation`, `function_summary`, `message_flow`),
  plus `phoenix_security` and `resource_lifecycle`. Custom rules can still
  use the shared Datalog library.
- Inline `Argus.Souffle.CLI` into `Argus.Souffle` and remove DOT output.

### Fixed

- Discover dependencies through Mix's project paths and skip stale BEAMs for
  unloaded modules instead of crashing.

## 0.1.0

Initial research release with 28 analyses covering dataflow, BEAM/OTP defects,
and framework checks.
