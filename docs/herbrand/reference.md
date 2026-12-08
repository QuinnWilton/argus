# The rule language

Every statement, value, built-in and option of Herbrand's rule language, in
the order an author meets them. What a program *means*, row for row, is
[the semantics](semantics.md); what each feature is for, with longer
examples, is the documentation of `Herbrand.Rules`. This page is the list:
a test holds it to the library, so a statement, a built-in, an option or a
diagnostic the library has and this page does not name fails the build.

Every example here runs. The modules are compiled and the `iex>` lines are
checked by `test/herbrand/reference_doc_test.exs`.

## A rule module

A rule module is an Elixir module that says `use Herbrand.Rules`. Its
statements are the macros below, written without parentheses.

```elixir
defmodule Stockroom.Rules.Parts do
  use Herbrand.Rules

  input part_of(part: symbol, assembly: symbol)

  @doc "Every assembly a part ends up in, through any number of assemblies."
  relation within(part: symbol, assembly: symbol)
  output within

  rule within(p, a), do: part_of(p, a)

  rule within(p, a) do
    part_of(p, mid)
    within(mid, a)
  end
end
```

```elixir
iex> Herbrand.solve(Stockroom.Rules.Parts, %{part_of: [["bolt", "hinge"], ["hinge", "door"]]})
{:ok, %{"within" => [["bolt", "door"], ["bolt", "hinge"], ["hinge", "door"]]}}
```

`use Herbrand.Rules, library: true` makes every relation the module declares
a library relation (see `library:` below).

A formatter leaves the statements without parentheses when the project's
`.formatter.exs` imports them from the package that brings Herbrand. That is
`:herbrand` where the project depends on Herbrand itself, and `:argus_beam`
where it has Herbrand from argus, which ships the same modules:

```elixir
[import_deps: [:herbrand], inputs: ["{mix,.formatter}.exs", "{lib,test}/**/*.{ex,exs}"]]
```

## Statements

A statement refuses an option it does not take, at the line it is written
on, and names the options it takes.

| Statement | What it declares |
|---|---|
| `include Module` | That module's statements, in this place. The name is written in full; the including module does not depend on the included one at compile time. A module included twice in one program counts once. |
| `relation name(field: type, ...)` | A relation that rules and facts derive. An `@doc` before it is the relation's. |
| `input name(field: type, ...)` | A relation read from outside the program. No rule derives it. Its only option is `library: true`. |
| `output name` | A relation a solve answers. `output name, file: "name.csv"` names the file an engine writes it to. |
| `limit name, rows` | A budget: a solve stops as the relation outgrows that many rows, and answers the limit, never part of the rows. |
| `type name :: ...` | A named type ([Types](#types)). In a component, `type name` alone is a type parameter. |
| `rule head do ... end` | A rule ([Rules and facts](#rules-and-facts)). |
| `fact name(args)` | One row, of constants. |
| `facts name: [{...}, ...]` | Consecutive rows of one relation. |
| `component Name do ... end` | Relations, types, rules, facts and instances to instantiate ([Components](#components)). |
| `instance name = Component` | An instance of a component. |

### Options of `relation`

| Option | Meaning |
|---|---|
| `library: true` | Vocabulary for programs outside the project (tests, a user's program): the project's check does not warn that no output depends on it (`H0311`), and `mix herbrand.nominal --write` leaves its declared types alone. |
| `shared: true` | One program derives it and others read what that one wrote. In a program with a rule or a fact of it, it is derived; in any other it is an input. Top level only. |
| `private: true` | Only its own module's statements name it; another module's is `H0110`. In a linked program it is named with its module (`Herbrand.Link.private_name/2`), so an including module may reuse the name; `Herbrand.Link.written_name/2` reads such a name back as the module wrote it, and `Herbrand.Link.private_relation/2` with the module. Top level only, and neither `library:` nor `shared:`. |
| `inline: true` | A name for a condition: its rules are written into the rules that read it, and it is never computed ([Inline relations](#inline-relations)). |
| `demand: [:column, ...]` | It is derived only for the keys asked of it, and declares the relation `name_asked` of those keys ([Demand](#demand)). |
| `prefer: [by: [:column, ...]]` | Among the rows that agree on those columns, the relation keeps those of the earliest tier that derives any ([Preference](#preference)). |

## Types

A column's type is a primitive, a declared type's name, or
`record(field: type, ...)` written in place.

### Primitives

| Written | Holds |
|---|---|
| `symbol`, `string` | Text. The two are one type. |
| `number`, `int32` | A 32-bit signed integer, from -2,147,483,648 to 2,147,483,647. An amount in thousandths, a time in milliseconds or a size in bytes is an `int64`. |
| `int8`, `int16`, `int64` | Signed integers of that width. |
| `unsigned`, `uint32` | A 32-bit unsigned integer. |
| `uint8`, `uint16`, `uint64` | Unsigned integers of that width. |
| `float`, `f32` | A 32-bit float. |
| `f64` | A 64-bit float. |
| `bool` | `true` or `false`. |
| `id128` | A 128-bit id: compared with `=` and `!=` and joined, never ordered or computed with. `hash128` makes one. |

### Declared types

| Declaration | The type |
|---|---|
| `type point :: record(x: number, y: number)` | A record, built and taken apart as a tuple `{x, y}`. |
| `type sku :: subtype(symbol)` | A nominal subtype: its parent's values, and a type of its own. Two subtypes never meet in one variable or one comparison (`H0501`, `H0502`), and a head column of one takes a parent's value only through `as/2` (`H0503`). |
| `type grade :: one_of("new", "used")` | A closed type: a subtype of `symbol` whose values are the members listed. A misspelt member is `H0505`; no rule makes a value of it by a cast or a computation (`H0508`); an input's row with any other word is refused where it is given. |
| `type sku :: subtype(symbol), made_by: [relation, ...]` | A sealed subtype: only inputs, facts and rules of the relations named make a value of it (`H0507`). `made_by: []` leaves its values to inputs and facts. |
| `type shape :: circle(r: number) \| square(side: number)` | A union of constructors, each with named fields. A constructor with no field is written `none()`. Top level only. |
| `type names :: list(symbol)` | A list. `list(symbol, max: 6)` bounds its length. Top level only. |
| `type shape :: ..., bound: 1_000` | On a union or a list: how many distinct values of it a solve may build before it answers that the bound was reached. A recursion that grows a value of a type with neither `bound:` nor `max:` is warned of (`H1116`). |
| `type node` (in a component) | A type parameter, given by each instance: `instance walk = Reach[node: sku]`. `type node, default: symbol` is one an instance may leave out. |

### Column types

A relation's column may also be `min(type)` or `max(type)`, a lattice column:
the relation keeps one row for each value of its other columns, with the
least or greatest value derived. A relation has at most one. `witness(type)`
is a column carried with the lattice value: of the rows with the best value,
the one whose witnesses are least. Both are of numbers or strings.

```elixir
defmodule Stockroom.Rules.Depth do
  use Herbrand.Rules

  input part_of(part: symbol, assembly: symbol)
  input top(assembly: symbol)

  @doc "How far below a top assembly a part is at its nearest, and through which assembly."
  relation depth(part: symbol, top: symbol, steps: min(number), via: witness(symbol))
  output depth

  rule depth(part: t, top: t, steps: 0, via: t), do: top(t)

  rule depth(part: p, top: t, steps: n + 1, via: a) do
    depth(part: a, top: t, steps: n)
    part_of(p, a)
  end
end
```

```elixir
iex> inputs = %{
...>   top: [["door"]],
...>   part_of: [["hinge", "door"], ["bolt", "hinge"], ["bolt", "door"]]
...> }
iex> Herbrand.solve(Stockroom.Rules.Depth, inputs)
{:ok, %{"depth" => [["bolt", "door", 1, "door"], ["door", "door", 0, "door"], ["hinge", "door", 1, "door"]]}}
```

### Nominal, closed and sealed types at work

```elixir
defmodule Stockroom.Rules.Grades do
  use Herbrand.Rules

  type sku :: subtype(symbol)
  type grade :: one_of("new", "used")

  input stocked(item: sku, grade: grade, label: symbol)

  relation resale(item: sku)
  output resale

  rule resale(i), do: stocked(item: i, grade: "used")
end
```

```elixir
iex> Herbrand.solve(Stockroom.Rules.Grades, %{stocked: [["a-1", "used", "x"], ["a-2", "new", "y"]]})
{:ok, %{"resale" => [["a-1"]]}}
```

A rule that derives a plain `symbol` into a `sku` column, or compares a
`grade` with a word that is no member, does not check:

```elixir
defmodule Stockroom.Rules.GradesWrong do
  use Herbrand.Rules

  include Stockroom.Rules.Grades

  relation relabelled(item: sku)
  output relabelled

  # `l` is a `symbol`, and the head's column is a `sku`.
  rule relabelled(l), do: stocked(label: l)
end

defmodule Stockroom.Rules.GradesMisspelt do
  use Herbrand.Rules

  include Stockroom.Rules.Grades

  relation worn(item: sku)
  output worn

  # No member of `grade` is spelt so.
  rule worn(i), do: stocked(item: i, grade: "usd")
end
```

```elixir
iex> {:error, [diagnostic]} = Herbrand.check(Stockroom.Rules.GradesWrong)
iex> diagnostic.code
"H0503"
iex> {:error, [diagnostic]} = Herbrand.check(Stockroom.Rules.GradesMisspelt)
iex> diagnostic.code
"H0505"
```

`as(value, type)` reads a value as another type of the same representation
(`as(l, sku)`). It is for the place where one value is meant as both types,
and a sealed or closed type takes none. It also names an integer a wider
integer type (`as(n, int64)`), which changes no value either.

## Rules and facts

| Form | Meaning |
|---|---|
| `rule head do ... end` | One body literal per line, all of which hold. |
| `rule head, do: literal` | A one-line body. |
| `rule [head, head] do ... end` | Several heads of one body. |
| `rule head, tier: n do ... end` | The rule is in tier `n` of its relation's preference (0 is the earliest and the default). |
| `rule head, derives_input: true do ... end` | The rule adds rows to an input, or to a shared relation in a program that reads it, on purpose. Without the option that is a warning (`H0310`). |
| `fact name("a", 1)` | One row. Every value is a constant (`H0308`). |
| `facts name: [{"a", 1}, {"b", 2}]` | The same facts, as a table. |

A head and a fact give every column a value (`H0105`). A head's variable is
bound by a positive atom of the body (`H0601`), and a body has at least one
positive atom (`H0603`). A variable used once is a warning (`H0613`): write
`_`, or leave the field out. A rule that a comparison of constants makes
impossible (`1 == 2` in its body, or an atom of an inline relation that asks
for a constant no rule of the relation has there) derives nothing, and is
held to bind its variables all the same (`H0614`).

### Atoms

`stocked(item: i, grade: "used")` names its fields, and a field left out
matches anything. `part_of(p, a)` gives every column by position, which the
linker allows for relations of at most three columns (`H0104`). An atom never
mixes the two. A relation of an instance is `walk.reaches(n)`.

An atom's arguments are variables, constants, `_`, and terms that take a
value apart (a record's tuple, a union's constructor, a list's cell). An
expression as an argument holds the column to its value: `depth(steps: n +
1)` is `depth(steps: steps)` and `steps = n + 1`, the variable named for the
field where the argument names one, so the expression's variables are bound
by other literals. A positive atom takes one, and so does an atom of an
aggregate's body, which holds the equality inside the aggregate. A negated
atom takes none (`H0610`): read the value from a relation that holds it as a
column, and negate beside that atom. A
variable is a name that opens with a lower-case letter. A name that opens
with `_` is no variable: `_owner` is `_` with a word for the argument that is
not read, as in Elixir. It stands where `_` does and nowhere else, and a rule
writes each such name once, since two of them would join nothing. For an
argument that is not read, write `_`, `_owner`, or leave the field out.

### Literals

| Literal | Holds when |
|---|---|
| `r(...)` | A row of `r` matches. |
| `not r(...)` | No row matches. Its variables are bound elsewhere in the rule (`H0602`), and `r` is not derived in the same recursion (`H0701`). |
| `a or b`, `a and b` | Either, or both, inside a group. Elixir's `=` binds more loosely than `or`: write `(x = y) or ...`. |
| `x = e`, `x == e` | The one equality, which binds a variable as well as tests. |
| `!=`, `<`, `<=`, `>`, `>=` | Comparison. Order is of numbers and strings (`H0405`); values of two types never compare (`H0404`). |
| `matches?(text, "regex")` | The whole of `text` matches the regular expression. |
| `contains?(text, part)` | `part` occurs in `text`. Both take the text first, and `not` of either is a literal. |

### Expressions

| Expression | Value |
|---|---|
| `1`, `-1`, `1.5`, `"text"`, `true`, `false` | A constant. A whole number takes the integer type its place asks for (`H0403` where it does not fit). |
| `@name` | The constant a module attribute holds where the statement is written: an integer, a float, a string or a boolean, in a rule or a fact and where a statement takes a number or a string (`limit reaches, @rows`, `file: @name`, `tier: @late`, `bound: @values`, `list(symbol, max: @size)`, `one_of(@member, ...)`). One that holds anything else, or is not set, is refused there. |
| `a + b`, `a - b`, `a * b`, `a ** b`, `-a` | Arithmetic of one number type (`H0407`). Integers of two types are at the narrowest type that holds both ([Integers of two types](#integers-of-two-types)). An integer result that leaves its type's width has no value: the rule derives no row for that binding. A float's always has one, an infinity or the NaN where no number is. |
| `a / b`, `div(a, b)`, `rem(a, b)` | Division, and its remainder. On integers `/` truncates toward zero and `rem` has the sign of `a`. A division by zero has no value: the rule derives no row for that binding. |
| `band(a, b)`, `bor(a, b)`, `bxor(a, b)`, `bnot(a)` | Bitwise, on integers. `&&&` and `\|\|\|` spell `band` and `bor`. |
| `bshl(a, n)`, `bshr(a, n)`, `bshru(a, n)` | Shifts: left, right keeping the sign, right filling with zeros. `<<<`, `>>>`, `bsl` and `bsr` spell the first two. |
| `a <> b` | Concatenation. |
| `min(a, b, ...)`, `max(a, b, ...)` | The least or greatest of two or more numbers of one type, or integers of types one type holds. |
| `x = range(a, b)` | Each whole number from `a` toward `b`, and not `b`. Alone on one side of an `=` (`H0905`). `a` and `b` are of one type, and an `x` of another integer type is compared with the numbers as with any number. |
| `strlen(s)` | A string's length, in characters. |
| `substr(s, start, length)` | A slice, counted in characters. A `start` past the end, or a negative `length`, has no value. |
| `to_string(x)` | A number or a boolean as text. |
| `to_number(s)` | Text read as a 32-bit integer: an optional sign and digits. Any other text has no value. |
| `to_float(x)` | A number, or text, as an `f64`. |
| `trunc(x)` | A float's whole part, as a `number`. |
| `to_int8(n)`, `to_int16(n)`, `to_int32(n)`, `to_int64(n)`, `to_uint8(n)`, `to_uint16(n)`, `to_uint32(n)`, `to_uint64(n)` | An integer of any type as the type named: the same number, and no value where the type does not hold it (`to_int8(128)`, `to_uint32(-1)`), so the rule derives no row for that binding. |
| `hash(a, ...)` | A `uint64` hash of one value or more. |
| `hash128(a, ...)` | An `id128` made of one value or more. |
| `id_with(id, n, m)`, `id_low(id)` | An `id128` with two integers mixed in, and an id's low 64 bits. Lowering uses them for value ids; a rule seldom does. |
| `as(x, type)` | `x` read as another type of the same representation, or an integer as an integer type that holds every value of its own (`as(n, int64)`); no value changes (`H0504`). |
| `{a, b}` | A record's tuple, built or taken apart; `_` skips a component. |
| `{:name, a, b}`, `[]`, `[head \| tail]`, `[a, b]` | A union's value and a list ([Union values and lists](#union-values-and-lists)). |
| `count(body)`, `sum(x, over: body)`, `mean(x, over: body)`, `min(x, over: body)`, `max(x, over: body)` | Aggregates ([Aggregates](#aggregates)). |

Any other name called as a function is `H0412`. A function that has no value
for its arguments (a division by zero, `to_number("x")`, a slice from past
the end) derives no row for that binding, wherever the expression stands;
the solve neither stops nor answers a default.

### Integers of two types

Integers of two types meet with nothing written wherever no value can be
lost. The operands of an arithmetic operator, the sides of a comparison and
the values of `min` and `max` are at the narrowest integer type that holds
every value of both: a `number` and an `int64` at `int64`, a `number` and a
`uint32` at `int64`. An integer in a head fills a column of an integer type
that holds every value of its own.

```elixir
defmodule Stockroom.Rules.Worth do
  use Herbrand.Rules

  input held(item: symbol, count: number)
  input priced(item: symbol, thousandths: int64)

  relation worth(item: symbol, thousandths: int64)
  output worth

  # `c` is a `number` and `p` an `int64`: the product is an `int64`.
  rule worth(i, c * p), do: held(i, c) and priced(i, p)

  relation counted(item: symbol, count: int64)
  output counted

  # A `number` fills an `int64` column.
  rule counted(i, c), do: held(i, c)

  relation small(item: symbol, count: int8)
  output small

  # An `int8` does not hold every `number`: only the items it holds.
  rule small(i, to_int8(c)), do: held(i, c)
end
```

```elixir
iex> Herbrand.solve(Stockroom.Rules.Worth, %{held: [["bolt", 3], ["nut", 4000]], priced: [["bolt", 5_000_000_000]]})
{:ok, %{"counted" => [["bolt", 3], ["nut", 4000]], "small" => [["bolt", 3]], "worth" => [["bolt", 15000000000]]}}
```

Each operator meets its own two operands. In `1000 * c * p` the product
`1000 * c` is of `number`s, and has no value where it leaves a `number`,
before it meets `p`. `as(c, int64)` names `c` the wider type where the rule
wants it sooner: `1000 * as(c, int64) * p` is of `int64`s throughout.

What may lose a value is written, as a function named for the type it
converts to: `to_int8`, `to_int16`, `to_int32`, `to_int64`, `to_uint8`,
`to_uint16`, `to_uint32` and `to_uint64`. Each has no value where its type
does not hold the number, so the rule derives no row there. That is a
narrower type, a signed integer where an unsigned type is held, and an
unsigned one where the signed type of its width is. `uint64` and a signed
type have no type that holds both, so one side of the two is converted
(`H0407`, `H0404`). An atom's column binds or tests a variable at its own
type (`H0401`): two columns of two integer types are named by two variables
and compared. An integer and a float are converted by `to_float` and
`trunc`.

## Aggregates

An aggregate is a value over the matches of a body of its own: atoms,
comparisons and string tests joined by `and`. A variable the body shares
with the rest of the rule picks the group. Every other variable the body
names is one of the things counted, and `_` is no variable: `count(part_of(_,
a))` is 0 or 1, and `count(part_of(p, a))` counts the parts. A variable that
two aggregates of one rule both name is shared with the rest of the rule,
so each aggregate below names its own (`H0607`).

```elixir
defmodule Stockroom.Rules.Stock do
  use Herbrand.Rules

  input assembly(name: symbol)
  input part_of(part: symbol, assembly: symbol)
  input price(part: symbol, cents: number)

  @doc "How many parts an assembly has, what they cost together, and the dearest."
  relation bill(assembly: symbol, parts: number, cents: number, dearest: number)
  output bill

  rule bill(assembly: a, parts: n, cents: total, dearest: most) do
    assembly(a)
    n = count(part_of(r, a))
    total = sum(c, over: part_of(p, a) and price(p, c))
    most = max(d, over: part_of(q, a) and price(q, d))
  end

  @doc "What a part of an assembly costs on average."
  relation usual(assembly: symbol, cents: f64)
  output usual

  rule usual(a, mean(c, over: part_of(p, a) and price(p, c))), do: assembly(a)
end
```

```elixir
iex> inputs = %{
...>   assembly: [["door"]],
...>   part_of: [["hinge", "door"], ["bolt", "door"]],
...>   price: [["hinge", 250], ["bolt", 10]]
...> }
iex> Herbrand.solve(Stockroom.Rules.Stock, inputs)
{:ok, %{"bill" => [["door", 2, 260, 250]], "usual" => [["door", 130.0]]}}
```

A `count` of no match is 0, so the rule gives every assembly a row; `min`,
`max` and `mean` of no match have no value, and the rule derives no row. A
`sum` is of its targets' type and is exact; a `mean` is a float whatever
number its targets are (an `f64`, or an `f32` where its column is one): the
float nearest their sum over their count. An
aggregate reads no relation of its own recursion (`H0702`).

## Preference

`prefer: [by: [...]]` says once, on the relation, what a negation in each
fallback rule would say again. The rows that agree on the `by:` columns are a
group, and of the rows derived for a group the relation holds those of the
earliest tier that derives any.

```elixir
defmodule Stockroom.Rules.Supplier do
  use Herbrand.Rules

  input part(name: symbol)
  input contract(part: symbol, supplier: symbol)

  @doc "Who supplies a part: its contracted suppliers, or the open market where it has none."
  relation supplied_by(part: symbol, supplier: symbol), prefer: [by: [:part]]
  output supplied_by

  rule supplied_by(p, s), do: contract(p, s)
  rule supplied_by(p, "market"), tier: 1, do: part(p)
end
```

```elixir
iex> inputs = %{part: [["bolt"], ["hinge"]], contract: [["bolt", "acme"], ["bolt", "bolts-r-us"]]}
iex> Herbrand.solve(Stockroom.Rules.Supplier, inputs)
{:ok, %{"supplied_by" => [["bolt", "acme"], ["bolt", "bolts-r-us"], ["hinge", "market"]]}}
```

A relation with a preference has no lattice column, is no input, and is
derived inside no recursion (`H0801` to `H0805`).

## Union values and lists

In a rule a union's value is a tuple that opens with its constructor's name,
and a list is a list. A term stands in a head, on either side of `=` or
`!=`, and as an atom's argument, where it matches the rows that hold a value
of that spelling and binds its variables. Values compare with `=` and `!=`
only (`H1110`).

```elixir
defmodule Stockroom.Rules.Route do
  use Herbrand.Rules

  type place :: shelf(aisle: number, level: number) | dock()
  type path :: list(symbol, max: 8)

  input stored(part: symbol, at: place)
  input part_of(part: symbol, assembly: symbol)
  input top(assembly: symbol)

  @doc "A part kept on a shelf above the second level."
  relation high(part: symbol, level: number)
  output high

  rule high(p, l) do
    stored(p, {:shelf, _, l})
    l > 2
  end

  @doc "The assemblies from a part up to a top assembly, nearest first."
  relation route(part: symbol, path: path)
  output route

  rule route(t, [t]), do: top(t)

  rule route(p, [p | rest]) do
    part_of(p, a)
    route(a, rest)
  end
end
```

```elixir
iex> inputs = %{
...>   stored: [["bolt", {:shelf, 4, 3}], ["door", {:dock}]],
...>   part_of: [["bolt", "hinge"], ["hinge", "door"]],
...>   top: [["door"]]
...> }
iex> Herbrand.solve(Stockroom.Rules.Route, inputs)
{:ok,
 %{
   "high" => [["bolt", 3]],
   "route" => [["bolt", ["bolt", "hinge", "door"]], ["door", ["door"]], ["hinge", ["hinge", "door"]]]
 }}
```

Two unions may declare a constructor of one name: a term is of the union its
place asks for, and `as({:dock}, place)` says so where no place does
(`H1111`). A value held apart from a constructor's term with `_` in it (`at
!= {:shelf, _, _}`) is "not of this constructor".

Elixir reads a list of two-element tuples that each open with an atom as a
keyword list, and a lone keyword list in an atom names fields: write
`seen(values: [{:dock}])`, or the tail, `seen([{:dock} | []])`.

## Inline relations

A relation declared `inline: true` is never computed: a rule that reads it
means what it would with the relation's rules written in its place. Its
rules may leave their heads' variables to the rule that reads them.

```elixir
defmodule Stockroom.Rules.Bulky do
  use Herbrand.Rules

  input crate(name: symbol, width: number, height: number)

  relation oversize(width: number, height: number), inline: true
  rule oversize(w, h), do: w * h > 100

  relation bulky(name: symbol)
  output bulky

  rule bulky(n) do
    crate(n, w, h)
    oversize(w, h)
  end
end
```

```elixir
iex> Herbrand.solve(Stockroom.Rules.Bulky, %{crate: [["a", 20, 6], ["b", 5, 5]]})
{:ok, %{"bulky" => [["a"]]}}
```

An inline relation is no input, no output and no lattice, has a rule, reads
itself through no chain of inline relations, and is negated or aggregated
only where its rule stands alone (`H0901` to `H0904`).

It is a relation all the same, and its atom's arguments are of its columns'
types as any atom's are: an integer of another type than the column's is
`H0401`, narrower or wider, so one inline relation is not a condition of
numbers of every width. Name the value the column's type first
(`wide = as(x, int64)`), or declare a relation for each type. Inside its
rule, an equality that holds a variable of the head no atom binds to a
value gives the variable that value where a reader leaves it, so the value
is one the variable's column holds (`H0414`): write `as(v, number) = x` to
compare, or `v = to_int8(x)` to convert.

## Demand

`demand: [:key, ...]` names the columns a reader asks by, and declares the
relation of the keys asked for: `name_asked`, a column for each key, of the
key's type. The relation is derived only for the keys that relation holds:
each of its rules is read with `name_asked(...)` in its body.

```elixir
defmodule Stockroom.Rules.Needed do
  use Herbrand.Rules

  input part_of(part: symbol, assembly: symbol)
  input ordered(assembly: symbol)

  @doc "Every part an assembly needs, derived for the assemblies asked for."
  relation needs(assembly: symbol, part: symbol), demand: [:assembly]
  output needs

  rule needs(a, p), do: part_of(p, a)

  rule needs(a, p) do
    part_of(mid, a)
    needs(mid, p)
  end

  # An order asks for its assembly, and an assembly for those inside it.
  rule needs_asked(a), do: ordered(a)

  rule needs_asked(mid) do
    needs_asked(a)
    part_of(mid, a)
  end
end
```

```elixir
iex> inputs = %{
...>   ordered: [["hinge"]],
...>   part_of: [["bolt", "hinge"], ["hinge", "door"], ["pane", "door"]]
...> }
iex> Herbrand.solve(Stockroom.Rules.Needed, inputs)
{:ok, %{"needs" => [["hinge", "bolt"]]}}
```

The demanded relation owns `name_asked`: nothing else declares it, and a
`demand:` that is dropped leaves every asker naming a relation that is not
there. What an author needs to know of it:

- A demanded relation that is read and that nothing asks for is an error
  (`H1001`).
- `name_asked` has the key columns' types, nominal types among them. An
  asker that holds a key as the parent type casts: `rule
  needs_asked(as(a, sku)), do: named(a)`. A sealed or closed key takes no
  cast: read it from a column of the type.
- At a key nothing asked for the relation holds no row, so a negation of it
  holds there and a count of it is 0. A rule that negates or counts it at a
  key the rule brings says the key is asked for (`H1007`, a warning): `not
  needs(a, p)` beside `needs_asked(a)`, and for a count the literal inside
  it, `count(needs(a, p) and needs_asked(a))`. Reading `needs_asked(a)` asks
  for nothing: it holds the rule to the keys something asked for.
- A rule of the relation leaves the guard to the declaration (`H1008`).
- A demanded relation that is `private: true` keeps `name_asked` private
  with it: only its own module asks.
- Several relations asked for by one question each have a relation of keys.
  The module that declares them says which one is the question's, and the
  others copy its keys (`rule b_asked(k), do: a_asked(k)`). One relation of
  keys that several relations name is not built.

The other faults of a demand are `H1002` to `H1005` and `H1009`.

## Components

A component holds relations, types, rules, facts and instances, written
once and instantiated where needed. An instance's relations are named
`instance.relation`. A component leaves two kinds of thing to its instance:
a relation, given by a binding (`edge: part_of` means the rule `rule
walk.edge(a, b), do: part_of(a, b)`, column for column), and a type
parameter, given in brackets. `component Name, extends: Parent do ... end`
is `Parent` with more members.

```elixir
defmodule Stockroom.Rules.Closure do
  use Herbrand.Rules

  type sku :: subtype(symbol)

  component Reach do
    type node, default: symbol

    relation edge(from: node, to: node)
    relation seed(node: node)
    relation reaches(node: node)

    rule reaches(n), do: seed(n)

    rule reaches(t) do
      reaches(f)
      edge(f, t)
    end
  end

  input contains(assembly: sku, part: sku)
  input recalled(part: sku)

  instance affected = Reach[node: sku], edge: contains

  # A recalled part's assemblies are found by walking the other way.
  input used_in(part: sku, assembly: sku)
  instance tainted = Reach[node: sku], edge: used_in, seed: recalled

  relation inside(part: sku)
  output inside
  rule affected.seed(p), do: recalled(p)
  rule inside(p), do: affected.reaches(p)

  relation holding(assembly: sku)
  output holding
  rule holding(a), do: tainted.reaches(a)
end
```

```elixir
iex> inputs = %{
...>   contains: [["door", "hinge"], ["hinge", "bolt"]],
...>   used_in: [["bolt", "hinge"], ["hinge", "door"]],
...>   recalled: [["hinge"]]
...> }
iex> Herbrand.solve(Stockroom.Rules.Closure, inputs)
{:ok, %{"holding" => [["door"], ["hinge"]], "inside" => [["bolt"], ["hinge"]]}}
```

An instance binds only members its component reads and does not derive
(`H0205` to `H0207`); a type parameter is given or has a default (`H0208` to
`H0210`). Union and list types are declared at the top level, never in a
component (`H1101`).

## Programs

Modules `include` one another, and a program is the modules reached from an
entry module. Names resolve over the whole linked program: a module may read
a relation its includer declares. A project declares each program it ships:

```elixir
defmodule Stockroom.Programs.Parts do
  use Herbrand.Program, entry: Stockroom.Rules.Parts
end
```

| Option of `use Herbrand.Program` | Meaning |
|---|---|
| `entry:` | The rule module the program is linked from, named in full. |
| `name:` | What reports call the program (default: the module's last part, in snake case). |
| `interface:` | Whether an incremental engine must be able to host it: an input and an output, columns an engine can exchange, names FlowLog can take (default `true`). |
| `complete:` | Whether every relation it reads must be derived in it or given to it (`H0312`; default `true`). |
| `lints:` | The project's own checks of the program (`Herbrand.Lint`), as modules. |

The `:herbrand` Mix compiler (`Mix.Tasks.Compile.Herbrand`), listed after the
compilers that build the modules, links and checks every program a project
defines and reports each fault at its rule's line. It takes `--force`,
`--warnings-as-errors` and `--all-warnings`.

A program module holds these options and nothing of its rules: each call
links the rule modules as the VM holds them, so a rule edited and compiled
again is the rule the next call solves, and the program module is not built
again for it. Its own `module_info(:md5)` therefore says nothing of the
rules. What names the program is `Herbrand.Program.digest/1`: a digest of
every statement of every module the program links, which stands through a
build that changes no statement (a comment, a blank line, a `@doc`) and
moves with any that does. It is what a host keys a kept answer by:

```elixir
iex> {:ok, digest} = Herbrand.Program.digest(Stockroom.Programs.Parts)
iex> {:ok, digest} == Herbrand.Program.digest(Stockroom.Rules.Parts)
true
```

```elixir
iex> {:ok, elaborated} = Herbrand.check(Stockroom.Programs.Parts)
iex> elaborated.warnings
[]
```

### Checking and solving

| Call | Answers |
|---|---|
| `Herbrand.check(program, opts)` | `{:ok, %Herbrand.Elaborated{}}`, with its warnings, or `{:error, diagnostics}`. Options: `interface:` and `complete:` as above (a rule module is checked with `complete: false`), `of:` for whose diagnostics come back: the program's own modules' by default (`:own`: those of its entry's application), `:all`, an application, a list of them, or a function of a rule module; and `relations:` for the relations a solve is to answer beside the outputs (below). |
| `Herbrand.check!(program, opts)` | The elaborated program, or `Herbrand.Check.Error` raised with every diagnostic. |
| `Herbrand.solve(program, inputs, opts)` | The outputs' rows on the reference engine, `{:limit, exceeded}` where a `limit` was outgrown, `{:bound, type}` where a type's `bound:` was reached, or `{:error, diagnostics}`. Options: `mode:` (`:semi_naive` or `:naive`), `relations:` (`:outputs`, `:all` or a list of names: below), `max_rounds:` and `max_value_size:`. |
| `Herbrand.explain(code)` | What a diagnostic code means, with a program that shows it. |
| `Herbrand.Program.digest(program)` | `{:ok, digest}`, the identity of the linked program: what to key a kept answer by. It moves with any statement of any module the program links, a renamed variable included, and with nothing else. |
| `Herbrand.Rules.facts(module, relation)` | The facts a rule module states, as rows, for host code that words a message from a rule's table. |
| `Herbrand.Rules.relations(module)` | The relations a module declares, with their columns. |
| `Herbrand.Rules.inputs(module)` | The relations a module, or one it includes, names in an `input`: what a host may give rows to, read with nothing linked. |
| `Herbrand.Vocabulary` | The language's words as data: `statements/0`, `options/1`, `primitives/0`, the operators, `forms/0`, `functions/0`. The macros and the checker read it, and so may an editor or a linter. |
| `Herbrand.FlowLog.prepare(program, opts)`, `inputs/2`, `answer/2` | A program checked, lowered and written for a FlowLog engine, or `{:error, diagnostics}`; its inputs written as the engine reads them; and the engine's files read back as the answer. `prepare` takes what `check` takes and its options, and checks with `interface: true` where `solve` checks without. The engine is a host's. |

A solve answers the relations a program declares outputs. `relations:` asks
for more, with no edit of the rules, to find why an output holds a row or
lacks one: `:all` for every relation an output depends on, or a list of names
for those relations and the outputs.

```elixir
iex> Herbrand.solve(Stockroom.Rules.Parts, %{part_of: [["bolt", "hinge"]]}, relations: :all)
{:ok, %{"part_of" => [["bolt", "hinge"]], "within" => [["bolt", "hinge"]]}}
iex> Herbrand.solve(Stockroom.Rules.Parts, %{part_of: [["bolt", "hinge"]]}, relations: [:part_of])
{:ok, %{"part_of" => [["bolt", "hinge"]], "within" => [["bolt", "hinge"]]}}
```

| Asked for | Answered |
|---|---|
| A relation of an instance | Under the name the program gives it, `walk.reaches`. |
| A relation a module keeps private | Under its name in the linked program (`Herbrand.Link.private_name/2`). |
| A demanded relation | The rows of the keys its demand relation holds, which is the relation the program defines. |
| A relation with a `min`, `max` or witness column, or a preference | The rows a reader of it reads: the best of each key, the earliest tier of each group. |
| An input an output depends on | The rows given, and any a rule adds (`derives_input: true`). |
| A relation no output depends on, by name | Solved as an output is: its rules are checked as an output's are and run, and an input it reads must be given. `:all` leaves it out. |
| An inline relation | Nothing: it has no rows, and naming one raises. Drop `inline: true` to read what its rules derive. |

The program solved is the one that declares each relation asked for an output
(`Herbrand.Elaborated.answering/2`), so both engines answer the same rows. The
reference engine answers any relation. `Herbrand.FlowLog.prepare/2` takes the
same option and writes those outputs into the text an engine is given: that is
another text and another engine than the program's own, and a relation with a
boolean or a record column is refused there, as an output with one is
(`H1208`, `H1209`).

A limit is answered, never a part of the rows:

```elixir
defmodule Stockroom.Rules.Capped do
  use Herbrand.Rules

  include Stockroom.Rules.Parts

  limit within, 2
end
```

```elixir
iex> Herbrand.solve(Stockroom.Rules.Capped, %{part_of: [["bolt", "hinge"], ["hinge", "door"]]})
{:limit, %{relation: "within", limit: 2, rows: 3}}
```

`mix herbrand.nominal` reads a project's programs together, follows values
from the typed columns through every rule, and reports which derived columns
one nominal subtype reaches (`--write` declares them), which two reach, and
which stayed untyped and why.

## Diagnostics

Every diagnostic has a code that keeps its meaning, a place, and what to
write instead. `Herbrand.Diagnostic.Codes` is the table, with the reason and
the fix of each, and `Herbrand.explain/1` prints one entry. The families, and
the codes of each:

| Family | Codes |
|---|---|
| Linking rule modules | `H0101` unknown relation, `H0102` unknown field, `H0103` arity, `H0104` positional atom too wide, `H0105` incomplete head or fact, `H0106` not a rule module, `H0107` circular include, `H0108` stale build, `H0109` ambiguous relation, `H0110` private relation |
| Components and instances | `H0201` unknown component, `H0202` circular inheritance, `H0203` circular instantiation, `H0204` unresolved instance, `H0205` binding of an unknown member, `H0206` binding of another width, `H0207` binding of a derived member, `H0208` type parameter missing, `H0209` type parameter unknown, `H0210` type parameter outside a component |
| Declarations | `H0301` duplicate relation, `H0302` duplicate type, `H0303` unknown type, `H0304` recursive type, `H0305` duplicate directive, `H0306` lattice columns, `H0307` lattice of an unordered type, `H0308` fact not constant, `H0309` no output, `H0310` a rule derives an input (warning), `H0311` unreached relation (warning), `H0312` underived relation |
| Types | `H0401` type conflict, `H0402` constant or computed argument of another kind, `H0403` integer width, `H0404` compared types, `H0405` unordered comparison, `H0406` string test of a non-string, `H0407` mixed arithmetic, `H0408` arithmetic operand, `H0410` function arity, `H0411` function argument types, `H0412` unknown function, `H0413` tuple shape, `H0414` head type, `H0415` aggregate of a non-number |
| Nominal, closed and sealed types | `H0501` nominal subtypes meet, `H0502` nominal subtypes compared, `H0503` parent's value in a subtype's head column, `H0504` cast between representations, `H0505` no member of a closed type, `H0506` closed type declaration, `H0507` sealed value made outside its makers, `H0508` closed value computed |
| Safety | `H0601` unbound head variable, `H0602` unbound read, `H0603` no positive atom, `H0604` wildcard as a value, `H0605` empty aggregate, `H0606` aggregate reads its own value, `H0607` group bound only inside the aggregate, `H0608` unbound aggregate variable, `H0609` fixed aggregate target, `H0610` computed value in a test, `H0611` record in a test, `H0612` variable of a negated term, `H0613` variable used once (warning), `H0614` unbound variable in a rule constants make impossible |
| Stratification | `H0701` negation in recursion, `H0702` aggregate in recursion, `H0703` lattice read in its recursion |
| Preference and witnesses | `H0801` `by:` columns, `H0802` preference with a lattice, `H0803` tier on an input, `H0804` tier without a preference, `H0805` preference in a recursion, `H0806` witness without a lattice, `H0807` witness of an unordered type, `H0808` witness on an input, `H0809` witness read in its recursion |
| Inline relations and ranges | `H0901` inline and declared otherwise, `H0902` inline without a rule, `H0903` inline cycle, `H0904` inline rule not alone, `H0905` place of a `range` |
| Demand | `H1001` demanded and unasked, `H1002` demand key, `H1003` demanded input, `H1004` demanded member bound, `H1005` demand under several heads, `H1007` negated or counted where not asked (warning), `H1008` guard written out (warning), `H1009` demand relation built as data |
| Union values and lists | `H1101` value type in a component, `H1102` union without a constructor, `H1103` constructor twice, `H1104` field twice, `H1105` type written in place, `H1106` subtype of a value type, `H1107` unknown constructor, `H1108` constructor arity, `H1109` term of another type, `H1110` operation on a value, `H1111` ambiguous constructor, `H1112` list `max:`, `H1113` `bound:` on another type, `H1114` `bound:` value, `H1115` reserved name, `H1116` unbounded growth (warning) |
| A program an engine hosts | `H1201` mode on a derived relation, `H1202` input not mutable, `H1203` record column on an input, `H1204` no live input, `H1205` no live output, `H1206` output file twice, `H1207` input or output without columns, `H1208` column an engine cannot exchange, `H1209` boolean field reached by an input or output |
| Names FlowLog cannot take | `H1301` name the engine cannot spell, `H1302` Rust keyword, `H1303` name clash in the generated engine, `H1304` relation named `match` or `contains` |
| A project's programs together | `H1401` relation declared by two modules of a project, `H1402` lint that cannot be loaded, `H1403` errors at modules whose diagnostics were not asked for |

A fault of safety or stratification in a rule no output depends on is a
warning with the same code, since an engine checks those only for rules that
run.
