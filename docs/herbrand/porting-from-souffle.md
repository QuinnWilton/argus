# Porting rules from Soufflé

Herbrand's rules read much as Soufflé's do, and most of a Soufflé program
carries over construct for construct. This document is about the rest: where
a construct is spelled otherwise, and where the same text means something
else. For each it says how to recognise the construct in Soufflé source and
the Herbrand spelling that keeps Soufflé's rows.

Every row marked **tested** is held by `test/herbrand/porting_souffle_test.exs`:
`test/herbrand/fixtures/porting/porting.dl` is the Soufflé text, its saved
rows are what Soufflé 2.5 answered (64-bit words), and
`Herbrand.Test.PortingRules` is the Herbrand spelling, which the reference
engine answers the same rows for, and FlowLog too wherever a host runs it
(argus holds its engine to the same fixture). Where `souffle` is installed the
test runs it again. What Herbrand's own constructs mean is in
[`semantics.md`](semantics.md); this document changes none of it.

## Spelled otherwise, meaning the same

| Soufflé | Herbrand | Notes |
| --- | --- | --- |
| `.decl r(x: number, s: symbol)` | `relation r(x: number, s: symbol)` | An atom of more than three columns names its fields: `r(x: x, s: s)`. |
| `.decl r(...) inline` | `relation r(...), inline: true` | See "Inline relations" below. **tested** |
| `.decl r(...)` with `.input r` | `input r(...)` | One statement declares the relation and says it is read from outside. |
| `.output r` | `output r` | |
| `.plan 1:(2,1)` | nothing | The engine plans its own joins. Drop it. |
| `a(x) :- b(x), c(x).` | `rule a(x) do b(x); c(x) end`, one literal a line | |
| `!r(x)` | `not r(x)` | |
| `( a ; b )` | `a or b` | An equality inside a group takes parentheses: `(x = 1) or (x = 2)`. Elixir's `=` binds more loosely than `and` and `or`. |
| `match(pattern, s)`, `contains(part, s)` | `matches?(s, pattern)`, `contains?(s, part)` | The text comes first, as in `String.contains?/2`. A match is of the whole string. |
| `cat(a, b, c)` | `a <> b <> c` | `cat` of one part is the part. **tested** |
| `x / y`, `x % y` | `x / y`, `rem(x, y)` | Both truncate toward zero; a remainder has its dividend's sign. **tested** |
| `band`, `bor`, `bxor`, `bshl`, `bshr`, `bshru` (or `&`, `\|`, `<<`, `>>`, `>>>`) | `band(a, b)`, `bor(a, b)`, `bxor(a, b)`, `bshl(a, n)`, `bshr(a, n)`, `bshru(a, n)` | Elixir's `&&&`, `\|\|\|`, `<<<`, `>>>` are accepted too. **tested** |
| `bnot x`, `~x` | `bnot(x)` | Signed types. **tested** |
| `-x` | `-x` | It is `0 - x`, and `0.0 - x` of a float. |
| `min(a, b)`, `max(a, b, c)` | `min(a, b)`, `max(a, b, c)` | Numbers only: see "Functions" below. **tested** |
| `to_float(n)`, `to_float(s)` | `to_float(n)`, `to_float(s)` | The value is an `f64`. **tested** |
| `to_number(x)` of a float | `trunc(x)` | **tested** |
| `x = range(a, b)` | `x = range(a, b)` | Both directions, as Soufflé's. **tested** |
| `f(range(a, b))` | `n = range(a, b)`, then `f(n)` | A range stands alone on one side of `=` (`H0905`). **tested** |
| `n = count : { r(x, y) }` | `n = count(r(x, y))` | See "Aggregates" below for `_`. |
| `m = min v : { r(k, v), v > c }` | `m = min(v, over: r(k, v) and v > c)` | Also `max` and `sum`. **tested** |
| `float` | `f64` | Soufflé's `float` is 64 bits in a 64-bit build. Herbrand's `float` is FlowLog's, an `f32`. |
| `1.5` | `1.5` | Soufflé has no exponent in a constant; Herbrand takes Elixir's (`3.4e38`) and writes it out. |
| `[a, b]`, `nil`, `$C(a, b)` | `{a, b}` or a list, `[]`, `{:c, a, b}` | Records, lists and unions: `Herbrand.Rules`, "Union values and lists". |
| `$Number(v)`, a constructor named as a primitive type is | `{:plain_number, v}`, under another name | A constructor takes no primitive's name (`number`, `symbol`, `float`). |
| `r(x, [a, b])`, a plain record as a body atom's argument | `r(x, {a, b})` | A record's tuple stands as a positive atom's argument, and means a variable there and the equality that takes it apart: `r(x, p)` and `p = {a, b}`, which may be written out. A record inside a union value or a list stays where it is: `[{size, name} \| rest]`. |
| `h("x") :- !r(_).`, a body with no positive atom | `unit(0)` before the test, with `fact unit(0)` | See "Rules that only test" below. **tested** |
| `!r(k, v + 1)`, and `w = v + 1, !r(k, w)` | a relation of the rest of the body with `w` a column, then `not r(k, w)` | See "Rules that only test" below. **tested** |
| `a(...) <= a(...) :- c.` | a plain relation and an aggregate | See "Subsumption" below. **tested** |

## The same text, another meaning

### Aggregates over `_`

Soufflé's `count` and `sum` range over the rows that match the body: `_` is a
variable like any other. Herbrand's range over the distinct bindings of the
variables the body names, and `_` is no variable.

| Soufflé | Rows | Herbrand, same text | Herbrand, same rows |
| --- | --- | --- | --- |
| `n = count : { e(k, _) }` | the rows of `e` for `k` | `count(e(k, _))`: 1 where there is any, else 0 | `count(e(k, v))` |
| `1 = count : { e(k, _) }` | exactly one row | always true where there is a row | `1 = count(e(k, v))` |
| `n = sum v : { e(_, v) }` | adds `v` once a row | adds each distinct `v` once | `sum(v, over: e(k, v))` |

**Recognise it**: a `_` inside the braces of a `count` or a `sum`. **Keep the
meaning**: give every `_` there a name of its own. A variable an aggregate
alone names draws no used-once warning. `min` and `max` answer the same either
way. **tested**

### Strings count characters

`strlen` and `substr` count bytes in Soufflé and characters (Unicode scalar
values) in Herbrand.

| Soufflé | On `"héllo"` | Herbrand |
| --- | --- | --- |
| `strlen(s)` | 6 | 5 |
| `substr(s, 1, 2)` | `"é"` (two bytes) | `"él"` |

**Recognise it**: `strlen` or `substr` over text that may hold a character
outside ASCII. **Keep the meaning**: nothing counts bytes. On ASCII text the
rows are the same; elsewhere positions move, and a rule that walks a text a
position at a time moves with them consistently. A Soufflé slice can also cut
a character in half, which no Herbrand string holds. **tested**

### A slice from past the end

`substr(s, start, len)` with `start` past the end of `s` (or negative) is `""`
in Soufflé, with a warning, and has no value in Herbrand, so the rule derives
no row. A `start` equal to the length is `""` in both, and a `len` past the
end takes the rest in both.

**Recognise it**: a `substr` whose `start` no condition holds within the
text. **Keep the meaning**: say the empty string where Soufflé gives it:

```elixir
(start <= strlen(s) and (u = substr(s, start, len))) or (start > strlen(s) and (u = ""))
```

**tested**

### Text read as a number

| Soufflé | Herbrand |
| --- | --- |
| `to_number("12")`, `"-7"`, `"+5"`, `"007"` | the same numbers |
| `to_number(" 12")`, `"12abc"`, `"1.5"`, `"0x10"` | 12, 12, 1, 16 in Soufflé (the longest prefix that reads, hexadecimal too); no value in Herbrand |
| `to_number("")`, `"abc"` | Soufflé stops the whole solve with an error; no value in Herbrand |
| `to_float("abc")` | the same: an error there, no value here |
| `to_float("3.4e38")`, `"5"`, `"-0.5"` | the same floats |

**Recognise it**: `to_number` or `to_float` of text no `match` holds to a
decimal. **Keep the meaning**: a rule that guards the text with `matches?(s,
"-?[0-9]+")` first means the same in both. Without a guard Herbrand drops the row where
Soufflé would read a prefix or stop. **tested** for guarded text.

### Numbers are 32 bits

Soufflé's `number` is 32 or 64 bits by how it was built. Herbrand's is `int32`,
and `int64` is a type of its own.

| | Soufflé | Herbrand |
| --- | --- | --- |
| a result past the width | wraps | has no value: the rule derives no row |
| `1 bshl 40` | 1099511627776 at 64 bits | 256 at `number` (a shift's count is read modulo 32); 1099511627776 in an `int64` column |
| `x / 0`, `x % 0` | 0, or a trap, by platform | no value |
| `ftoi` past the width | the nearest end at 64 bits, 0 for a NaN | no value |

**Recognise it**: arithmetic that can pass 2³¹, a shift by 32 or more, a
divisor nothing holds away from zero. **Keep the meaning**: declare the
column `int64` where the width is wanted (a constant takes its column's type,
`as(40, int64)` gives one a type where nothing else does, and a `number`
beside an `int64` is computed with as an `int64`); guard a divisor
as Soufflé rules already must (`x / max(y, 1)` means the same in both). A rule
that relied on wrapping has no spelling. **tested**

### Floats

| | Soufflé | Herbrand |
| --- | --- | --- |
| `-0.0 = 0.0` | false: floats compare by their bits | true: one zero |
| a NaN | equal to itself, neither less nor greater than anything | equal to itself, and after every other float |
| `to_string(1.5)` | `"1.500000"` | `"1.5"`: the shortest decimal that reads back |
| `to_string(100.0)` | `"100.000000"` | `"100"` |

**Recognise it**: a `float` column compared with `=`, a NaN that can arise
(`0.0 / 0.0`), `to_string` of a float. **Keep the meaning**: rows differ only
for `-0`, a NaN and a float's text. Nothing writes six decimals.

### Functions

- `min` and `max` take numbers. Soufflé's also take symbols, by their bytes:
  write `(a <= b and (m = a)) or (a > b and (m = b))`.
- `range(a, b, step)`, `ord`, `lnot`, `land`, `lor`, `lxor`, `$` (the
  counter) and user-defined functors have no spelling.
- `match` holds the whole string to a regular expression in both. Soufflé
  reads the pattern as C++'s `std::regex` and FlowLog as Rust's `regex`; the
  part both read alike is in `semantics.md`, "Patterns".
- Strings order by their bytes in both. **tested**

## Rules that only test

A Herbrand rule derives a row for each match of its positive atoms, and an
atom that only tests (a negated atom, an atom of an aggregate) takes
variables that a positive atom binds. Soufflé asks less of both.

- **No positive atom.** `default("x") :- !chosen(_).` is a rule in Soufflé.
  Here it is refused (`H0603`): give the program a relation of one row and
  read it first.

  ```elixir
  relation unit(u: number)
  fact unit(0)

  rule default("x") do
    unit(0)
    not chosen(_)
  end
  ```

- **A computed value in a testing atom.** `gap(k, v) :- e(k, v), !e(k, v + 1).`
  and the same through a variable (`w = v + 1, !e(k, w)`, or `n = count : {
  e(k, w) }`) are refused (`H0610`): nothing binds `w` but an equality. Give
  the rest of the body a relation of its own that holds the value as a
  column, and test beside it.

  ```elixir
  relation gap_before(k: symbol, v: number, w: number)
  rule gap_before(k, v, v + 1), do: e(k, v)

  rule gap(k, v) do
    gap_before(k, v, w)
    not e(k, w)
  end
  ```

  A variable a `range` gives (`s = range(1, 4), !used(s)`) is bound, and
  needs none of this. Nor does a count whose atom takes the expression as
  its argument, `n = count(e(k, v + 1))`: an atom of an aggregate's body
  binds its column, and the expression is held to it there.

Both keep Soufflé's rows. **tested**

## Facts files

Soufflé reads a field of a `.facts` file as the bytes between two tabs.
How a field of a FlowLog engine's file is escaped is its host's business
(`Herbrand.FlowLog`). argus's host unescapes each field as it reads it (`\\`
is one backslash, `\t` a tab), and argus writes its facts escaped. So a file
argus wrote, read by Soufflé, gave rules the escaped text: a literal
the code writes as `~c"\t"` reached Soufflé's rules with two backslashes and
reaches Herbrand's with one. Rules that scan such text a character at a time
derive other rows for it. Comparing the two engines on one file, give
FlowLog each field escaped once more, so that both read the same text.

## Inline relations

`inline: true` means what Soufflé's `inline` does: a reader reads the
relation's rules written in its place. Three things differ at the edges.

- **A negated inline relation.** Soufflé writes one in only where its rule
  names no variable of its own, and refuses the program otherwise ("Cannot
  inline negated relation which may introduce new variables"). Herbrand reads a
  negated inline relation, and one inside an aggregate, as a relation of its
  own, computed from its rules, so any inline relation whose rules bind their
  head's variables may be negated (`H0904` says when one's do not). The rows
  are the same wherever Soufflé accepts the program. **tested**
- **A rule that needs its reader** (`big(v) :- v > 4.`) is the same in both:
  the reader gives the variable its value. A rule module holds such a rule in
  the module that declares the relation, which is how the macros know its
  head needs no binding.
- **Diagnostics** are at the atom that reads the relation, for a fault that
  writing it in makes.

## Subsumption

Soufflé's `a(k, x) <= a(k, y) :- x < y.` deletes a row when another of its key
dominates it. Herbrand has no subsumption. A relation that only keeps its
dominant rows is spelled in two steps: the relation without the subsumption,
then the rows no row of the key dominates.

```
chain(k, v, to_string(v)) :- e(k, v), v = min w : { e(k, w) }.
chain(k, w, cat(text, "/", to_string(w))) :- chain(k, v, text), next(k, v, w).
chain(k, earlier, part) <= chain(k, later, whole) :- earlier < later.
```

```elixir
relation chain_upto(k: symbol, last: number, text: symbol)

rule chain_upto(k, v, to_string(v)) do
  e(k, v)
  v = min(w, over: e(k, w))
end

rule chain_upto(k, w, text <> "/" <> to_string(w)) do
  chain_upto(k, v, text)
  next(k, v, w)
end

relation chain(k: symbol, last: number, text: symbol)

rule chain(k, last, text) do
  chain_upto(k, last, text)
  last = max(l, over: chain_upto(k, l, _))
end
```

This keeps every row whose `last` is its key's greatest, which is what the
subsumption leaves: a row gives way only to one that is strictly later.
**tested**, on a recursion that builds its rows a step at a time (the
fixture's `chain`), and on a relation where two rows of a key share the
greatest `last` and both stay.

A lattice column with a witness says nearly the same in one declaration:

```elixir
relation chain(k: symbol, last: max(number), text: witness(symbol))
rule chain(k, last, text), do: chain_upto(k, last, text)
```

It keeps one row for each key, the one of least `text` among those of the
greatest `last`, so it is the same relation only where a key's greatest `last`
has one row. **tested** both ways. Neither form can replace `chain_upto` inside
its own recursion: the recursion reads `last` to join on, which a lattice value
in its own recursion may not be (`H0703`).

The rewriting is exact where the subsumption only removes rows at the end.
Soufflé applies it while the recursion runs, so a rule that could only fire
from a row before it was subsumed, and not from the row that replaced it,
would behave otherwise. The fixture's `chain` is not of that kind: each row
is extended once, to the row that subsumes it.
