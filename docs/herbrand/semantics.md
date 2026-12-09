# The meaning of a Herbrand program

This document says what a program means: which rows each of its relations
holds, given the rows of its inputs. An engine is correct when it gives those
rows. `Herbrand.Reference` implements this document.

The sentences an engine is held to carry an id (an `<a id="...">` in this
file's source, which a reader does not see). Every one of them has hand-written
cases in `Herbrand.Conformance`, which name the ids they test, and a test
holds the two lists to each other. The cases run against the reference engine
here, and against FlowLog where a host has one: argus, the analyzer Herbrand
was written for, runs every case on the FlowLog revision it pins.

Some features are not FlowLog's own: demand, an instance's bindings and
names, inline relations, ranges, witness columns, preference, union values
and lists, and closed and sealed types (`t:Herbrand.Pass.feature/0`). FlowLog
runs a program that uses one after a lowering pass (`Herbrand.Pass`) has
rewritten it, and the cases hold the rewritten program to the same answers.

A rule here is normative. Where FlowLog does something else today, the rule
carries a line that starts **FlowLog today**, and the section "Where FlowLog
differs" lists them all. Every statement about FlowLog was established by
reading the fork and by running a program against it.

The program meant is one `Herbrand.Check` accepts. A program it refuses has no
meaning.

Rules, types and expressions are written here as a rule module writes them,
which [the reference](reference.md) lists: `rule head, do: body`, `rem(a, b)`,
`a ** b`, `a <> b`, `count(body)`. FlowLog's text spells some of these
otherwise (`head :- body.`, `a % b`, `a ^ b`, `cat(a, b)`, `count : body`,
`True`), and the cases of `Herbrand.Conformance` are written in that text,
which `Herbrand.Dl.Parser` reads. Where this document means FlowLog's text,
it says so.

## Programs

A program declares relations and types, and holds rules, facts, and the
directives `input`, `output` and `limit`.

<a id="component.instance"></a>A component is a set of statements, and an instance is those statements under
the instance's name: the relation `reach` of the instance `walk` is the
relation `walk.reach`. <a id="component.scope"></a>A component's statements follow those of the component
it inherits. Inside a component a name is the component's own relation if it
declares one, else a relation of an enclosing instance, else a global one. A
type a component declares is its instance's own, as a relation is
(`walk.target`). <a id="component.parameter"></a>A type parameter is a type a component names and leaves to
its instances (`type target`): an instance gives it a type of the scope the
instance is made in (`instance walk = Reach[target: symbol]`), and holds it as
an alias of that type, so one walk carries a name in one instance and a number
in another. A parameter declared with a type (`type node, default: symbol`) is
that type in an instance that gives none, and an instance that gives no type
to a parameter with none is refused (`H0208`). A
program means what it means with every instance written out
(`Herbrand.Program.flat/1`), which is the program the checker elaborates and
every reader after it reads. <a id="component.bind"></a>An instance may give a member of its component a
relation of the scope the instance is made in (`instance walk = Reach, edge:
calls`), which means the rule `rule walk.edge(from, to), do: calls(from, to)`,
with a variable for each column of the member: the member holds the relation's rows,
beside whatever other rules derive for it. <a id="names.case"></a>Names match without regard to case.

<a id="solve.reached"></a>A solve computes the relations some output depends on, through any atom of a
rule's body. A relation no output depends on is not computed, its inputs are
not read, and its limit is never reached.

## Values

A value is an integer, a string, a boolean, a float, a tuple of values, a
union value or a list. Every column has one type, and a row holds a value of
each column's type.

- <a id="value.integer-types"></a>The integer types are `int8`, `int16`, `int32`, `int64` and their unsigned
  forms. `number` is `int32`.
- A string (`symbol`) is a sequence of Unicode characters.
- <a id="value.tuple"></a>A tuple type has a fixed number of typed fields. Two tuples are equal when
  their fields are.
- <a id="value.subtype"></a>A subtype (`type id :: subtype(symbol)`) has its parent's values. A cast changes no
  value.
- <a id="value.closed"></a>A closed type (`type restart :: one_of("permanent", "transient")`) is a
  subtype of `symbol` that lists its members, and its values are those. A
  program writes only members where the type is held: a string there that is
  none is refused (`H0505`), in an atom, a head, a fact, a term, a record,
  under a cast to the type, or compared with a value of it. And no rule makes
  a value of it any other way: a cast of a value to the type, and a computed
  string where the type is held, could be any string and are refused
  (`H0508`), in every rule. So a value of the type that a rule derives is a
  member written out, or one read from a column of the type. A row holds the
  string. An input's rows are held to the members where they are given
  (`input.refused`): a string that is none, in a column of the type or in a
  record's field, a union value's or a list's element of it, is refused there,
  the one place it could come in. So a value of a closed type is a member in
  every row of every solve.
- <a id="value.sealed"></a>A sealed subtype (`type name :: subtype(symbol), made_by: [spelled]`) is a
  subtype whose values a rule does not make by saying so. A value of it is
  given, stated or made: given in an input's rows, stated by a fact of any
  relation, or made by a rule of a relation the type names, where
  `as(value, name)` or a constant stands. A fact needs no licence, since it
  is a row the program's author wrote out and derives nothing, as an
  input's row is. In any rule but a maker's that cast is refused (`H0507`),
  and so are a constant written where the type is held and a computed
  value (`a <> b`, a count) derived there, in a head's column or in a field
  of a term or a record built there. A
  cast to a record type that holds the sealed type is a cast to the sealed
  type of what stands in that component. A column of the type still joins
  a column of its parent, and the variable is then of the type. Nothing
  else is different: a row holds the value, and an input's rows are whatever they are given.
- <a id="value.union"></a>A union type names its constructors, each with typed fields. A value of the
  type is one constructor and a value for each of its fields.
  Two unions may declare a constructor of one name; they are two
  constructors, and a value of one union is no value of the other. A term
  names its constructor alone, and is of the union its place holds: the
  column of the atom, head or fact it is an argument of, the field of the
  term around it, the other side of its comparison, or the union `as` names
  (`as({:nowhere}, place)`). A term of such a name in a place that holds no
  union is refused (`H1111`).
- <a id="value.list"></a>A list of `t` is empty, or is a head of type `t` and a tail that is a list of
  `t`. A list type is known by its name: two list types of one element type
  are two types, and a value of one is no value of the other.
- <a id="value.equal"></a>Two union values are equal when they are of one constructor and their fields
  are equal. Two lists are equal when both are empty, or their heads are equal
  and their tails are.
- <a id="value.compare"></a>Union values and lists compare with `=` and `!=` only. They have no order,
  no arithmetic and no string function, and are no lattice value and no
  witness (`H1110`).
- <a id="value.recursive"></a>A union or a list type may hold values of its own type, in a field or
  through other types. A value is finite: it is built from values that exist.

<a id="value.set"></a>A relation is a set of rows: a row is in it or not, however many ways it is
derived.

## The model

<a id="model.strata"></a>The relations are put in strata. A relation depends on every relation its
rules read. Relations that depend on each other in a circle form one stratum,
and a stratum comes after every stratum it reads.

<a id="model.rounds"></a>Strata are solved in order, each in rounds. A stratum's seeds are its
relations' input rows and facts. Each round holds the seeds and every row the
stratum's rules derive from the round before, with the earlier strata read as
solved. The stratum's relations are those of the first round that equals the
round before it.

<a id="model.least"></a>In a stratum with no lattice column a round only adds rows, and the result is
the least model of the stratum's rules: the smallest relations that hold the
seeds and are closed under the rules.

<a id="model.holds"></a>A relation holds its input rows, its facts, and what its rules derive. A rule
may derive rows of an input relation.

## Rules

A rule has one or more heads and a body. The body is a conjunction of
literals: atoms, negated atoms, comparisons, string tests, ranges and
disjunctions.

A binding gives each variable of the rule a value. The body holds for a
binding when every literal does:

- <a id="rule.atom"></a>An atom holds when its relation has the row its arguments spell. `_` in an
  atom matches any value. A variable written twice has one value.
- <a id="rule.comparison"></a>A comparison holds when both sides have a value and the values compare as
  the operator says.
- <a id="rule.equality"></a>`x = e` is a comparison. When nothing else gives `x` a value, it is the
  equality that does. A tuple on one side of `=` is matched field by field,
  and `_` there matches any value.
- <a id="rule.disjunction"></a>A disjunction holds when one of its alternatives does. A rule with a
  disjunction means the same as one rule for each alternative.

<a id="rule.heads"></a>For every binding the body holds for, each head derives the row its arguments
evaluate to. A rule with several heads means the same as one rule for each
head, each with the whole body. A head's arguments are expressions.

### Terms

A term spells a union value or a list: a constructor with a term or an
expression for each of its fields, the empty list, or a head and a tail.

<a id="build.term"></a>**Building.** A term in a head, or on one side of `=` where every variable in
it has a value, is the value it spells. <a id="build.total"></a>Building never fails and has no other
effect: a value is not a row, and a term that is only compared derives
nothing. A term with a field whose expression has no value has no value
itself, as any expression ("Expressions with no value").

<a id="match.term"></a>**Matching.** A term on one side of `=` whose other side has a value holds for
the bindings under which the term spells that value: none when the
constructors differ, or the list is empty where a head and a tail are
spelled, and otherwise one, field by field. <a id="match.wildcard"></a>`_` in a term matches any
value. <a id="match.atom"></a>A term as an atom's argument means a variable there and that
equality: the atom holds for the rows whose column holds a value the term
spells. <a id="match.negated"></a>A term in a negated atom binds nothing: every variable in it has
its value from elsewhere (`H0612`), `_` there matches any value, and the atom
holds when its relation has no row the arguments spell.

<a id="match.apart"></a>**Apart.** `value != term`, where the term is a constructor's and holds `_`,
holds when the value is none the term spells: it is of another constructor,
or of the term's own with a field that is not what the term gives it. So
`s != {:param, _}` says `s` is no `param`, and `s != {:part, site, _}` that it
is no part of `site`. Nothing is bound, and nothing is negated: the test
reads no relation, and stands inside a recursion. The `_` are fields of
constructors and components of records in the term, at any depth; the value
holds none. Anywhere else a `_` beside `!=` is a value nothing gives (`H0604`):
in a list, in a record that stands alone, on both sides. With no `_` the
comparison is the plain one, of two values.

### Ranges

<a id="range.values"></a>`x = range(a, b)` holds for each whole number `x` from `a` toward `b`, and
not for `b`: `a`, `a + 1` and so on up to `b - 1` where `a` is less than `b`,
`a`, `a - 1` and so on down to `b + 1` where it is greater, and no number
where the two are equal. <a id="range.binds"></a>It gives `x` its value as an atom gives a variable
one, and a rule may have no other literal that reads rows. Where something
else gives `x` a value too, the range tests it, as it tests any value that is
no variable (`3 = range(a, b)`).

- <a id="range.type"></a>`a` and `b` are integers of one type, which is the type of the range's
  numbers and of an `x` that nothing else gives a type. A constant among
  them takes the type of the others, and of what `x` is written into where
  all are constants. A value of another integer type is held to the range
  as it is to any number (`integer.widening`): `x = range(a, b)` holds
  where a number of the range equals `x` at the type the two meet at, so a
  wider `x` that is no number of the range's type is none of the range's.
- <a id="range.width"></a>A range of more numbers than its type's greatest number holds for no `x`:
  `b - a`, or `a - b`, is arithmetic of that type, and has no value where it
  leaves the type's width ("Integers").
- <a id="range.placed"></a>`range` gives many values where every other function gives one. It stands
  alone on one side of `=`, in a rule's body, and nowhere else: not in a
  head, an atom, an aggregate or another expression (`H0905`).

FlowLog has no `range`. `Herbrand.Pass.Range` gives each one a relation of
its numbers, asked for by the ends the rule gives it and found by doubling,
and the rule reads that relation.

### Inline relations

<a id="inline.written"></a>A relation may be inline. It is its rules: a rule that reads it with a
positive atom means the same as one rule for each rule of the inline
relation, with that rule's body in the atom's place, its variables kept apart
from the reader's, and each argument of the atom held equal to what the
rule's head has in that column. A fact is a rule with no body. `_` in the
atom holds nothing equal: that column of the head is not read. A value the
head computes there has to exist all the same, as it does in every row of a
relation: a rule whose head computes there a value that has none (`x / 0`, a
`max` over nothing) is no way the atom holds. A variable the head has there
is given nothing by the `_`, and nor is one of a value there that always has
one, such as `as(y, int32)`.

- <a id="inline.reader"></a>A rule of an inline relation may leave variables of its head to the rule
  that reads it: `rule small(x), do: x < 3` holds of no rows that could be listed,
  and of every `x` a reader gives it that is less than 3. Each rule that
  comes of writing it in is held to "Rules" as any rule is. So a reader that
  gives no value to a variable the rule's body reads (`small(_)`) is refused,
  at its atom (`H0601`, `H0602`). A rule whose head holds a constant where
  the atom holds another is written in too, as a rule no row can match: it
  derives nothing, and is held to give its variables values all the same
  (`H0614`), as its reader's own literals are held to everything a literal
  is. And a variable of the head that no literal
  of the rule names is in no literal of what is written in, for anything to
  bind: the rule says nothing of that column, and holds whatever its reader
  has there, `_` included. One the head holds in two columns, as in
  `rule dup(x, y, y), do: n(x)`, holds the two columns equal, and nothing
  else: where the reader has `_` in one of them, the other holds whatever
  the reader has there (`dup(x, _, z)` and `dup(x, z, _)` alike).
- <a id="inline.columns"></a>An inline relation is a relation, and an atom of it an atom: each argument
  is of its column's type, as any atom's is, whatever the relation's rules
  would make of another type written in. An integer of another type than its
  column's is refused where the atom stands (`H0401`), narrower or wider, so
  no inline relation is a condition of numbers of any width: its rules are
  read at its columns' types, whoever reads them. The reader names its value
  the column's type first (`wide = as(x, int64)`), or converts it. A rule of
  the relation that holds a variable of its head, which no atom of the rule
  binds, equal to a value gives the variable that value where its reader
  leaves it. So the value is of a type the variable's column holds, as a
  head's value is (`H0414`): with `v` of an `int8` column and `x` a `number`,
  `v = x` is refused, `as(v, number) = x` compares the two and leaves `v` to
  the reader, and `v = to_int8(x)` gives `v` the number where an `int8` holds
  it. One variable of the head in two columns of two integer types is of no
  one type (`H0401`).
- <a id="inline.strata"></a>An inline relation is in no stratum. A reader reads what the inline
  relation's rules read, in the way they read it: a negation there is a
  negation of the reader's.
- <a id="inline.negated"></a>An inline relation whose rules only test what they are given is a
  predicate: each rule's body is comparisons and string tests of its head's
  variables, with `or` and `not` among them, and holds no atom, no
  aggregate, and no value that may have none (arithmetic that can leave its
  type's width, a division or a remainder but by a constant above zero, a
  partial function such as `to_number`). What always has a value is a
  variable, a constant, a term or a record of such, `band`, `bor`, `bxor`,
  `bshr`, `bshru`, a division or a remainder by a constant above zero, and
  `<>`, `strlen`, `to_string`, `hash`, `min` and `max` of such. A negated
  atom of one that gives every column a value (no `_`, and no variable that
  nothing else binds: `H0602`, as of any negated atom)
  holds where no rule of the relation holds of those values, and is read so,
  with nothing computed: `not small(x)` with `rule small(x), do: x < 3` is
  `x >= 3`.
  A rule fails where one of its tests fails, so the negation of a relation of
  several rules, or of a rule of several tests, means the same as the rules
  it is written out as (`Herbrand.Pass.Inline`).
- <a id="inline.tested"></a>Any other negated atom, and an atom of an aggregate, ask whether rows
  exist, and read an inline relation as the relation its rules derive,
  computed as any other. Its rules then bind every variable themselves
  (`H0904`).
- <a id="inline.refused"></a>An inline relation has no rows to be given, written, limited or chosen
  among: it is no input and no output, has no limit, no lattice or witness
  column and no preference (`H0901`), and has a rule (`H0902`). It does not read itself,
  through inline relations alone: its rules would be written into themselves
  without end (`H0903`). It may read, and be read by, a recursion of relations
  that are not inline.

FlowLog has no inline relation. `Herbrand.Pass.Inline` writes each into its
readers, with the reader's values where the rule's variables stood and a
negated predicate as the opposite comparisons. The reference engine reads a
program through no such pass. It reads an atom of an inline relation as the
sentences above say it (`Herbrand.Reference.Inline`): a positive atom as its
rules' bodies, each with its variables apart and an equality for each column,
and a negated predicate as each rule holding of those values in no way. The
pass is held to its answers, on the cases and on generated programs. Where
every rule of an inline relation binds its head's variables itself, the
program means the same with `inline` taken off, which holds the reference
engine's reading in turn.

### Demand

<a id="demand.guard"></a>A relation may be demanded: its declaration names the columns of its own
that are the key (`demand: [:x]`), and so declares the demand relation, the
relation of the keys asked of it: `reaches_asked` for `reaches`, with a column
for each key column, of that column's type, in the key's order. The demanded
relation owns it: nothing else declares it, so it is there exactly where the
demand is. (A program built as data names its demand relation, which may be
any relation of those columns.) Each rule of a demanded relation means the
rule with one literal more in its body: the demand relation's atom, over the
values the rule's head has in the key columns. So the relation holds a row
only where the demand relation holds the row's key, and a rule is asked
nothing for any other. `demand: [:x]` on `reaches(x, y)` makes

```elixir
rule reaches(x, z) do
  edge(x, y)
  reaches(y, z)
end
```

the rule

```elixir
rule reaches(x, z) do
  reaches_asked(x)
  edge(x, y)
  reaches(y, z)
end
```

- <a id="demand.value"></a>A variable or a constant of the head stands in the atom as it is. Any
  other value (`x + 1`, a term, an aggregate) is asked for by its value: the
  atom holds a variable nothing else in the rule names, and the rule holds
  that variable equal to the value. The equality is a literal of the rule as
  any other ("Terms"): where the value is a term, it takes the key apart, and
  a variable of the term has its value from the key. So a head may take a
  key apart with nothing in the body to bind what it names:
  `rule appended([n | rest], right, [n | whole]), do: appended(rest, right,
  whole)` under `demand: [:left, :right]` is asked `appended_asked([n | rest],
  right)`. A variable inside a computation is bound by the rest of the body
  or not at all.
- <a id="demand.fact"></a>A fact is a rule with no body, so a fact of a demanded relation holds
  where the demand relation holds its key, and nowhere else.
- <a id="demand.ordinary"></a>The demand relation is a relation as any other: rules and facts derive
  it, or it is an input, and it may read the relation it guards, which is how
  a recursion asks for what it reads next. The atom is a positive literal of
  the rule, and the rule is held to "Rules", typed and stratified with it.
  Nothing is asked for unless a rule says so: no rule is made for the demand
  relation. A demanded relation that some rule reads, and whose demand
  relation nothing derives, holds no row in any solve, and is refused
  (`H1001`): it is what a program looks like with the rules that asked left
  out. Two relations asked by the same keys say so by a rule from one's
  demand relation to the other's. An inline demand relation, which only a
  program built as data can name, is its rules, written into the guard's
  place as into any atom's.
- <a id="demand.scope"></a>The demand relation is one of the scope its relation is declared in:
  both at the top level, or both in one component. A component's instances
  each have their own, so a rule of an instance's member, wherever it is
  written, is read with that instance's demand relation: a rule of
  `far.hop` with `far.hop_asked`.
- <a id="demand.read"></a>A rule that reads a demanded relation reads the rows it holds. Where a
  key is not asked for there is none, so a negation holds there and a count
  is 0, as of any relation with no such row. A rule that negates or counts a
  demanded relation at a key it brings and does not itself say is asked for is
  warned of (`H1007`), since it then holds where nothing asked: beside the
  negation, or inside the count, stands the demand relation's atom at that
  key, an atom of the demanded relation at it, or an atom that a rule of the
  demand relation asks by. Inside a count the demand relation's atom changes
  no answer. A count that ranges over the key, whose variable stands nowhere
  else in the rule, brings no key: it counts the rows there are, and is not
  warned of.
- <a id="demand.refused"></a>A key column is no lattice's and no witness (`H1002`). An input is not
  demanded, since no rule derives its rows (`H1003`), and an instance gives a
  demanded member no relation (`H1004`). A rule of several heads derives a
  demanded relation only where every head takes the same atom (`H1005`). A
  component's rule that derives a demanded relation of the scope around its
  instance is read with the guard in each instance, as any rule of the
  relation is. A demand relation that a program built as
  data names is of its relation's scope, is not the relation itself, has a
  column of each key's kind of value, and has no lattice or witness column
  and no preference (`H1009`).

FlowLog has no demand. `Herbrand.Pass.Demand` writes the atom ahead of each
rule's body, and the declaration says nothing more.

### Negation

<a id="negation.absent"></a>A negated atom holds when its relation has no row its arguments spell. Every
variable in it has a value from elsewhere in the body.

<a id="negation.stratified"></a>No rule negates a relation of its own stratum. A negation therefore reads a
relation that is already solved, lattice relations included.

### Expressions with no value

<a id="partial.no-row"></a>Some functions are partial. Where an expression has no value for a binding,
the literal or head that holds it does not hold for that binding, so the rule
derives no row from it. This is so wherever the expression sits: in a head, in
a comparison, in a negated string test, or in an equality whose variable
nothing reads.

The partial functions:

- <a id="partial.division"></a>`a / b`, `div(a, b)` and `rem(a, b)` have no value when `b` is 0.
- <a id="partial.to-number"></a>`to_number(s)` has a value when `s` is an optional `+` or `-` and then ASCII
  digits, with nothing around them, and the number fits `int32`.
- <a id="partial.substr"></a>`substr(s, start, len)` has a value when `start` is from 0 to the length of
  `s`, both included, and `len` is not negative. A `len` past the end takes
  the rest.
- <a id="partial.to-float"></a>`to_float(s)` of a string has a value when `s` spells a decimal (see
  "Numbers of two types") whose nearest `f64` is finite.
- <a id="partial.ftoi"></a>`trunc(x)` has a value when `x` is a number and, with its fraction dropped,
  fits `int32`: an infinity and a NaN have none.
- <a id="partial.to-integer"></a>A conversion to an integer type (`to_int8(n)` to `to_uint64(n)`) has a value
  when the type holds the number `n` is (see "Numbers of two types").
- Integer arithmetic has no value when its result leaves the type's width
  (see "Integers"). Float arithmetic always has a value ("Floats").

<a id="partial.negated-test"></a>A negated test of a value that does not exist does not hold either:
`not matches?(s, p)` drops the binding when `s` has no value.

## Aggregates

<a id="aggregate.body"></a>An aggregate is a value computed over the matches of its own body:
`count(body)`, or `sum`, `mean`, `min` or `max` of a target expression
(`sum(x, over: body)`). Its body is atoms and comparisons.

- <a id="aggregate.group"></a>A variable the aggregate shares with the rest of its rule selects a group.
  It has its value from outside the aggregate.
- <a id="aggregate.distinct"></a>The aggregate ranges over the distinct bindings of the other variables its
  body names. `_` is no variable: two matches that differ only where the body
  says `_` are one.
- <a id="aggregate.ops"></a>`count` is the number of those bindings. `sum` adds the target once for each
  binding, in the integers, and the sum is then held to its type's width.
  `min` and `max` are the least and greatest target, which is a number
  (`H0415`): the least or greatest string of a group is what a lattice
  column of strings keeps ("Lattice columns"). A `sum` of floats is in
  "Floats" (`float.sum`).
- <a id="aggregate.no-value"></a>A binding whose target has no value, or for which a comparison in the body
  has none, is no match.
- <a id="aggregate.empty"></a>`count` and `sum` of no match are 0. `min` and `max` of no match have no
  value, so the rule derives no row for that group.
- <a id="aggregate.once"></a>An aggregate with no group answers once. One with a group answers for each
  binding of the rest of the body, and so not at all when the rest of the
  body holds for nothing.

<a id="aggregate.stratified"></a>No aggregate reads a relation of its own stratum.

<a id="aggregate.mean"></a>`mean` of a target is a float, whatever number the target is: the sum of the
targets in the real numbers, divided by how many they are, and rounded once
to the nearest float of the type the mean is held at (an `f64` where nothing
says). An integer target is summed in the integers, whatever its width, and
a float target as a float `sum` is (`float.sum`), so a mean does not depend
on the order of its bindings. A `mean` of no match has no value. A rule
module writes it `mean(x, over: body)`, and FlowLog's text
`m = mean x : { ... }`.

## Lattice columns

<a id="lattice.keeps"></a>A relation may have one column typed `min(t)` or `max(t)`, over numbers or
strings. Its other columns are its key. The relation holds one row for each
key: of all the rows its inputs, facts and rules give for that key, the one
whose lattice value is least (`min`) or greatest (`max`). <a id="lattice.readers"></a>Every reader of the
relation, a negation or an aggregate included, reads those rows alone.

### Lattice reads in recursion

<a id="lattice.rounds"></a>Inside the stratum that defines it, a lattice relation is read as each round
left it, and a round's rows come from the round before alone ("The model"). A
value read there is not final: a later round may replace it with a better one,
a lesser one for `min` and a greater one for `max`.

<a id="lattice.read.monotone"></a>Every such read is monotone: what the rule derives from a value, it derives
from every better value too, or derives a row at least as good. `Herbrand.Check`
refuses a program with a read that is not (`H0703`), so a stratum's rounds only
ever add rows and improve values, and they reach the least relations that hold
the seeds and are closed under the rules, whatever order rows are found in.

A lattice read is the argument that a positive atom gives the lattice column
of a relation `L`, in a rule whose head's relation is in the stratum of `L`.
Rules are read as rewritten: a variable that an equality gives its value is
the value, wherever the variable stands. An atom of `L` in a rule of a later
stratum reads final values, and is no lattice read.

- A read of `_` reads nothing.
- <a id="lattice.read.constant"></a>A read that is a constant is refused: a better value does not match it.
- A read that is a variable makes the variable *falling* when `L` keeps the
  least value and *rising* when it keeps the greatest.

An expression is falling when no improvement of the variables it reads makes
it greater, and rising when none makes it less:

- a constant, or a variable that is no lattice read, is both;
- `a + b` is falling when both are, and rising when both are;
- `a - b` is falling when `a` is falling and `b` rising, and rising when `a`
  is rising and `b` falling;
- `a * k` and `k * a`, with `k` an integer constant, is as `a` when `k` is not
  negative, and the other way round when it is;
- `as(a, T)` is as `a`, and so is a conversion to an integer type
  (`to_int64(a)`), which is the number it is given: like arithmetic, it is
  judged over the integers and not at a type's width;
- any other expression that reads a falling or rising variable is neither.

Beside its read, a falling or rising variable stands only:

- <a id="lattice.read.flow"></a>in the head, in a `min` column inside a falling expression or in a `max`
  column inside a rising one (`d`, `d + 1`, `d + w`);
- <a id="lattice.read.test"></a>in a comparison `a < b` or `a <= b` whose `a` is falling and whose `b` is
  rising (`d < 5` of a `min`; `b > a` and `b >= a` are the same comparisons).

<a id="lattice.read.refused"></a>Anywhere else it is refused: in another atom or a second time in its own, in
a negated atom, in an aggregate, in a plain column of the head, in a lattice
column of the other direction, in `=` or `!=`, in `matches?` or `contains?`.

Falling and rising are judged over the integers. A value that leaves its
type's width on its way round a recursion is the matter of "Integers", and a
recursion whose values improve for ever (a `max` of `d + 1` round a cycle) has
no last round and no meaning: no check finds either.

The check is conservative. It refuses reads that do no harm, such as `d / 2`
into a `min` column, and recursions whose rounds happen to settle, such as a
value copied into a plain column and fed back unchanged.

**FlowLog today.** FlowLog accepts a read that is not monotone. It computes
rounds as written, and may not terminate on one: with the rule `depth(y, d +
1)` of the body `depth(x, d)`, `edge(x, y)` and `d < 5`, over a `max` column
and a cycle of edges, no round equals the one before it.

### Witnesses

<a id="witness.keeps"></a>A lattice relation may have witness columns (`witness(t)`), which remember the
row a lattice value came from. Its key is then its columns that are neither
the lattice column nor witnesses, and it holds one row for each key: of all
the rows its facts and rules give for that key, those whose lattice value is
least (`min`) or greatest (`max`), and of those the one row whose witnesses
are least. <a id="witness.order"></a>Witnesses are numbers or strings and order as those do. Two rows'
witnesses are compared column by column, in the order the columns are
declared, and the least is kept whichever way the lattice column faces. So the
row held never depends on the order rows are found in.

<a id="witness.readers"></a>A rule of a later stratum reads the rows the relation holds, and a witness
there is a column as any other: it may be joined on, tested, negated and
counted.

<a id="witness.rounds"></a>Inside the stratum that defines it, the relation is read as each round left it,
witnesses included. A later round may replace a row with one of a better
lattice value, or with one of the same value and lesser witnesses.

<a id="witness.carried"></a>A rule of that stratum therefore reads a witness in one way only, which is to
carry it: every witness of the atom is a variable that stands nowhere else in
the rule but as the same witness of the head, the head has as many witness
columns as the atom's relation, and the head's lattice value is the atom's, or
that plus or minus an integer constant. Such a rule derives from a better row
a better row, as a monotone lattice read does, and the stratum's rounds reach
the same rows whatever order they are found in. An atom that reads no witness
(each is `_`) is held to the rules of lattice reads alone. `Herbrand.Check`
refuses any other read of a witness in its own stratum (`H0809`), a witness
column in a relation with no lattice column (`H0806`) or of a type with no
order (`H0807`), and one on an input relation (`H0808`).

A witness is no lattice value: a head's witness may be any expression that
reads no lattice value of the stratum.

FlowLog holds lattices of one column. `Herbrand.Pass.Witness` rewrites a
program with witnesses into one that means the same and has none: the lattice
value is solved alone, each rule is read once more against the final values
for the witnesses it gives, and the least are chosen in the strata after.

## Preference

<a id="prefer.tiers"></a>A relation may have a preference: the columns its rows are grouped by. Rows
that agree on those columns are one group, and with no grouping column every
row is of the one group. Each rule is in a tier, a whole number, which is 0
unless the rule says otherwise. A fact is in tier 0.

<a id="prefer.keeps"></a>Of the rows its rules and facts derive, the relation holds each row that some
tier derives with no earlier tier deriving a row of its group. A group's rows
are therefore those of the earliest tier that derives any for it: all of
them, however many, and none of any later tier's. Tiers order rules, not
rows: two rows of one tier never compete, and a relation with a preference
is no lattice relation.

<a id="prefer.readers"></a>Every reader of the relation, a negation or an aggregate included, reads the
rows it holds. A row a later tier derived for a group an earlier tier
reaches is in no reader's sight.

<a id="prefer.refused"></a>Which rows stand is decided from tiers that are complete, and inside a
recursion that derives the relation no tier is complete. `Herbrand.Check`
refuses a relation with a preference that is derived inside a recursion
(`H0805`). Where what sets an earlier tier apart lies below the recursion,
the program says so with no preference: the later tier's rule holds the
negation of it, which stratifies. `Herbrand.Check` also refuses a relation
with a preference that has a lattice or witness column (`H0802`), a preference
grouped by what is no column of the relation (`H0801`), and a rule in a later
tier that derives an input relation (`H0803`) or a relation with no preference
(`H0804`).

FlowLog has no preference. `Herbrand.Pass.Prefer` rewrites a program with one
into a program that means the same: each tier derives a relation of its own,
and a tier's rows reach the relation where the earlier tiers have no row of
the group, which is a negation in the next stratum.

## Integers

<a id="integer.exact"></a>Arithmetic is exact, and is done at the type of its operands. An integer
constant takes the type of what it is compared or combined with, or of the
column it is written into.

<a id="integer.widening"></a>Two integer types meet at the narrowest integer type that holds every value
of both: a type and a wider one of its sign at the wider (`int32` and `int64`
at `int64`), and a signed and an unsigned type at the signed type wider than
both (`int32` and `uint32` at `int64`, `int8` and `uint8` at `int16`).
`uint64` and a signed type meet at none. An integer is the same number at
every type that holds it, so nothing is lost where two meet, and nothing need
be written:

- an operator's two operands are at the type they meet at, which is the
  type of its result. Each operator meets its own two: in `1000 * q * p`,
  with `q` an `int32` and `p` an `int64`, `1000 * q` is at `int32`, and has
  no value where it leaves an `int32`, and its product with `p` is at
  `int64`;
- the two sides of a comparison are compared at the type they meet at, each
  computed at its own, and so are a value and the numbers of a range it is
  held to (`range.type`);
- `min(a, b)` and `max(a, b)` are at the type their values meet at;
- an integer in a head fills a column of an integer type that holds every
  value of its own, and so does a component of a record written there. (The
  key of a demanded relation is an argument of its demand relation's atom
  too, and is of the key column's own type: a narrower value is cast there,
  `as(x, int64)`.)

`as(x, int64)` says the same of one value: an integer as a type that holds
every value of its own, where a rule wants the wider type sooner
(`1000 * as(q, int64) * p` is at `int64` throughout). Nowhere else do two
types meet: an atom's column binds or tests a variable at the column's own
type, an inline relation's as any other's (`inline.columns`), a function
takes the types it names, and a type that does not hold
every value of another is reached by a conversion that may have no value
("Numbers of two types").

<a id="integer.overflow"></a>Arithmetic whose result leaves the type's width has no value, so the rule
derives no row from that binding. This holds for `+`, `-`, `*`, `**`, a left
shift, the least integer divided by -1, a `sum`, and a `count` written into a
type too narrow for it. A left shift leaves the width when the value times
two to the count does. A `sum` is held to the width once, as a whole: one
that passes a bound on the way and comes back has its value. A constant that
does not fit its column is refused by the checker (`H0403`), and an input row
whose number does not fit its column is refused by the solve.

The operators:

- <a id="integer.division"></a>`/` (and `div`, the same division) truncates toward zero and `rem` takes
  the sign of its dividend: `-7 / 2` is `-3` and `rem(-7, 2)` is `-1`.
- <a id="integer.power"></a>`a ** b` is `a` to the power `b`. A negative power of 1 is 1, of -1 is 1 or
  -1 by the power's parity, and of any other integer is 0. Anything to the
  power 0 is 1.
- <a id="integer.bits"></a>`band`, `bor` and `bxor` work on the two's complement bits.
- <a id="integer.shift"></a>A shift's count is read modulo the type's width. `bshr` keeps the sign and
  `bshru` shifts in zeros.
- <a id="integer.precedence"></a>`*` and `/` bind tighter than `+` and `-`, and each groups from the
  left. In FlowLog's text `%` binds as `*` and `/` do; a rule module writes
  the remainder as a function, `rem(a, b)`.

<a id="integer.order"></a>Integers order by value.

<a id="extremum.value"></a>`min(a, b)` and `max(a, b)` are the least and the greatest of two values or
more, numbers of one type, which is the function's own: a constant among
them takes it, and integers of two types are at the type they meet at
(`integer.widening`). Floats order as "Floats" says.

## Strings

- <a id="string.order"></a>Strings order by their bytes in UTF-8, which is the order of their
  characters' code points: upper case before lower, and a prefix before any
  string that extends it. `<`, `<=`, `>` and `>=` compare strings so.
- <a id="string.strlen"></a>`strlen(s)` is the number of characters in `s` (Unicode scalar values), not
  of its bytes. A combining mark is a character.
- <a id="string.cat"></a>`a <> b` is `a` followed by `b`.
- <a id="string.to-string"></a>`to_string(v)` is an integer in decimal with a `-` when negative, and a
  boolean as `true` or `false`. A float's text is in "Floats".
- <a id="string.contains"></a>`contains?(haystack, needle)` holds when `needle` occurs in `haystack`. The
  empty string occurs in every string.
- <a id="string.substr"></a>`substr` counts characters, from 0.

### Patterns

<a id="pattern.whole"></a>`matches?(s, pattern)` holds when the whole of `s` matches the regular expression
`pattern`. A pattern that matches part of `s` does not hold.

- <a id="pattern.dot"></a>`.` matches any character but a newline.
- <a id="pattern.unicode"></a>`\d`, `\w` and `\s` match by Unicode: `\d` matches a digit of any script.
- <a id="pattern.invalid"></a>A pattern that is not a regular expression matches nothing, so its negation
  holds for every string.
- <a id="pattern.value"></a>A pattern may be a constant or a value of the rule.

The pattern language is the part that Rust's `regex` and PCRE read alike:
literals, `.`, classes, the escapes above, `*`, `+`, `?`, counted repeats,
groups and `|`. Outside that part (backreferences, lookaround, named classes)
a pattern's meaning is the engine's own. FlowLog reads patterns with Rust's
`regex` and the reference engine with `:re`. Every pattern in argus's rules is
inside the shared part.

## Tuples and booleans

<a id="tuple.build"></a>A tuple is built by writing it, in a head or on one side of `=`, and is taken
apart by `=` against a tuple of variables. Tuples compare with `=` and `!=`
only. A tuple written as a positive atom's argument means a variable there
and the equality that takes the variable apart: the rule reads the column
into a variable and takes that apart. A tuple may hold union values and lists, and
a term may hold tuples: a tuple inside a term is matched with it.

<a id="boolean.values"></a>Booleans are `true` and `false` (`True` and `False` in FlowLog's text). They
compare with `=` and `!=` only.

## Floats

<a id="float.values"></a>`f32` and `f64` are IEEE 754 floats, with one value where IEEE has several
bit patterns: `-0` is `0`, and every NaN is one NaN. Nothing a rule can say
tells the two zeros apart, or two NaNs.

- <a id="float.order"></a>Floats order by value, with the NaN after every other float, the positive
  infinity included. The NaN is equal to itself, so `=` and `!=` are of
  values as they are for any type, and a relation holds a row with a NaN
  once.
- <a id="float.arithmetic"></a>`+`, `-`, `*`, `/` and `rem` are IEEE 754's at the type's width, rounded to
  the nearest float, a tie to the one whose last bit is 0. They always have a
  value: a result past the greatest float is an infinity; a quotient by zero
  is the infinity of the dividend's sign, and `0 / 0` the NaN; `rem(a, b)` has
  the sign of `a`, and is the NaN where `b` is 0.
- <a id="float.constant"></a>A float constant is the float of its type nearest the decimal written. It
  takes the type of what it is compared or combined with, or of the column
  it is written into, and is an `f32` where nothing says.
- <a id="float.mixed"></a>Arithmetic, a comparison, `min` and `max` are of values of one type: a
  float and an integer do not mix, and neither do the two widths of float
  (`H0404`, `H0407`, `H0411`). `to_float` and `trunc` convert. `-x` is zero
  less `x` at the type of `x`: `0.0 - x` of a float.
- <a id="float.to-string"></a>`to_string(x)` is the shortest decimal that reads back as the same float of
  its type, and of two as short the nearer; written out in full with no
  exponent (`0.1`, `100`, `0.0000001`); `0` for zero; and `inf`, `-inf` and
  `NaN`.
- <a id="float.aggregate"></a>`count`, `min` and `max` range over floats as over any number, and a
  lattice column may be of floats.
- <a id="float.sum"></a>A `sum` of floats is the sum of its targets in the real numbers, rounded
  once to the nearest float of its type, a tie to the one whose last bit is
  0. It is to floats what an integer `sum` is to integers: exact, and then
  held to its type, so it does not depend on the order of the bindings, and
  one that passes the greatest float on the way and comes back has its
  value. A sum past the greatest float is an infinity. With an infinity
  among the targets the sum is that infinity; with both infinities, or the
  NaN, it is the NaN. A `sum` of no match is 0.
- <a id="float.power"></a>`a ** b` of floats is `pow` as C defines it, with the one zero: anything to
  the power 0 is 1, and so is 1 to any power, the NaN included; a negative
  number to a power that is no whole number is the NaN; 0 to a negative
  power is the positive infinity; a power past the greatest float is an
  infinity. It is computed as an `f64` and rounded to its type. Where the
  power is no float exactly, its last bit is the platform's `pow`'s, which
  is not rounded the same everywhere: `2.0 ** 0.5` is the same float on two
  engines of one platform, and is not promised to be on two platforms.

## Numbers of two types

No value is changed without being asked. `as` names a value's type and
changes no value, so it is between types of one representation, or from an
integer type to one that holds its every value (`H0504`); two integer types
meet where no value can be lost ("Integers", `integer.widening`), and an
integer constant takes the type of what it meets. A value that another type
may not hold is taken there by a function, which has no value where the type
does not hold it:

- <a id="convert.to-float"></a>`to_float(v)` is an `f64`: the float nearest an integer of any type (a tie
  to the even one, which only an integer past 2⁵³ can be); a float of either
  width as it is; and the float nearest the decimal a string spells. A
  decimal is an optional `+` or `-`, digits, an optional `.` and more digits,
  and an optional exponent (`e` or `E`, an optional sign, digits), with
  nothing around them: `3`, `-0.5`, `3.4e38`. `inf`, `NaN`, `.5` and `5.` are
  none.
- <a id="convert.ftoi"></a>`trunc(x)` is the `int32` a float is with its fraction dropped: `trunc(-1.7)`
  is `-1`.
- <a id="convert.to-integer"></a>`to_int8(n)`, `to_int16(n)`, `to_int32(n)`, `to_int64(n)`, `to_uint8(n)`,
  `to_uint16(n)`, `to_uint32(n)` and `to_uint64(n)` are each the number an
  integer of any type is, at the type the function names. The value is the
  same number or there is none: `to_int8(127)` is 127 and `to_int8(128)` has
  no value, `to_uint32(-1)` has none, and `to_int32` of a `uint32` past
  2,147,483,647 has none. No conversion wraps, takes the nearest number the
  type holds, or reads a number's bits as another type would. It is what
  arithmetic that leaves its type is (`integer.overflow`): no value, and so
  no row. A conversion to a type that holds every value of its operand's
  always has one, and is what `as` says.

## Limits

<a id="limit.reached"></a>A limit (`.limitsize R(n=N)` in FlowLog's text) says the program does not want
a solve in which `R` holds more than `N` rows. When a relation holds more rows than its limit, the solve stops
and answers that the limit was reached, naming the relation. It answers no
output.

- <a id="limit.at"></a>A relation at its limit is solved as any other. One row more reaches it.
- <a id="limit.derived"></a>Only a relation that a rule derives is held to its limit. Its input rows
  and facts count among its rows, but a relation with no rule is never held.
- <a id="limit.lattice"></a>A lattice relation's rows are its keys: a value replacing another adds no
  row.
- <a id="limit.witness"></a>A witness relation's rows are its keys too, whether or not any rule reads
  its witnesses.
- <a id="limit.prefer"></a>A relation with a preference is held to the rows it holds: a row that an
  earlier tier's row displaces is no row of it.
- When several relations pass their limits, which one the answer names is not
  specified, and neither is the number of rows it reports.

A FlowLog engine that a limit stopped refuses every later commit.

## Bounds

A type that holds itself has values without end, and a recursion that builds a
value around one it reads may build them for ever. A program bounds its values
where it declares their types.

<a id="bound.built"></a>**What a solve builds.** A solve builds the union values and lists that stand,
at any depth, in a row that a rule derives, a fact states or an input gives,
of a relation the solve computes. A rule derives a row for each binding its
body holds for and its head has a value under ("Expressions with no value"),
whether or not the relation keeps the row: a row that a better lattice value
replaces was derived, and so was a row of a later tier that an earlier tier's
row displaces. A list that is not empty is its head and a list, and each is a
value. The empty list is built by nothing, and neither is a term that is only
compared.

- <a id="bound.max"></a>A list type may bound its length (`max:`, from 1 to 254). A solve that
  builds a list of the type longer than its bound answers that the bound was
  reached, and names the type. A list at its bound is built as any other.
- <a id="bound.limit"></a>A union or list type may limit its values (`bound:`). A solve that builds
  more distinct values of the type than its limit answers that the bound was
  reached, and names the type. A type at its limit is solved as any other.
- <a id="bound.answer"></a>A solve in which a bound was reached answers no output. No row is ever
  dropped at a bound: the solve has every row, or none.
- <a id="bound.recursion"></a>A recursion that would build values of a bounded type for ever is a solve
  that passes the bound, and it ends there with that answer.
- When several bounds are reached, or a bound and a limit, which one the
  answer names is not specified.

A bound is a matter of the type whose values are built. A `bound:` on one type
does not count the values of another that holds it, and a `max:` bounds a
list's length, not how deep the values it holds may nest. `Herbrand.Check`
warns of a recursion that builds a value around one it reads where no type of
the cycle bounds anything (`H1116`), and refuses a bound that bounds nothing
(`H1112`, `H1113`, `H1114`).

FlowLog holds a value as an id (see "Identity"), and
`Herbrand.Pass.Constructors` lowers both bounds onto it. A list of a type with
a `max:` carries its length in its id, so the rule that would build one too
long derives an output of its own instead of the list, and the recursion ends
because nothing is built. A type's `bound:` is a limit ("Limits") on a
relation that counts the type's values, given ones with built ones, and,
where a rule of a recursion
builds them, on the relation they are built into, which the engine counts
while the recursion still runs. A program that builds no value of the type
has no such relation: every value of the type its solve holds is a given one,
and whoever gives them answers for their number with their ids
(`Herbrand.Values.encode/2` answers the bound; the boundary's `uncounted`
names the types and their limits). The first is an output: a later commit that
takes the too-long list away answers rows again. The second stops the engine
as any limit does, and the stop is read back as the type's bound
(`Herbrand.FlowLog.answer/2`); nothing an engine wrote as it stopped is read.

## Identity

An engine may hold a union value or a list as an id computed from its
contents, and FlowLog does (`Herbrand.Pass.Constructors`,
`Herbrand.Values`): 128 bits of a SHA-256 of the value's type, constructor and
fields, a value inside it by its own id. Equal values have equal ids, in every
engine, run and toolchain, and **two different values are taken never to share
one**. Nothing looks for two that do: no rule, no host and no answer. Equal
ids are read as equal values wherever ids meet, in a join, in a constructor's
rows, and across the programs that hand ids to each other.

That is an assumption, and this is its size. Two given values of a type's only
constructor share an id with a probability of 2⁻¹²⁸. An id gives its low bits
to its constructor's place (below) or, for a list of a type that bounds its
length, eight of them to the length, so two values of one constructor among up
to sixteen share one with 2⁻¹²⁴, and two lists of one length with 2⁻¹²⁰. Over
*n* values of one constructor some two share an id with a probability of about
*n*² / 2¹²⁹: for ten million values, 1.5 × 10⁻²⁵, and 4 × 10⁻²³ at the 120
bits a bounded list keeps. A solve in which it happened would answer rows the
definition does not, and would not say so. The reference engine holds values
as they are and assumes nothing.

Such an engine may build a value that no row of the solve holds, where
that changes no answer: a constructor's row is read only by the id of a value
some row holds. FlowLog builds a term of constants in a rule's head whether or
not the rule's body holds for anything, as a fact's is; and a term whose
variables one positive atom of the rule's body binds, an atom outside the
rule's own recursion, once for each row of that atom, whether or not the rest
of the body holds for it, so that a rule of a recursion builds such a value
outside the recursion. A value of a type that limits its values, and a list,
are built with their rule's row and no sooner, as "Bounds" counts them.

An id of a union type with several constructors says which constructor its
value is of: the constructor's place among the type's, as declared, is the
id's low bits (as many as tell the constructors apart), and the hash keeps the
rest. So two values of two constructors never share an id, and whether a value
is of a constructor (`s != {:param, _}`, a term taken apart that reads no
field) is a test of the id that reads no relation. Two programs that exchange
ids declare a type's constructors in one order.

A term that is only compared is built by nothing: a term of constants that a
rule's body writes as an atom's argument (positive, negated or counted) or
inside a pattern, and any term that no row holds on a side of `!=`. FlowLog
compares it by its id, and reads no relation for it.

**What a solve reads of given values.** A solve reads the rows of a
constructor its inputs' values may be of only where it needs the rows
themselves: a rule takes a value of it apart and reads a field, an output may
hold one (its rows are how the answer is read back, and what a later program
is handed), or its type limits its values and the program builds one (they
are counted, the given with the built; where it builds none, the given ones
are all it holds, and whoever gives them counts them: "Bounds"). A program
that only carries a value from an input to its own relations, compares it with
another value, or asks which constructor it is of reads no constructor's rows.

<a id="hash.id"></a>`hash(v1, ..., vn)` is a 64-bit id that such an engine computes: the first
eight bytes, read as one big-endian number, of the SHA-256 digest of the
values' encodings laid end to end. An integer of any width encodes as the
byte `i` and its value as 128 bits of big-endian two's complement; a string
as `s`, its length in bytes as 64 bits big-endian, and its bytes in UTF-8; a
boolean as `b` and a byte of 1 or 0; a float of either width as `f` and the
64 bits of the `f64` of its value, the NaN as `7FF8000000000000`. Its value
is a `uint64`.

<a id="hash.id128"></a>`hash128(v1, ..., vn)` is the first sixteen bytes of the same digest, and
its value is an `id128`: an id, which is compared with `=` and `!=` and
joined, and has no order and no arithmetic. An integer constant writes one, up
to 128 bits. An id among the values of a `hash128` encodes as the byte `d` and
its sixteen bytes, big-endian. `id_with(id, width, low)` is the id with its
low `width` bits replaced by the low `width` bits of the integer `low` (a
width below 0 is 0, and one above 64 is 64), and `id_low(id)` is its low 64
bits as a `uint64`: how a tag or a length kept in an id is written and read.
A value's id is a `hash128`.

## Inputs and outputs

<a id="value.boundary"></a>A fact, an input row and an output row hold a union value or a list as
written. Where an engine holds ids, its boundary translates
(`Herbrand.Values`): `encode/2` writes an input's values as ids and gives the
engine a row of each value's constructor, for the value and for every value
inside it, and `decode/2` reads an output's ids back.

<a id="value.given"></a>A value an input gives is the value a rule or a fact builds from the same
contents: the two are equal, a rule takes either apart, and a `bound:` counts
them once ("Bounds"). An engine that holds ids computes a given value's id as
it computes a built one's, so the two share an id ("Identity"). Such an engine
exchanges rows of strings and
numbers, so the checker refuses, for it, an input whose values reach a
constructor with a boolean field, as it refuses such an output (`H1209`).

<a id="input.unread"></a>An input that no output depends on is not read. Its rows are not checked,
and the values in them are not built: they count toward no bound.

<a id="input.refused"></a>An input's rows are given to the solve. Rows for a relation that is not an
input are refused, and so is a row that is not of its relation's columns, and
one that holds, where a closed type is held, a string that is no member of it
(`value.closed`). The refusal says which row, which column by its place and
name, the value, and what the column holds; of a whole number outside its
type, the type's bounds and the type to declare for it. An input an output
depends on must be given.

An output's rows are a set. Their order is not specified. FlowLog writes each
output file sorted, and the reference engine returns each relation's rows
sorted.

A solve has one of these answers, which both engines give in one shape
(`Herbrand.Reference.solve/3`, and `Herbrand.FlowLog.answer/2` for a FlowLog
engine):

```elixir
{:ok, rows}          # the solve ends: every output's rows
{:limit, exceeded}   # a limit is reached ("Limits")
{:bound, type}       # a bound is reached ("Bounds")
{:error, reason}     # the program or its inputs could not be solved
```

A solve asked for relations beside the outputs (`relations:`,
`Herbrand.Elaborated.answering/2`) is a solve of the program that declares
each of them an output, and means what that program means: nothing here is
said of a relation asked for that is not said of an output.

Rows are by the name each output's relation is declared with, and each row is
typed. A limit reached names the relation, its limit, and how many rows the
engine had counted when it stopped. No answer is provisional: each is the
definition's, with the one assumption "Identity" states.

## Where FlowLog differs

| Point | The rule | FlowLog today |
| --- | --- | --- |
| A lattice read that is not monotone | Refused by the checker | Accepted; may not terminate |
| A `sum` of floats (`float.sum`) | The float nearest the exact sum | Adds the targets one at a time, each addition rounded, in an order of its own: the same float where every partial sum is exact, and otherwise within the rounding of as many additions as there are targets. A partial sum past the greatest float stays an infinity |
| A `mean` (`aggregate.mean`) | The float nearest the exact mean | Divides its sum as an `f64` and then narrows: the same float for an `f64` mean of integers whose sum is within 2⁵³, and otherwise within a rounding or two. Integers are summed in 64 bits; floats as its `sum` adds them |
| A float `**` at `f32` (`float.power`) | `pow` as an `f64`, rounded to `f32` | `powf` at `f32`: the last bit may differ |

## What the reference engine leaves out

Nothing a program that checks can say: every program the checker accepts is
solved. The reference engine answers `:unsupported` only for a program taken
without a check (`Herbrand.Elaborated.unchecked/1`) that says what the
checker refuses: a function the language does not have, the bits of a
float, a fact that is no constant.
