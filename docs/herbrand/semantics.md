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

Five features are not FlowLog's own: inline relations, ranges, witness
columns, preference, and union values and lists. FlowLog runs a program that
uses one after a lowering pass (`Herbrand.Pass`) has rewritten it, and the
cases hold the rewritten program to the same answers.

A rule here is normative. Where FlowLog does something else today, the rule
carries a line that starts **FlowLog today**, and the section "Where FlowLog
differs" lists them all. Every statement about FlowLog was established by
reading the fork and by running a program against it.

The program meant is one `Herbrand.Check` accepts. A program it refuses has no
meaning.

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
calls`), which means the rule `walk.edge(from, to) :- calls(from, to)`, with a
variable for each column of the member: the member holds the relation's rows,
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
- <a id="value.subtype"></a>A subtype (`.type Id <: symbol`) has its parent's values. A cast changes no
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

- <a id="range.type"></a>`a`, `b` and `x` are integers of one type. A constant among them takes the
  type of the others, and of what `x` is written into where all are
  constants.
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
is given nothing by the `_`.

- <a id="inline.reader"></a>A rule of an inline relation may leave variables of its head to the rule
  that reads it: `small(x) :- x < 3.` holds of no rows that could be listed,
  and of every `x` a reader gives it that is less than 3. Each rule that
  comes of writing it in is held to "Rules" as any rule is. So a reader that
  gives no value to a variable the rule's body reads (`small(_)`) is refused,
  at its atom (`H0601`, `H0602`). And a variable of the head that no literal
  of the rule names is in no literal of what is written in, for anything to
  bind: the rule says nothing of that column, and holds whatever its reader
  has there, `_` included.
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
  `cat`, `strlen`, `to_string`, `hash`, `min` and `max` of such. A negated
  atom of one that gives every column a value (no `_`)
  holds where no rule of the relation holds of those values, and is read so,
  with nothing computed: `not small(x)` with `small(x) :- x < 3.` is `x >= 3`.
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
`reaches(x, z) :- edge(x, y), reaches(y, z).` the rule
`reaches(x, z) :- reaches_asked(x), edge(x, y), reaches(y, z).`

- <a id="demand.value"></a>A variable or a constant of the head stands in the atom as it is. Any
  other value (`x + 1`, a term, an aggregate) is asked for by its value: the
  atom holds a variable nothing else in the rule names, and the rule holds
  that variable equal to the value. The equality is a literal of the rule as
  any other ("Terms"): where the value is a term, it takes the key apart, and
  a variable of the term has its value from the key. So a head may take a
  key apart with nothing in the body to bind what it names:
  `appended([n | rest], right, [n | whole]) :- appended(rest, right, whole).`
  under `demand: [:left, :right]` is asked `appended_asked([n | rest],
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
  demanded relation at a key it does not itself ask for is warned of
  (`H1007`), since it then holds where nothing asked: beside the negation
  stands the demand relation's atom at that key, an atom of the demanded
  relation at it, or an atom that a rule of the demand relation asks by.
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

- <a id="partial.division"></a>`a / b` and `a % b` have no value when `b` is 0.
- <a id="partial.to-number"></a>`to_number(s)` has a value when `s` is an optional `+` or `-` and then ASCII
  digits, with nothing around them, and the number fits `int32`.
- <a id="partial.substr"></a>`substr(s, start, len)` has a value when `start` is from 0 to the length of
  `s`, both included, and `len` is not negative. A `len` past the end takes
  the rest.
- <a id="partial.to-float"></a>`to_float(s)` of a string has a value when `s` spells a decimal (see
  "Numbers of two types") whose nearest `f64` is finite.
- <a id="partial.ftoi"></a>`trunc(x)` has a value when `x` is a number and, with its fraction dropped,
  fits `int32`: an infinity and a NaN have none.
- Integer arithmetic has no value when its result leaves the type's width
  (see "Integers"). Float arithmetic always has a value ("Floats").

<a id="partial.negated-test"></a>A negated test of a value that does not exist does not hold either:
`not matches?(s, p)` drops the binding when `s` has no value.

## Aggregates

<a id="aggregate.body"></a>An aggregate is a value computed over the matches of its own body:
`count : body`, or `sum`, `min` or `max` of a target expression. Its body is atoms and
comparisons.

- <a id="aggregate.group"></a>A variable the aggregate shares with the rest of its rule selects a group.
  It has its value from outside the aggregate.
- <a id="aggregate.distinct"></a>The aggregate ranges over the distinct bindings of the other variables its
  body names. `_` is no variable: two matches that differ only where the body
  says `_` are one.
- <a id="aggregate.ops"></a>`count` is the number of those bindings. `sum` adds the target once for each
  binding, in the integers, and the sum is then held to its type's width.
  `min` and `max` are the least and greatest target.
- <a id="aggregate.no-value"></a>A binding whose target has no value, or for which a comparison in the body
  has none, is no match.
- <a id="aggregate.empty"></a>`count` and `sum` of no match are 0. `min` and `max` of no match have no
  value, so the rule derives no row for that group.
- <a id="aggregate.once"></a>An aggregate with no group answers once. One with a group answers for each
  binding of the rest of the body, and so not at all when the rest of the
  body holds for nothing.

<a id="aggregate.stratified"></a>No aggregate reads a relation of its own stratum.

`mean` exists in FlowLog and answers a float. The reference engine does not
hold it, and no rule of argus's uses it.

## Lattice columns

<a id="lattice.keeps"></a>A relation may have one column typed `min<t>` or `max<t>`, over numbers or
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
- `as(a, T)` is as `a`;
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
rounds as written, and may not terminate on one: with `depth(y, d + 1) :-
depth(x, d), edge(x, y), d < 5.` over a `max` column and a cycle of edges, no
round equals the one before it.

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

<a id="prefer.decided"></a>Which rows stand is decided from tiers that are complete, and inside a
recursion that derives the relation no tier is complete. A preference stands
there in one case: every rule of a later tier and every rule of an earlier
one are such that the earlier rule's body is literals the later rule's body
holds too (once the earlier rule's variables are renamed, those of its head's
grouping columns to the later head's) and a condition, which reads no
relation the recursion derives and shares with the rest of the body only
variables of the grouping columns. Where the later rule derives a row of a
group, the earlier rule derives one exactly where its condition holds of the
group, so the program means what it means with the preference taken off and
each later rule holding the negation of each earlier rule's condition
(`Herbrand.Pass.Decided`). Outside a recursion that reading and the one
above give the same rows.

<a id="prefer.rounds"></a>Said without the rules' shape: a recursion that derives a relation with a
preference is solved in rounds, each round's relations being what the rules
derive from the round before, and of the relation with the preference the
rows "keeps" above keeps of them. Where the preference is decided below the
recursion, a round keeps a later tier's row exactly where no earlier rule's
condition holds of its group, whatever the round, so the rounds end at the
relations of the reading with negations. The reference engine solves such a
recursion so, and `Herbrand.Pass.Decided` is held to it.

<a id="prefer.refused"></a>`Herbrand.Check` refuses any other relation with a preference that is derived
inside a recursion
(`H0805`), one that also has a lattice or witness column (`H0802`), a preference
grouped by what is no column of the relation (`H0801`), and a rule in a later
tier that derives an input relation (`H0803`) or a relation with no preference
(`H0804`).

FlowLog has no preference. `Herbrand.Pass.Prefer` rewrites a program with one
into a program that means the same: each tier derives a relation of its own,
and a tier's rows reach the relation where the earlier tiers have no row of
the group, which is a negation in the next stratum. A preference inside a
recursion is rewritten to the negations of its conditions, each a relation
of the strata below.

## Integers

<a id="integer.exact"></a>Arithmetic is exact, and is done at the type of its operands. An integer
constant takes the type of what it is compared or combined with, or of the
column it is written into.

<a id="integer.overflow"></a>Arithmetic whose result leaves the type's width has no value, so the rule
derives no row from that binding. This holds for `+`, `-`, `*`, `^`, a left
shift, the least integer divided by -1, a `sum`, and a `count` written into a
type too narrow for it. A left shift leaves the width when the value times
two to the count does. A `sum` is held to the width once, as a whole: one
that passes a bound on the way and comes back has its value. A constant that
does not fit its column is refused by the checker (`H0403`), and an input row
whose number does not fit its column is refused by the solve.

The operators:

- <a id="integer.division"></a>`/` truncates toward zero and `%` takes the sign of its dividend: `-7 / 2`
  is `-3` and `-7 % 2` is `-1`.
- <a id="integer.power"></a>`a ^ b` is `a` to the power `b`. A negative power of 1 is 1, of -1 is 1 or
  -1 by the power's parity, and of any other integer is 0. Anything to the
  power 0 is 1.
- <a id="integer.bits"></a>`band`, `bor` and `bxor` work on the two's complement bits.
- <a id="integer.shift"></a>A shift's count is read modulo the type's width. `bshr` keeps the sign and
  `bshru` shifts in zeros.
- <a id="integer.precedence"></a>`*`, `/` and `%` bind tighter than `+` and `-`, and each groups from the
  left.

<a id="integer.order"></a>Integers order by value.

<a id="extremum.value"></a>`min(a, b)` and `max(a, b)` are the least and the greatest of two values or
more, numbers of one type, which is the function's own: a constant among
them takes it. Floats order as "Floats" says.

## Strings

- <a id="string.order"></a>Strings order by their bytes in UTF-8, which is the order of their
  characters' code points: upper case before lower, and a prefix before any
  string that extends it. `<`, `<=`, `>` and `>=` compare strings so.
- <a id="string.strlen"></a>`strlen(s)` is the number of characters in `s` (Unicode scalar values), not
  of its bytes. A combining mark is a character.
- <a id="string.cat"></a>`cat(a, b)` is `a` followed by `b`.
- <a id="string.to-string"></a>`to_string(v)` is an integer in decimal with a `-` when negative, a boolean
  as `true` or `false`, and a string as it is.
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
only. An atom's argument is never a tuple: a rule reads the column into a
variable and takes that apart. A tuple may hold union values and lists, and
a term may hold tuples: a tuple inside a term is matched with it.

<a id="boolean.values"></a>Booleans are `True` and `False`. They compare with `=` and `!=` only.

## Floats

<a id="float.values"></a>`f32` and `f64` are IEEE 754 floats, with one value where IEEE has several
bit patterns: `-0` is `0`, and every NaN is one NaN. Nothing a rule can say
tells the two zeros apart, or two NaNs.

- <a id="float.order"></a>Floats order by value, with the NaN after every other float, the positive
  infinity included. The NaN is equal to itself, so `=` and `!=` are of
  values as they are for any type, and a relation holds a row with a NaN
  once.
- <a id="float.arithmetic"></a>`+`, `-`, `*`, `/` and `%` are IEEE 754's at the type's width, rounded to
  the nearest float, a tie to the one whose last bit is 0. They always have a
  value: a result past the greatest float is an infinity; a quotient by zero
  is the infinity of the dividend's sign, and `0 / 0` the NaN; `a % b` has
  the sign of `a`, and is the NaN where `b` is 0.
- <a id="float.constant"></a>A float constant is the float of its type nearest the decimal written. It
  takes the type of what it is compared or combined with, or of the column
  it is written into, and is an `f32` where nothing says.
- <a id="float.mixed"></a>Arithmetic, a comparison, `min` and `max` are of values of one type: a
  float and an integer do not mix, and neither do the two widths
  (`H0404`, `H0407`, `H0411`). `to_float` and `trunc` convert. `-x` is zero
  less `x` at the type of `x`: `0.0 - x` of a float.
- <a id="float.to-string"></a>`to_string(x)` is the shortest decimal that reads back as the same float of
  its type, and of two as short the nearer; written out in full with no
  exponent (`0.1`, `100`, `0.0000001`); `0` for zero; and `inf`, `-inf` and
  `NaN`.
- <a id="float.aggregate"></a>`count`, `min` and `max` range over floats as over any number, and a
  lattice column may be of floats.

A float `sum`, and a `mean`, depend on the order of addition in their last
bits, and no order is specified. A float `^` is the platform's `pow`, which is
not rounded the same everywhere. The reference engine holds neither.

## Numbers of two types

Nothing converts a value without being asked: `as` names a value's type and
changes no value, so it is between types of one representation (`H0504`).

- <a id="convert.to-float"></a>`to_float(v)` is an `f64`: the float nearest an integer of any type (a tie
  to the even one, which only an integer past 2⁵³ can be); a float of either
  width as it is; and the float nearest the decimal a string spells. A
  decimal is an optional `+` or `-`, digits, an optional `.` and more digits,
  and an optional exponent (`e` or `E`, an optional sign, digits), with
  nothing around them: `3`, `-0.5`, `3.4e38`. `inf`, `NaN`, `.5` and `5.` are
  none.
- <a id="convert.ftoi"></a>`trunc(x)` is the `int32` a float is with its fraction dropped: `trunc(-1.7)`
  is `-1`.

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
while the recursion still runs. A program lowered to take its given values
as checked ("Identity") that builds no value of the type has no such
relation: every value of the type its solve holds is a given one, and
whoever gives them answers for their number with their ids
(`Herbrand.Values.encode/2` answers the bound; the boundary's `uncounted`
names the types and their limits). The first is an output: a later commit that
takes the too-long list away answers rows again. The second stops the engine
as any limit does.

**A limit and two values under one id.** Two values under one id
("Identity") make a solve derive rows the definition does not: a join on the
shared id holds for a pair it should not, and those rows, and the values they
build, count toward a limit as any others do. One rule decides every such
solve: a solve in which two values share an id answers `collision`, whatever
else it reaches, and a limit or a bound is answered only by a solve that
found no two values under one id. A limit or a bound answered so is the
definition's: with every value under an id of its own, the rows counted are
rows of the definition. Neither a limit nor a bound is ever answered because
of a collision, and no rows are.

How each stop keeps to the rule:

- A list past its `max:` is an output, read beside the output of collisions,
  and the collision is read first.
- The relation that counts a type's values holds nothing in a solve that
  finds a collision, so its limit is passed only in a solve that found none.
- The limit on the relation a recursion builds a limited type's values into,
  and a relation's own limit ("Limits"), are counted by the engine while it
  solves, and stop it: that is what ends a recursion that would not end. The
  stop alone says a relation passed its limit, and not whether the rows that
  passed it were the definition's.

**What a stopped solve wrote says which.** An engine that stops at a limit
ends every recursion at the round it has reached, derives the rest of the
program once from what it holds, and writes that, each output with a
*standing*: `whole` (the output's rows), `prefix` (rows of the output and no
others, some perhaps missing), `bound` (a lattice's values, each at least as
good in the whole output) or `withheld` (its rules negate or count a relation
cut short: the engine writes none of it). The output of collisions is read
from the stop where it stands whole or as a prefix
(`Herbrand.FlowLog.answer/2`), and nothing else of the stop is read:

- A row there is a row of the whole solve, so two values did share an id, and
  the answer is `collision`.
- No row there, and the limit is the definition's. The rows that passed the
  limit are among what the engine holds, with every row they were derived
  from: a recursion is cut only in what it feeds back, never in what a rule
  derives, and what was derived before the recursion is whole. The collisions
  are derived outside any recursion, by joins of the constructors' relations
  (`Herbrand.Pass.lower/3` refuses a lowering in which they are not), so the
  one round the engine derives of them finds every two values under one id
  among the rows it holds. None found, each id there stands for one value;
  the rows are the definition's, and so is their count.

The engine withholds the output of collisions where a rule that builds a
value negates or counts a relation the stop cut short: it then vouches for no
row of that value's constructor, and so for none of the collisions read from
it. Such a stop is answered as `{:provisional, stop}`, the limit or the bound
it names marked so that no caller takes it for the definition's. It is wrong
only where two values shared an id and the rows they made passed the limit:
at 64 bits, with the chances "Identity" gives.

## Identity

An engine may hold a union value or a list as an id computed from its
contents, and FlowLog does (`Herbrand.Pass.Constructors`,
`Herbrand.Values`). Two different values of one type may then come to one
id. A solve in which two values that a rule or a fact builds, an input gives
or a rule writes and compares do so, where one may be read as the other,
answers `collision` and names the type; it answers no rows. The
reference engine holds values as they are, and never answers `collision`.

Such an engine may build a value that no row of the solve holds, where
that changes no answer: a constructor's row is read only by the id of a value
some row holds. FlowLog builds a term of constants in a rule's head whether or
not the rule's body holds for anything, as a fact's is; and a term whose
variables one positive atom of the rule's body binds, an atom outside the
rule's own recursion, once for each row of that atom, whether or not the rest
of the body holds for it, so that a rule of a recursion builds such a value
outside the recursion. Such a value is built
like any other: it may share an id with another, and the solve then answers
`collision`. A value of a type that limits its values, and a list, are built
with their rule's row and no sooner, as "Bounds" counts them.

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
compares it by its id, and it is a value the solve holds like any other: under
the id of another value of its constructor, a rule would read that value as
the term. So the term is held apart without being built. Its id and fields are
a row of a relation of the constructor's compared terms, which no rule of the
program reads, no limit counts and no output writes, and the solve answers
`collision` where such a row shares an id with a row of the constructor (a
value an input gives or a rule builds) and differs in a field, where two terms
that a rule compares with each other do, or where a compared list's cell has
the empty list's id. A term of a constructor with no field is the constructor's
one value, and is held apart from nothing.

At 64 bits two values of a type's only constructor share an id with a
probability of 2⁻⁶⁴, and two of one constructor among up to sixteen with
2⁻⁶⁰. A list of a type that bounds its length gives eight of its id's bits to
its length: two lists of one length share an id with a probability of 2⁻⁵⁶,
and lists of two lengths never do.

**Who answers for given values.** By default the solve does: it reads the
rows of every constructor its inputs' values may be of, and holds them, with
the rows it builds, to one row for each id. A program may instead be lowered
to take its given values as checked (`given: :checked`,
`t:Herbrand.Values.given_option/0`), and then whoever gives the rows answers
for two given values under one id, ahead of the solve
(`Herbrand.Values.encode/2` does, and answers `collision` itself). The
answers are the same; what changes is what the solve reads. Every value a
solve holds is one it was given, one it builds (in a rule's head, where the
rule derives or ahead of it, or as a term of constants in a head or a fact),
or one a rule writes and only compares (a term of constants in a body, at any
depth of another term, and a computed term on a side of `!=`). The given ones
share no id among themselves: they were checked. Two values of two
constructors share none: an id says its constructor. A value the solve builds
under the id of another of its constructor, built or given, is found by
holding each constructor it builds values of to one row for each id, the given
rows of that constructor among them. A term the solve only compares under the
id of a value of its constructor, built or given, is found by holding its row
against that constructor's rows, the given ones among them; two compared terms
meet only where a rule compares them with each other, and are held against
each other there; and a list's cell under the empty list's id is found by its
id, given, built or compared. So no value the solve holds is read as another
unless it says so, and it reads a constructor's given rows only where it needs
the rows themselves: the program builds values of that constructor or compares
a term of it, a rule takes one apart and reads a field, an output may hold one
(its rows are how the answer is read back, and what a later program is
handed), or its type limits its values and the program builds one (they are
counted, the given with the built; where it builds none, the given ones are
all it holds, and whoever gives them counts them: "Bounds"). A program that
only carries a value from an input to its own relations, compares it with
another value a relation holds, or asks which constructor it is of reads no
constructor's rows, and checks nothing.

Rows handed from one solve to another stay checked without being checked
again. A solve that answered no collision held the values it built apart
from each other and from every given value of their constructors, so the
rows it hands on, put with the checked rows it was given, are checked rows.
A term it only compared is in no row it hands on, and a later program that
compares the same term holds it against the rows it is given itself.
What that argument needs is that a program which builds a constructor's
values was given every row of that constructor that a later reader will be
given beside its own: a host that hands rows on from several programs gives
each of them the rows the ones before it handed on, or checks the union
itself (`Herbrand.Values.collided/1`).

<a id="hash.id"></a>`hash(v1, ..., vn)` is the 64-bit id that such an engine computes: the first
eight bytes, read as one big-endian number, of the SHA-256 digest of the
values' encodings laid end to end. An integer of any width encodes as the
byte `i` and its value as 128 bits of big-endian two's complement; a string
as `s`, its length in bytes as 64 bits big-endian, and its bytes in UTF-8; a
boolean as `b` and a byte of 1 or 0; a float of either width as `f` and the
64 bits of the `f64` of its value, the NaN as `7FF8000000000000`. Its value
is a `uint64`.

## Inputs and outputs

<a id="value.boundary"></a>A fact, an input row and an output row hold a union value or a list as
written. Where an engine holds ids, its boundary translates
(`Herbrand.Values`): `encode/2` writes an input's values as ids and gives the
engine a row of each value's constructor, for the value and for every value
inside it, and `decode/2` reads an output's ids back.

<a id="value.given"></a>A value an input gives is the value a rule or a fact builds from the same
contents: the two are equal, a rule takes either apart, and a `bound:` counts
them once ("Bounds"). An engine that holds ids computes a given value's id as
it computes a built one's, so the two share an id, and it finds a collision
among given values, or between a given value and a built one, as it finds one
among built values ("Identity"). Such an engine exchanges rows of strings and
numbers, so the checker refuses, for it, an input whose values reach a
constructor with a boolean field, as it refuses such an output (`H1209`).

<a id="input.unread"></a>An input that no output depends on is not read. Its rows are not checked,
and the values in them are not built: they count toward no bound.

<a id="input.refused"></a>An input's rows are given to the solve. Rows for a relation that is not an
input are refused, and so is a row that is not of its relation's columns, and
one that holds, where a closed type is held, a string that is no member of it
(`value.closed`). An input an output depends on must be given.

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
{:collision, type}   # two values of the type have one id ("Identity")
{:error, reason}     # the program or its inputs could not be solved
```

Rows are by the name each output's relation is declared with, and each row is
typed. A limit reached names the relation, its limit, and how many rows the
engine had counted when it stopped. Only an engine that holds ids answers a
collision: the reference engine never does.

## Where FlowLog differs

| Point | The rule | FlowLog today |
| --- | --- | --- |
| A lattice read that is not monotone | Refused by the checker | Accepted; may not terminate |

## What the reference engine leaves out

`mean`, a `sum` of floats, a float `^`, `ord` and external functions. It
answers `:unsupported` for a program that uses one. No rule argus ships uses
any of them, so nothing is held to the reference engine on them, and they
stay out until a program needs one: `ord` has no meaning apart from an
engine's interning order, and a float sum's last bits, and a float power's,
are not specified.
