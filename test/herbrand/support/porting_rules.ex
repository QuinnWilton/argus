defmodule Herbrand.Test.PortingRules do
  @moduledoc """
  The rules of `test/herbrand/fixtures/porting/porting.dl`, spelled in
  Herbrand so that each relation keeps the rows Soufflé answers: the
  right-hand column of `docs/herbrand/porting-from-souffle.md`, as a
  program.

  A relation named `..._as_written` is the Soufflé text carried over
  word for word where that means something else here, kept beside the
  spelling that keeps the meaning so that a test can hold the two
  apart.
  """

  use Herbrand.Rules

  relation e(k: symbol, v: number), mode: :mutable
  input e
  relation t(s: symbol), mode: :mutable
  input t
  relation a(s: symbol), mode: :mutable
  input a
  relation p(x: number, y: number), mode: :mutable
  input p
  relation tag(s: symbol), mode: :mutable
  input tag

  # A count and a sum range over the bindings of the variables their
  # body names, so every column is named.
  relation count_rows(k: symbol, n: number)
  output count_rows

  rule count_rows(k, n) do
    e(k, _)
    n = count(e(k, v))
  end

  relation count_rows_as_written(k: symbol, n: number)
  output count_rows_as_written

  rule count_rows_as_written(k, n) do
    e(k, _)
    n = count(e(k, _))
  end

  relation sum_rows(n: number)
  output sum_rows
  rule sum_rows(n), do: n = sum(v, over: e(k, v))

  relation sum_rows_as_written(n: number)
  output sum_rows_as_written
  rule sum_rows_as_written(n), do: n = sum(v, over: e(_, v))

  relation one_row(k: symbol)
  output one_row

  rule one_row(k) do
    e(k, _)
    1 = count(e(k, v))
  end

  # `strlen` and `substr` count characters here: the same rows on ASCII
  # text, and no spelling counts bytes.
  relation length(s: symbol, n: number)
  output length

  rule length(s, n) do
    t(s)
    n = strlen(s)
  end

  relation slice(s: symbol, u: symbol)
  output slice

  rule slice(s, u) do
    t(s)
    strlen(s) >= 2
    u = substr(s, 1, 2)
  end

  # A slice from past the end has no value here, so the empty string
  # Soufflé gives is said.
  relation past(s: symbol, u: symbol)
  output past

  rule past(s, u) do
    a(s)
    (strlen(s) >= 2 and (u = substr(s, 2, 3))) or (strlen(s) < 2 and (u = ""))
  end

  relation past_as_written(s: symbol, u: symbol)
  output past_as_written

  rule past_as_written(s, u) do
    a(s)
    u = substr(s, 2, 3)
  end

  relation quotient(x: number, y: number, q: number, r: number)
  output quotient

  rule quotient(x: x, y: y, q: x / y, r: rem(x, y)) do
    p(x, y)
    y != 0
  end

  relation guarded(x: number, y: number, q: number)
  output guarded
  rule guarded(x, y, x / max(y, 1)), do: p(x, y)

  relation bits(
             x: number,
             y: number,
             both: number,
             either: number,
             flipped: number,
             shifted: number
           )

  output bits

  rule bits(
         x: x,
         y: y,
         both: band(x, y),
         either: bor(x, y),
         flipped: bnot(x),
         shifted: bshl(x, 2)
       ) do
    p(x, y)
  end

  # Soufflé's `number` is 64 bits where this was run, and Herbrand's is
  # 32: a column that needs the width says `int64`.
  relation wide(v: int64)
  output wide

  rule wide(bshl(1, w)) do
    p(x, _)
    x = 12
    w = as(40, int64)
  end

  relation wide_as_written(v: number)
  output wide_as_written

  rule wide_as_written(bshl(1, x + 28)) do
    p(x, _)
    x = 12
  end

  relation parsed(s: symbol, n: number)
  output parsed

  rule parsed(s, to_number(s)) do
    a(s)
    match("-?[0-9]+", s)
  end

  relation joined(s: symbol, u: symbol)
  output joined
  rule joined(s, s <> "/" <> to_string(strlen(s)) <> "!"), do: a(s)

  relation ordered(s: symbol, u: symbol)
  output ordered

  rule ordered(s, u) do
    t(s)
    t(u)
    s < u
  end

  relation clamp(x: number, y: number, lo: number, hi: number)
  output clamp
  rule clamp(x: x, y: y, lo: min(x, y), hi: max(x, y, 3)), do: p(x, y)

  relation upto(x: number, v: number)
  output upto

  rule upto(x, v) do
    p(x, _)
    x >= 0
    x < 8
    v = range(0, x)
  end

  relation down(v: number)
  output down
  rule down(v), do: v = range(3, -2)

  # A range is bound to a variable before it is computed with.
  relation powers(v: number)
  output powers
  rule powers(bshl(1, n)), do: n = range(1, 4)

  # Soufflé's `to_number` of a float is `ftoi`.
  relation halves(x: number, h: number)
  output halves
  rule halves(x, ftoi(to_float(x) / 2.0)), do: p(x, _)

  relation tenfold(s: symbol, n: number)
  output tenfold

  rule tenfold(s, ftoi(to_float(s) * 10.0)) do
    a(s)
    match("-?[0-9]+", s)
  end

  relation big(v: number), inline: true
  rule big(v), do: v > 4

  relation heavy(k: symbol), inline: true

  rule heavy(k) do
    e(k, v)
    big(v)
  end

  relation heavy_keys(k: symbol)
  output heavy_keys

  rule heavy_keys(k) do
    e(k, _)
    heavy(k)
  end

  relation holds(k: symbol, v: number), inline: true
  rule holds(k, v), do: e(k, v)

  relation light(k: symbol)
  output light

  rule light(k) do
    e(k, _)
    not holds(k, 9)
  end

  # Subsumption: the relation without it, and then the rows of each key
  # that no row of the key has a later `last` than.
  relation next(k: symbol, v: number, w: number)

  rule next(k, v, w) do
    e(k, v)
    e(k, w)
    w > v
    w = min(u, over: e(k, u) and u > v)
  end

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
  output chain

  rule chain(k, last, text) do
    chain_upto(k, last, text)
    last = max(l, over: chain_upto(k, l, _))
  end

  # The same by a lattice column and a witness, which keep one row for
  # each key: the same rows only where a key's greatest `last` has one.
  relation chain_by_lattice(k: symbol, last: max(number), text: witness(symbol))
  output chain_by_lattice
  rule chain_by_lattice(k, last, text), do: chain_upto(k, last, text)

  relation best_upto(k: symbol, v: number, s: symbol)

  rule best_upto(k, v, s) do
    e(k, v)
    tag(s)
  end

  relation best(k: symbol, v: number, s: symbol)
  output best

  rule best(k, v, s) do
    best_upto(k, v, s)
    v = max(w, over: best_upto(k, w, _))
  end

  relation best_by_lattice(k: symbol, v: max(number), s: witness(symbol))
  output best_by_lattice
  rule best_by_lattice(k, v, s), do: best_upto(k, v, s)

  # A rule that only tests: a rule derives a row for each match of its
  # positive atoms (`H032`), so it reads a relation of one row.
  relation unit(u: number)
  fact unit(0)

  relation lonely(s: symbol)
  output lonely

  rule lonely("no z") do
    unit(0)
    not e("z", _)
  end

  rule lonely("no a") do
    unit(0)
    not e("a", _)
  end

  # An atom that only tests takes variables a positive atom binds
  # (`H035`): the computed value is a column of a relation of its own,
  # which holds the rest of the rule's body.
  relation gap_before(k: symbol, v: number, w: number)
  rule gap_before(k, v, v + 1), do: e(k, v)

  relation gap(k: symbol, v: number)
  output gap

  rule gap(k, v) do
    gap_before(k, v, w)
    not e(k, w)
  end

  relation gap_named(k: symbol, v: number)
  output gap_named

  rule gap_named(k, v) do
    gap_before(k, v, w)
    not e(k, w)
  end

  relation steps_before(k: symbol, v: number, w: number)
  rule steps_before(k, v, v + 1), do: e(k, v)

  relation steps(k: symbol, v: number, n: number)
  output steps

  rule steps(k, v, n) do
    steps_before(k, v, w)
    n = count(e(k, w))
  end
end
