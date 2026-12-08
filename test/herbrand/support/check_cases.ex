defmodule Herbrand.Test.CheckCases do
  @moduledoc """
  The table `Herbrand.Check` is held to case by case: a small program,
  the statements a case adds to it, and the codes of what the check
  finds. `Herbrand.CheckTest` holds the check to it, and where there is
  a FlowLog engine its tool is asked of every case too: it accepts
  exactly those the check finds no error of FlowLog's in.
  """

  @typedoc """
  What the case shows, its error codes, its warning codes other than
  `H0311`, and the statements it adds, as FlowLog text.
  """
  @type kase :: {String.t(), [String.t()], [String.t()], String.t()}

  # Every case adds to this program: inputs of numbers and of strings,
  # one with an `int64` column, and an output of each.
  @base """
  .decl e(x: number, y: number) mutable
  .input e
  .decl s(a: symbol, b: symbol) mutable
  .input s
  .decl w(a: symbol, n: int64) mutable
  .input w
  .decl out(x: number, y: number)
  .output out
  .decl outs(a: symbol)
  .output outs
  .decl outw(a: symbol, n: int64)
  .output outw
  out(x, y) :- e(x, y).
  outs(a) :- s(a, _).
  outw(a, n) :- w(a, n).
  """

  # What the case shows, its error codes, its warning codes other than
  # H0311, and the statements it adds.
  @cases [
    {"base", ~w[], ~w[],
     ~S"""
     """},
    {"type after use in type", ~w[H0303], ~w[],
     ~S"""
     .type A = (x: B)
     .type B = (y: symbol)
     """},
    {"type before use", ~w[], ~w[],
     ~S"""
     .type B = (y: symbol)
     .type A = (x: B)
     """},
    {"decl uses later type", ~w[], ~w[],
     ~S"""
     .decl t(p: P)
     .type P = (a: symbol, b: number)
     t((a, 1)) :- s(a, _).
     .decl ot(a: symbol)
     .output ot
     ot(a) :- t(p), p = (a, _).
     """},
    {"recursive type", ~w[H0304], ~w[],
     ~S"""
     .type A = (x: A)
     """},
    {"dup type", ~w[H0302], ~w[],
     ~S"""
     .type A = (x: symbol)
     .type A = (x: symbol)
     """},
    {"nominal tuples join", ~w[H0401], ~w[],
     ~S"""
     .type P = (a: symbol, b: symbol)
     .type Q = (a: symbol, b: symbol)
     .decl tp(p: P)
     .decl tq(q: Q)
     tp((a, b)) :- s(a, b).
     tq((a, b)) :- s(a, b).
     outs(a) :- tp(p), tq(p), p = (a, _).
     """},
    {"nominal tuples head", ~w[H0414], ~w[],
     ~S"""
     .type P = (a: symbol, b: symbol)
     .type Q = (a: symbol, b: symbol)
     .decl tp(p: P)
     .decl tq(q: Q)
     tp((a, b)) :- s(a, b).
     tq(p) :- tp(p).
     outs(a) :- tq(p), p = (a, _).
     """},
    {"nominal tuples compare", ~w[H0404], ~w[],
     ~S"""
     .type P = (a: symbol, b: symbol)
     .type Q = (a: symbol, b: symbol)
     .decl tp(p: P)
     .decl tq(q: Q)
     tp((a, b)) :- s(a, b).
     tq((a, b)) :- s(a, b).
     outs(a) :- tp(p), tq(q), p = q, p = (a, _).
     """},
    {"count into int64 head", ~w[], ~w[],
     ~S"""
     outw(a, n) :- s(a, _), n = count : s(a, _).
     """},
    {"count into number head", ~w[], ~w[],
     ~S"""
     out(x, n) :- e(x, _), n = count : e(x, _).
     """},
    {"count int64 then compare number", ~w[], ~w[],
     ~S"""
     outw(a, n) :- s(a, _), e(m, _), n = count : s(a, _), n > m.
     """},
    {"count number head then compare int64", ~w[], ~w[],
     ~S"""
     out(x, n) :- e(x, _), w(_, m), n = count : e(x, _), n > m.
     """},
    {"count = 1", ~w[], ~w[],
     ~S"""
     outs(a) :- s(a, _), count : s(a, _) = 1.
     """},
    {"count in recursion", ~w[H0702], ~w[],
     ~S"""
     .decl r(x: number, n: number)
     r(x, n) :- e(x, _), n = count : r(x, _).
     out(x, n) :- r(x, n).
     """},
    {"lattice recursion ok", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     d(y, n + 1) :- d(x, n), e(x, y).
     out(x, n) :- d(x, n).
     """},
    {"names: an output named with a Rust keyword", ~w[H1302], ~w[],
     ~S"""
     .decl loop(x: number)
     .output loop
     loop(x) :- e(x, _).
     """},
    {"names: an output named with a Rust keyword in capitals", ~w[H1302], ~w[],
     ~S"""
     .decl Yield(x: number)
     .output Yield
     Yield(x) :- e(x, _).
     """},
    {"names: a Rust keyword that is no output", ~w[], ~w[],
     ~S"""
     .decl loop(x: number)
     loop(x) :- e(x, _).
     out(x, x) :- loop(x).
     """},
    {"names: a Rust keyword on an output nothing derives", ~w[], ~w[],
     ~S"""
     .decl loop(x: number)
     .output loop
     """},
    {"names: Rust keywords for a variable, a column and a type", ~w[], ~w[],
     ~S"""
     .type match <: number
     .decl t(type: number, self: match)
     .output t
     t(loop, as(loop, match)) :- e(loop, _).
     """},
    {"names: an output of an instance named with a Rust keyword", ~w[], ~w[],
     ~S"""
     .comp C {
       .decl loop(x: number)
     }
     .init use = C
     use.loop(x) :- e(x, _).
     .output use.loop
     """},
    {"names: an input whose type would be Self", ~w[H1302], ~w[],
     ~S"""
     .decl self_(x: number) mutable
     .input self_
     out(x, x) :- self_(x).
     """},
    {"names: an input whose type would be Self, unread", ~w[], ~w[],
     ~S"""
     .decl self_(x: number) mutable
     .input self_
     """},
    {"names: facts of a relation whose type would be Self", ~w[H1302], ~w[],
     ~S"""
     .decl self(x: number)
     self(1).
     out(x, x) :- self(x).
     """},
    {"names: a derived relation named self", ~w[], ~w[],
     ~S"""
     .decl self(x: number)
     self(x) :- e(x, _).
     out(x, x) :- self(x).
     """},
    {"names: an input named type", ~w[], ~w[],
     ~S"""
     .decl type(x: number) mutable
     .input type
     out(x, x) :- type(x).
     """},
    {"names: two inputs of one Rust type", ~w[H1303], ~w[],
     ~S"""
     .decl a_b(x: number) mutable
     .input a_b
     .decl a__b(x: number) mutable
     .input a__b
     out(x, x) :- a_b(x), a__b(x).
     """},
    {"names: two inputs of one Rust type, one unread", ~w[], ~w[],
     ~S"""
     .decl a_b(x: number) mutable
     .input a_b
     .decl a__b(x: number) mutable
     .input a__b
     out(x, x) :- a_b(x).
     """},
    {"names: an input and an output of one Rust type", ~w[H1303], ~w[],
     ~S"""
     .decl a_b(x: number) mutable
     .input a_b
     .decl a__b(x: number)
     .output a__b
     a__b(x) :- a_b(x).
     """},
    {"names: two outputs of one Rust type, by a digit", ~w[H1303], ~w[],
     ~S"""
     .decl x1(x: number)
     .output x1
     x1(x) :- e(x, _).
     .decl x_1(x: number)
     .output x_1
     x_1(x) :- e(x, _).
     """},
    {"names: facts of two relations of one Rust type", ~w[H1303], ~w[],
     ~S"""
     .decl a_b(x: number)
     a_b(1).
     .decl a__b(x: number)
     a__b(2).
     out(x, x) :- a_b(x), a__b(x).
     """},
    {"names: a rule that folds to a fact counts as one", ~w[H1303], ~w[],
     ~S"""
     .decl a_b(x: number)
     a_b(1) :- 1 = 1.
     .decl a__b(x: number)
     a__b(2).
     out(x, x) :- a_b(x), a__b(x).
     """},
    {"names: two derived relations that would share a Rust type", ~w[], ~w[],
     ~S"""
     .decl a_b(x: number)
     a_b(x) :- e(x, _).
     .decl a__b(x: number)
     a__b(x) :- e(_, x).
     out(x, x) :- a_b(x), a__b(x).
     """},
    {"lattice read: not read at all", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, 7) :- d(x, _), e(x, y).
     """},
    {"lattice read: a min tested from above", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + 1) :- d(x, n), e(x, y), n < 5.
     """},
    {"lattice read: a min tested from above, written the other way", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + 1) :- d(x, n), e(x, y), 5 >= n.
     """},
    {"lattice read: a min tested against a plain value", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(x, n), e(x, y), n + 1 <= y - 2.
     """},
    {"lattice read: a max tested from below", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: max<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(x, n), e(x, y), n > 5, y <= n * 2.
     """},
    {"lattice read: a min flows through sums and positive products", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + y) :- d(x, n), e(x, y).
     d(y, 2 * n) :- d(x, n), e(x, y).
     d(y, n * 3 - x) :- d(x, n), e(x, y).
     """},
    {"lattice read: a min bound by an equality flows as its value", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, m) :- d(x, n), e(x, y), m = n + 1, m < 9.
     """},
    {"lattice read: two mins flow into one", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + m) :- d(x, n), d(y, m), e(x, y).
     """},
    {"lattice read: a max flows upward", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: max<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + 1) :- d(x, n), e(x, y).
     """},
    {"lattice read: a min negated flows into a max and back", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     .decl h(x: number, n: max<number>)
     h(x, 0 - n) :- d(x, n).
     h(x, n * -1) :- d(x, n).
     d(x, y - n) :- h(x, n), e(x, y).
     """},
    {"lattice read: a min cast flows as itself", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     .type Depth <: number
     .decl t(x: number, n: min<Depth>)
     t(x, as(n, Depth)) :- d(x, n).
     d(x, as(n, number)) :- t(x, n).
     """},
    {"lattice read: a plain relation of the recursion behind a test that holds", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     .decl near(x: number)
     near(x) :- d(x, n), n < 3.
     d(y, n + 1) :- d(x, n), e(x, y), near(x).
     """},
    {"lattice read: any read after the recursion", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     .decl p(x: number, n: number)
     p(x, n) :- d(x, n), n = 3, e(n, _), !e(x, n).
     d(y, n + 1) :- d(x, n), e(x, y).
     out(x, n * n) :- p(x, n).
     """},
    {"lattice read: any read of a rule no output depends on", ~w[], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     .decl dead(x: number, n: min<number>)
     dead(x, 0) :- e(x, _).
     dead(n, 0) :- dead(_, n).
     """},
    {"lattice read: one exact value", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, 1) :- d(x, 0), e(x, y).
     """},
    {"lattice read: joined to another atom", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(_, n), e(n, y).
     """},
    {"lattice read: twice in its own atom", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(n, n), e(n, y).
     """},
    {"lattice read: two reads of one value", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(x, n), d(y, n), e(x, y).
     """},
    {"lattice read: in a negated atom", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(x, n), e(x, y), !e(n, n).
     """},
    {"lattice read: in a count", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(x, n), e(x, y), count : e(n, _) = 1.
     """},
    {"lattice read: into a key column", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(n, 0) :- d(_, n).
     """},
    {"lattice read: into a plain relation of the recursion", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     .decl seen(x: number, n: number)
     seen(x, n) :- d(x, n).
     d(x, n) :- seen(x, n).
     """},
    {"lattice read: a min into a max", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     .decl h(x: number, n: max<number>)
     h(x, n) :- d(x, n).
     d(x, 0) :- h(x, _).
     """},
    {"lattice read: a min negated into a min", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, 0 - n) :- d(x, n), e(x, y).
     """},
    {"lattice read: a min times a negative", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n * -2) :- d(x, n), e(x, y).
     """},
    {"lattice read: a min squared", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n * n) :- d(x, n), e(x, y).
     """},
    {"lattice read: a min divided", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n / 2) :- d(x, n), e(x, y).
     """},
    {"lattice read: a min tested from below", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + 1) :- d(x, n), e(x, y), n > 5.
     """},
    {"lattice read: a max tested from above", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: max<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + 1) :- d(x, n), e(x, y), n < 5.
     """},
    {"lattice read: tested for equality", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + 1) :- d(x, n), e(x, y), n = 5.
     """},
    {"lattice read: tested for inequality", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + 1) :- d(x, n), e(x, y), n != y.
     """},
    {"lattice read: two mins compared", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(x, n), d(y, m), e(x, y), n < m.
     """},
    {"lattice read: a min bound by an equality and joined", ~w[H0703], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(_, n), m = n, e(m, y).
     """},
    {"lattice read: a least string matched", ~w[H0703], ~w[],
     ~S"""
     .decl c(a: symbol, b: min<symbol>)
     c(a, b) :- s(a, b).
     c(b, t) :- c(a, t), s(a, b), match("a.*", t).
     outs(t) :- c(_, t).
     """},
    {"lattice read: a least string held", ~w[H0703], ~w[],
     ~S"""
     .decl c(a: symbol, b: min<symbol>)
     c(a, b) :- s(a, b).
     c(b, t) :- c(a, t), s(a, b), !contains(a, t).
     outs(t) :- c(_, t).
     """},
    {"lattice read: a least string extended", ~w[H0703], ~w[],
     ~S"""
     .decl c(a: symbol, b: min<symbol>)
     c(a, b) :- s(a, b).
     c(b, cat(t, "x")) :- c(a, t), s(a, b).
     outs(t) :- c(_, t).
     """},
    {"int too wide for number", ~w[H0403], ~w[],
     ~S"""
     out(x, 3000000000) :- e(x, _).
     """},
    {"int ok for int64", ~w[], ~w[],
     ~S"""
     outw(a, 3000000000) :- s(a, _).
     """},
    {"int too wide atom", ~w[H0403], ~w[],
     ~S"""
     out(x, y) :- e(x, y), e(3000000000, y).
     """},
    {"int too wide compare", ~w[H0403], ~w[],
     ~S"""
     out(x, y) :- e(x, y), x < 3000000000.
     """},
    {"int64 compare wide ok", ~w[], ~w[],
     ~S"""
     outw(a, n) :- w(a, n), n < 3000000000.
     """},
    {"int too wide fact", ~w[H0403], ~w[],
     ~S"""
     .decl f(x: number)
     f(3000000000).
     out(x, x) :- f(x).
     """},
    {"negative int", ~w[], ~w[],
     ~S"""
     out(x, -5) :- e(x, _).
     """},
    {"string for number head", ~w[H0402], ~w[],
     ~S"""
     out(x, "a") :- e(x, _).
     """},
    {"number var into int64 head", ~w[], ~w[],
     ~S"""
     outw(a, n) :- s(a, _), e(n, _).
     """},
    {"int64 var into number head", ~w[H0414], ~w[],
     ~S"""
     out(x, n) :- e(x, _), w(_, n).
     """},
    {"int64 narrowed into number head", ~w[], ~w[],
     ~S"""
     out(x, to_int32(n)) :- e(x, _), w(_, n).
     """},
    {"int64 arithmetic into number head", ~w[H0414], ~w[],
     ~S"""
     out(x, n + 1) :- e(x, _), w(_, n).
     """},
    {"number + int64", ~w[], ~w[],
     ~S"""
     outw(a, n + m) :- w(a, n), e(m, _).
     """},
    {"number * number * int64, each operator at its own width", ~w[], ~w[],
     ~S"""
     outw(a, 1000 * m * n) :- w(a, n), e(m, _).
     """},
    {"number + int64 into number head", ~w[H0414], ~w[],
     ~S"""
     out(m, n + m) :- w(_, n), e(m, _).
     """},
    {"int64 + uint64", ~w[H0407], ~w[],
     ~S"""
     .decl u(a: symbol, n: uint64) mutable
     .input u
     outw(a, n + m) :- w(a, n), u(a, m).
     """},
    {"int64 + uint64 converted", ~w[], ~w[],
     ~S"""
     .decl u(a: symbol, n: uint64) mutable
     .input u
     outw(a, n + to_int64(m)) :- w(a, n), u(a, m).
     """},
    {"int64 vs uint64 compare", ~w[H0404], ~w[],
     ~S"""
     .decl u(a: symbol, n: uint64) mutable
     .input u
     outs(a) :- w(a, n), u(a, m), n < m.
     """},
    {"number joined with int64 in two atoms", ~w[H0401], ~w[],
     ~S"""
     outs(a) :- w(a, n), e(n, _).
     """},
    {"number and int64 of two atoms compared", ~w[], ~w[],
     ~S"""
     outs(a) :- w(a, n), e(m, _), n = m.
     """},
    {"min of number and int64", ~w[], ~w[],
     ~S"""
     outw(a, min(n, m, 7)) :- w(a, n), e(m, _).
     """},
    {"number widened by a cast", ~w[], ~w[],
     ~S"""
     outw(a, as(m, int64) * 1000) :- s(a, _), e(m, _).
     """},
    {"int64 narrowed by a cast", ~w[H0504], ~w[],
     ~S"""
     out(m, as(n, number)) :- w(_, n), e(m, _).
     """},
    {"int64 as a function's number argument", ~w[H0411], ~w[],
     ~S"""
     outs(substr(a, 0, n)) :- w(a, n).
     """},
    {"a constant beside the narrower operand is of its width", ~w[H0403], ~w[],
     ~S"""
     outw(a, m + 3000000000) :- s(a, _), e(m, _).
     """},
    {"integer conversion of a float", ~w[H0411], ~w[],
     ~S"""
     .decl fl(a: symbol, x: f64) mutable
     .input fl
     outw(a, to_int64(x)) :- fl(a, x).
     """},
    {"assign literal then two widths", ~w[], ~w[],
     ~S"""
     outw(a, n) :- s(a, _), n = 1, e(n2, _), n2 > n.
     """},
    {"assign expr int", ~w[], ~w[],
     ~S"""
     out(x, t) :- e(x, y), t = y + 1.
     """},
    {"assign in neg atom computed", ~w[H0610], ~w[],
     ~S"""
     out(x, y) :- e(x, y), t = y + 1, !e(t, x).
     """},
    {"assign in neg atom var", ~w[], ~w[],
     ~S"""
     out(x, y) :- e(x, y), t = y, !e(t, x).
     """},
    {"assign const in neg atom", ~w[], ~w[],
     ~S"""
     out(x, y) :- e(x, y), t = 3, !e(t, x).
     """},
    {"unbound head", ~w[H0601], ~w[H0613],
     ~S"""
     out(x, z) :- e(x, _).
     """},
    {"unbound head dead rule", ~w[], ~w[H0601 H0613],
     ~S"""
     .decl dead(x: number, y: number)
     dead(x, z) :- e(x, _).
     """},
    {"neg cycle dead", ~w[], ~w[],
     ~S"""
     .decl dead(x: number)
     dead(x) :- e(x, _), !dead(x).
     """},
    {"type error dead rule", ~w[H0414], ~w[],
     ~S"""
     .decl dead(x: number)
     dead(a) :- s(a, _).
     """},
    {"unbound in neg", ~w[H0602], ~w[H0613],
     ~S"""
     out(x, y) :- e(x, y), !e(z, x).
     """},
    {"unbound in compare", ~w[H0602], ~w[H0613],
     ~S"""
     out(x, y) :- e(x, y), z > 1.
     """},
    {"no positive atom", ~w[H0603], ~w[],
     ~S"""
     out(1, 2) :- !e(1, 2).
     """},
    {"only assignment", ~w[], ~w[],
     ~S"""
     out(x, y) :- x = 1, y = 2.
     """},
    {"only assignment string fn", ~w[H0603], ~w[],
     ~S"""
     outs(a) :- a = cat("a", "b").
     """},
    {"only assignment arith", ~w[], ~w[],
     ~S"""
     out(x, y) :- x = 1 + 2, y = 2.
     """},
    {"const false kills unbound", ~w[H0614], ~w[H0613],
     ~S"""
     out(x, z) :- e(x, _), 1 = 2.
     """},
    {"const true", ~w[], ~w[],
     ~S"""
     out(x, y) :- e(x, y), 1 = 1.
     """},
    {"const string ne", ~w[H0614], ~w[H0613],
     ~S"""
     out(x, z) :- e(x, _), "a" = "b".
     """},
    {"symbol order", ~w[], ~w[],
     ~S"""
     outs(a) :- s(a, b), a < b.
     """},
    {"symbol arithmetic", ~w[H0408], ~w[],
     ~S"""
     outs(a + b) :- s(a, b).
     """},
    {"cat number", ~w[H0411], ~w[],
     ~S"""
     outs(cat(a, n)) :- s(a, _), e(n, _).
     """},
    {"cat to_string", ~w[], ~w[],
     ~S"""
     outs(cat(a, to_string(n))) :- s(a, _), e(n, _).
     """},
    {"to_string of string", ~w[H0411], ~w[],
     ~S"""
     outs(to_string(a)) :- s(a, _).
     """},
    {"strlen", ~w[], ~w[],
     ~S"""
     out(x, strlen(a)) :- e(x, _), s(a, _).
     """},
    {"strlen into int64", ~w[], ~w[],
     ~S"""
     outw(a, strlen(a)) :- s(a, _).
     """},
    {"match", ~w[], ~w[],
     ~S"""
     outs(a) :- s(a, _), match("x.*", a).
     """},
    {"match number", ~w[H0406], ~w[],
     ~S"""
     out(x, y) :- e(x, y), match("x.*", x).
     """},
    {"not contains", ~w[], ~w[],
     ~S"""
     outs(a) :- s(a, b), !contains(a, b).
     """},
    {"unknown function", ~w[H0412], ~w[],
     ~S"""
     outs(foo(a)) :- s(a, _).
     """},
    {"cat arity", ~w[H0410], ~w[],
     ~S"""
     outs(cat(a)) :- s(a, _).
     """},
    {"tuple fact", ~w[H0308], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t(("a", 1)).
     output_t(a) :- t(p), p = (a, _).
     .decl output_t(a: symbol)
     .output output_t
     """},
    {"tuple destructure too wide", ~w[H0413], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t((a, 1)) :- s(a, _).
     outs(a) :- t(p), p = (a, _, _).
     """},
    {"destructure non tuple", ~w[H0413], ~w[],
     ~S"""
     outs(a) :- s(a, b), b = (a, _).
     """},
    {"tuple head wrong width", ~w[H0413], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t((a, 1, 2)) :- s(a, _).
     outs(a) :- t(p), p = (a, _).
     """},
    {"tuple head wrong field", ~w[H0413], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t((a, a)) :- s(a, _).
     outs(a) :- t(p), p = (a, _).
     """},
    {"tuple compare", ~w[], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t((a, 1)) :- s(a, _).
     outs(a) :- t(p), t(q), p != q, p = (a, _).
     """},
    {"tuple order", ~w[H0405], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t((a, 1)) :- s(a, _).
     outs(a) :- t(p), t(q), p < q, p = (a, _).
     """},
    {"tuple wildcard ne", ~w[H0604], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t((a, 1)) :- s(a, _).
     outs(a) :- t(p), p != (_, _), p = (a, _).
     """},
    {"tuple build in body", ~w[], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t(p) :- s(a, _), p = (a, 1).
     outs(a) :- t(p), p = (a, _).
     """},
    {"tuple build int too wide", ~w[H0403], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t((a, 3000000000)) :- s(a, _).
     outs(a) :- t(p), p = (a, _).
     """},
    {"tuple tuple eq", ~w[], ~w[],
     ~S"""
     out(x, y) :- e(x, y), (a, b) = (x, y), a < b.
     """},
    {"input static", ~w[H1202], ~w[],
     ~S"""
     .decl i2(x: number) static
     .input i2
     out(x, x) :- i2(x).
     """},
    {"input no mode", ~w[H1202], ~w[],
     ~S"""
     .decl i2(x: number)
     .input i2
     out(x, x) :- i2(x).
     """},
    {"input no mode unused", ~w[], ~w[],
     ~S"""
     .decl i2(x: number)
     .input i2
     """},
    {"mutable derived", ~w[H1201], ~w[],
     ~S"""
     .decl m2(x: number) mutable
     m2(x) :- e(x, _).
     out(x, x) :- m2(x).
     """},
    {"mutable derived dead", ~w[], ~w[],
     ~S"""
     .decl m2(x: number) mutable
     m2(x) :- e(x, _).
     """},
    {"mutable orphan", ~w[], ~w[],
     ~S"""
     .decl m2(x: number) mutable
     out(x, x) :- m2(x).
     """},
    {"mutable with facts", ~w[], ~w[],
     ~S"""
     .decl m2(x: number) mutable
     m2(1).
     out(x, x) :- m2(x).
     """},
    {"dup decl", ~w[H0301], ~w[],
     ~S"""
     .decl e(x: number)
     """},
    {"dup decl case", ~w[H0301], ~w[],
     ~S"""
     .decl E(x: number)
     """},
    {"dup output", ~w[H0305], ~w[],
     ~S"""
     .output out
     """},
    {"dup input", ~w[H0305], ~w[],
     ~S"""
     .input e
     """},
    {"two lattice", ~w[H0306], ~w[],
     ~S"""
     .decl l2(a: min<number>, b: max<number>)
     """},
    {"lattice symbol", ~w[], ~w[],
     ~S"""
     .decl l2(a: symbol, b: min<symbol>)
     """},
    {"lattice tuple", ~w[H0307], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl l2(a: symbol, b: min<P>)
     """},
    {"output unknown", ~w[H0101], ~w[],
     ~S"""
     .output nowhere
     """},
    {"limit unknown", ~w[H0101], ~w[],
     ~S"""
     .limitsize nowhere(n=5)
     """},
    {"output tuple col", ~w[H1208], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t((a, 1)) :- s(a, _).
     .output t
     """},
    {"output underived", ~w[], ~w[],
     ~S"""
     .decl u(x: number)
     .output u
     """},
    {"same output file", ~w[H1206], ~w[],
     ~S"""
     .decl o2(a: symbol)
     .output o2(filename="outs.csv")
     o2(a) :- s(a, _).
     """},
    {"input tuple", ~w[H1203], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P) mutable
     .input t
     """},
    {"rule derives input", ~w[], ~w[H0310],
     ~S"""
     e(x, y) :- out(y, x).
     """},
    {"arity fact", ~w[H0103], ~w[],
     ~S"""
     .decl f(x: number)
     f(1, 2).
     """},
    {"fact string for number", ~w[H0402], ~w[],
     ~S"""
     .decl f(x: number)
     f("a").
     """},
    {"bool col output", ~w[H1208], ~w[],
     ~S"""
     .decl ob(a: symbol, b: bool)
     .output ob
     ob(a, True) :- s(a, _).
     """},
    {"neg var type mismatch", ~w[H0401], ~w[],
     ~S"""
     out(x, y) :- e(x, y), !s(x, _).
     """},
    {"neg const type mismatch", ~w[H0402], ~w[],
     ~S"""
     out(x, y) :- e(x, y), !s(1, _).
     """},
    {"agg shared var bound inside only", ~w[], ~w[],
     ~S"""
     outw(a, n) :- w(_, _), a = "k", n = count : s(a2, a2).
     """},
    {"count unbound shared", ~w[H0607], ~w[],
     ~S"""
     out(x, n) :- n = count : e(x, _).
     """},
    {"neg in aggregate component self", ~w[], ~w[],
     ~S"""
     .decl r(x: number)
     r(x) :- e(x, _).
     r(x) :- r(x), !e(x, x).
     out(x, x) :- r(x).
     """},
    {"two rule neg cycle", ~w[H0701], ~w[],
     ~S"""
     .decl a1(x: number)
     .decl b1(x: number)
     a1(x) :- e(x, _), !b1(x).
     b1(x) :- a1(x).
     out(x, x) :- a1(x).
     """},
    {"comp instance", ~w[], ~w[],
     ~S"""
     .comp C {
     .decl r(x: number)
     r(x) :- e(x, _).
     }
     .init c = C
     out(x, x) :- c.r(x).
     """},
    {"comp type error", ~w[H0414], ~w[],
     ~S"""
     .comp C {
     .decl r(x: number)
     r(a) :- s(a, _).
     }
     .init c = C
     out(x, x) :- c.r(x).
     """},
    {"comp unused type error", ~w[], ~w[],
     ~S"""
     .comp C {
     .decl r(x: number)
     r(a) :- s(a, _).
     }
     """},
    {"comp unknown", ~w[H0201], ~w[],
     ~S"""
     .init c = Nope
     """},
    {"disjunction unbound alt", ~w[H0601], ~w[],
     ~S"""
     out(x, y) :- e(x, _), (e(y, _) ; s(_, _)).
     """},
    {"disjunction ok", ~w[], ~w[],
     ~S"""
     out(x, y) :- e(x, _), (e(y, _) ; e(_, y)).
     """},
    {"ne literal kinds", ~w[H0404], ~w[],
     ~S"""
     out(x, y) :- e(x, y), x != "a".
     """},
    {"eq int64 literal", ~w[], ~w[],
     ~S"""
     outw(a, n) :- w(a, n), n = 5.
     """},
    {"int64 vs number compare", ~w[], ~w[],
     ~S"""
     outw(a, n) :- w(a, n), e(m, _), n = m.
     """},
    {"to_string int64", ~w[], ~w[],
     ~S"""
     outs(to_string(n)) :- w(_, n).
     """},
    {"head arithmetic lit too wide", ~w[H0403], ~w[],
     ~S"""
     out(x, y + 3000000000) :- e(x, y).
     """},
    {"var = itself", ~w[H0602], ~w[],
     ~S"""
     out(x, y) :- e(x, y), z = z.
     """},
    {"chain assign", ~w[], ~w[],
     ~S"""
     out(x, b) :- e(x, y), a = y + 1, b = a + 2.
     """},
    {"assign string to number head", ~w[H0402], ~w[],
     ~S"""
     out(x, t) :- e(x, _), t = "a".
     """},
    {"empty relation decl zero cols", ~w[], ~w[],
     ~S"""
     .decl unit()
     unit().
     out(1, 2) :- unit().
     """},
    {"zero col output", ~w[H1207], ~w[],
     ~S"""
     .decl unit()
     unit().
     .output unit
     """},
    {"subtype joins its parent, and the variable is the subtype", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl ofn(f: func_id)
     ofn(f) :- s(f, _), func(f).
     outs(f) :- ofn(f).
     """},
    {"subtype widens into its parent's column", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(f) :- func(f).
     """},
    {"parent into a subtype's column", ~w[H0503], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl ofn(f: func_id)
     ofn(a) :- s(a, _).
     outs(f) :- ofn(f).
     """},
    {"parent into a subtype's column in a dead rule", ~w[H0503], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl ofn(f: func_id)
     ofn(a) :- s(a, _).
     """},
    {"parent cast into a subtype's column", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl ofn(f: func_id)
     ofn(as(a, func_id)) :- s(a, _).
     outs(f) :- ofn(f).
     """},
    {"sibling subtypes join", ~w[H0501], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(x) :- func(x), ins(x, _, _).
     """},
    {"sibling subtypes join in a negated atom", ~w[H0501], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(x) :- func(x), !ins(x, _, _).
     """},
    {"sibling subtypes set equal", ~w[H0502], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(x) :- func(x), y = x, ins(y, _, _).
     """},
    {"sibling subtypes in one head", ~w[H0503], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl oi(i: instr_id)
     oi(f) :- func(f).
     outs(i) :- oi(i).
     """},
    {"sibling subtype cast into a head", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl oi(i: instr_id)
     oi(as(f, instr_id)) :- func(f).
     outs(i) :- oi(i).
     """},
    {"sibling subtypes compared", ~w[H0502], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(f) :- func(f), ins(i, _, _), f = i.
     """},
    {"sibling subtypes ordered", ~w[H0502], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(f) :- func(f), ins(i, _, _), f < i.
     """},
    {"subtype compared with its parent", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(f) :- func(f), s(a, _), f != a.
     """},
    {"sibling compared through a cast", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(f) :- func(f), ins(i, _, _), f = as(i, func_id).
     """},
    {"cast to a sibling compared with the first", ~w[H0502], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(f) :- func(f), ins(i, _, _), i = as(i, func_id).
     """},
    {"string constant in a subtype's column", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(i) :- ins(i, "main/0", _).
     """},
    {"string constant in a subtype's head", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl ofn(f: func_id)
     ofn("main/0") :- s(_, _).
     outs(f) :- ofn(f).
     """},
    {"fact of a subtype's relation", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl ofn(f: func_id)
     ofn("main/0").
     outs(f) :- ofn(f).
     """},
    {"built string into a subtype's column", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl ofn(f: func_id)
     ofn(cat(a, "/0")) :- s(a, _).
     outs(f) :- ofn(f).
     """},
    {"integer constant against a number subtype", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(i) :- ins(i, _, 3).
     """},
    {"string constant against a number subtype", ~w[H0402], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(i) :- ins(i, _, "three").
     """},
    {"number subtype compared with a constant and added to", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     out(l, n) :- ins(_, _, l), l > 2, n = l + 1.
     """},
    {"arithmetic on a subtype has no nominal type", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl ol(l: label)
     ol(l + 1) :- ins(_, _, l).
     out(l, l) :- ol(l).
     """},
    {"number into a number subtype's column", ~w[H0503], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl ol(l: label)
     ol(x) :- e(x, _).
     out(l, l) :- ol(l).
     """},
    {"cast across representations", ~w[H0504], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(f) :- func(f), ins(_, _, l), f = as(l, func_id).
     """},
    {"cast of a constant across representations", ~w[H0504], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(f) :- func(f), f = as(1, func_id).
     """},
    {"cast to an undeclared type", ~w[H0303], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     outs(f) :- func(f), f = as(f, nowhere).
     """},
    {"the least of a subtype keeps it", ~w[H0503], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .type slot <: number
     .decl os(s: slot)
     os(m) :- func(_), m = min l : ins(_, _, l).
     out(s, s) :- os(s).
     """},
    {"the least of a subtype into its own column", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl ol(l: label)
     ol(m) :- func(_), m = min l : ins(_, _, l).
     out(l, l) :- ol(l).
     """},
    {"a count into a number subtype's column", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .decl ol(l: label)
     ol(n) :- func(_), n = count : ins(_, _, _).
     out(l, l) :- ol(l).
     """},
    {"subtype of a subtype widens to both", ~w[], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .type entry_id <: func_id
     .decl en(f: entry_id) mutable
     .input en
     .decl ofn(f: func_id)
     ofn(f) :- en(f).
     outs(f) :- ofn(f), en(f).
     """},
    {"subtype of a subtype against its uncle", ~w[H0501], ~w[],
     ~S"""
     .type func_id <: symbol
     .type instr_id <: symbol
     .type label <: number
     .decl func(f: func_id) mutable
     .input func
     .decl ins(i: instr_id, f: func_id, l: label) mutable
     .input ins
     .type entry_id <: func_id
     .decl en(f: entry_id) mutable
     .input en
     outs(f) :- en(f), ins(f, _, _).
     """}
  ]

  @doc "The program every case adds to, as FlowLog text."
  @spec base() :: String.t()
  def base, do: @base

  @doc "Every case."
  @spec cases() :: [kase()]
  def cases, do: @cases
end
