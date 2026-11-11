defmodule Herbrand.CheckTest do
  @moduledoc """
  `Herbrand.Check` case by case: a small program, the statements added
  to it, and the codes of what the check finds.

  Every case is also given to FlowLog (the `:flowlog` test), which
  accepts exactly those the check finds no error of FlowLog's in
  (`Herbrand.Test.Oracle`): the table is where a question about what
  FlowLog does is answered once and kept.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.Dl.Parser
  alias Herbrand.IR
  alias Herbrand.Test.Oracle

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
  # H051, and the statements it adds.
  @cases [
    {"base", ~w[], ~w[],
     ~S"""
     """},
    {"type after use in type", ~w[H011], ~w[],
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
    {"recursive type", ~w[H011], ~w[],
     ~S"""
     .type A = (x: A)
     """},
    {"dup type", ~w[H011], ~w[],
     ~S"""
     .type A = (x: symbol)
     .type A = (x: symbol)
     """},
    {"nominal tuples join", ~w[H012], ~w[],
     ~S"""
     .type P = (a: symbol, b: symbol)
     .type Q = (a: symbol, b: symbol)
     .decl tp(p: P)
     .decl tq(q: Q)
     tp((a, b)) :- s(a, b).
     tq((a, b)) :- s(a, b).
     outs(a) :- tp(p), tq(p), p = (a, _).
     """},
    {"nominal tuples head", ~w[H019], ~w[],
     ~S"""
     .type P = (a: symbol, b: symbol)
     .type Q = (a: symbol, b: symbol)
     .decl tp(p: P)
     .decl tq(q: Q)
     tp((a, b)) :- s(a, b).
     tq(p) :- tp(p).
     outs(a) :- tq(p), p = (a, _).
     """},
    {"nominal tuples compare", ~w[H015], ~w[],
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
    {"count int64 then compare number", ~w[H015], ~w[],
     ~S"""
     outw(a, n) :- s(a, _), e(m, _), n = count : s(a, _), n > m.
     """},
    {"count compare int64 then number head", ~w[H015], ~w[],
     ~S"""
     out(x, n) :- e(x, _), w(_, m), n = count : e(x, _), n > m.
     """},
    {"count = 1", ~w[], ~w[],
     ~S"""
     outs(a) :- s(a, _), count : s(a, _) = 1.
     """},
    {"count in recursion", ~w[H041], ~w[],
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
    {"names: an output named with a Rust keyword", ~w[H061], ~w[],
     ~S"""
     .decl loop(x: number)
     .output loop
     loop(x) :- e(x, _).
     """},
    {"names: an output named with a Rust keyword in capitals", ~w[H061], ~w[],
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
    {"names: an input whose type would be Self", ~w[H061], ~w[],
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
    {"names: facts of a relation whose type would be Self", ~w[H061], ~w[],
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
    {"names: two inputs of one Rust type", ~w[H061], ~w[],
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
    {"names: an input and an output of one Rust type", ~w[H061], ~w[],
     ~S"""
     .decl a_b(x: number) mutable
     .input a_b
     .decl a__b(x: number)
     .output a__b
     a__b(x) :- a_b(x).
     """},
    {"names: two outputs of one Rust type, by a digit", ~w[H061], ~w[],
     ~S"""
     .decl x1(x: number)
     .output x1
     x1(x) :- e(x, _).
     .decl x_1(x: number)
     .output x_1
     x_1(x) :- e(x, _).
     """},
    {"names: facts of two relations of one Rust type", ~w[H061], ~w[],
     ~S"""
     .decl a_b(x: number)
     a_b(1).
     .decl a__b(x: number)
     a__b(2).
     out(x, x) :- a_b(x), a__b(x).
     """},
    {"names: a rule that folds to a fact counts as one", ~w[H061], ~w[],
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
    {"lattice read: one exact value", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, 1) :- d(x, 0), e(x, y).
     """},
    {"lattice read: joined to another atom", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(_, n), e(n, y).
     """},
    {"lattice read: twice in its own atom", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(n, n), e(n, y).
     """},
    {"lattice read: two reads of one value", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(x, n), d(y, n), e(x, y).
     """},
    {"lattice read: in a negated atom", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(x, n), e(x, y), !e(n, n).
     """},
    {"lattice read: in a count", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(x, n), e(x, y), count : e(n, _) = 1.
     """},
    {"lattice read: into a key column", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(n, 0) :- d(_, n).
     """},
    {"lattice read: into a plain relation of the recursion", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     .decl seen(x: number, n: number)
     seen(x, n) :- d(x, n).
     d(x, n) :- seen(x, n).
     """},
    {"lattice read: a min into a max", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     .decl h(x: number, n: max<number>)
     h(x, n) :- d(x, n).
     d(x, 0) :- h(x, _).
     """},
    {"lattice read: a min negated into a min", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, 0 - n) :- d(x, n), e(x, y).
     """},
    {"lattice read: a min times a negative", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n * -2) :- d(x, n), e(x, y).
     """},
    {"lattice read: a min squared", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n * n) :- d(x, n), e(x, y).
     """},
    {"lattice read: a min divided", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n / 2) :- d(x, n), e(x, y).
     """},
    {"lattice read: a min tested from below", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + 1) :- d(x, n), e(x, y), n > 5.
     """},
    {"lattice read: a max tested from above", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: max<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + 1) :- d(x, n), e(x, y), n < 5.
     """},
    {"lattice read: tested for equality", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + 1) :- d(x, n), e(x, y), n = 5.
     """},
    {"lattice read: tested for inequality", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n + 1) :- d(x, n), e(x, y), n != y.
     """},
    {"lattice read: two mins compared", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(x, n), d(y, m), e(x, y), n < m.
     """},
    {"lattice read: a min bound by an equality and joined", ~w[H042], ~w[],
     ~S"""
     .decl d(x: number, n: min<number>)
     d(x, 0) :- e(x, _).
     out(x, n) :- d(x, n).
     d(y, n) :- d(_, n), m = n, e(m, y).
     """},
    {"lattice read: a least string matched", ~w[H042], ~w[],
     ~S"""
     .decl c(a: symbol, b: min<symbol>)
     c(a, b) :- s(a, b).
     c(b, t) :- c(a, t), s(a, b), match("a.*", t).
     outs(t) :- c(_, t).
     """},
    {"lattice read: a least string held", ~w[H042], ~w[],
     ~S"""
     .decl c(a: symbol, b: min<symbol>)
     c(a, b) :- s(a, b).
     c(b, t) :- c(a, t), s(a, b), !contains(a, t).
     outs(t) :- c(_, t).
     """},
    {"lattice read: a least string extended", ~w[H042], ~w[],
     ~S"""
     .decl c(a: symbol, b: min<symbol>)
     c(a, b) :- s(a, b).
     c(b, cat(t, "x")) :- c(a, t), s(a, b).
     outs(t) :- c(_, t).
     """},
    {"int too wide for number", ~w[H014], ~w[],
     ~S"""
     out(x, 3000000000) :- e(x, _).
     """},
    {"int ok for int64", ~w[], ~w[],
     ~S"""
     outw(a, 3000000000) :- s(a, _).
     """},
    {"int too wide atom", ~w[H014], ~w[],
     ~S"""
     out(x, y) :- e(x, y), e(3000000000, y).
     """},
    {"int too wide compare", ~w[H014], ~w[],
     ~S"""
     out(x, y) :- e(x, y), x < 3000000000.
     """},
    {"int64 compare wide ok", ~w[], ~w[],
     ~S"""
     outw(a, n) :- w(a, n), n < 3000000000.
     """},
    {"int too wide fact", ~w[H014], ~w[],
     ~S"""
     .decl f(x: number)
     f(3000000000).
     out(x, x) :- f(x).
     """},
    {"negative int", ~w[], ~w[],
     ~S"""
     out(x, -5) :- e(x, _).
     """},
    {"string for number head", ~w[H013], ~w[],
     ~S"""
     out(x, "a") :- e(x, _).
     """},
    {"number vs int64 var", ~w[H019], ~w[],
     ~S"""
     outw(a, n) :- s(a, _), e(n, _).
     """},
    {"number + int64", ~w[H016], ~w[],
     ~S"""
     outw(a, n + m) :- w(a, n), e(m, _).
     """},
    {"assign literal then two widths", ~w[], ~w[],
     ~S"""
     outw(a, n) :- s(a, _), n = 1, e(n2, _), n2 > n.
     """},
    {"assign expr int", ~w[], ~w[],
     ~S"""
     out(x, t) :- e(x, y), t = y + 1.
     """},
    {"assign in neg atom computed", ~w[H035], ~w[],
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
    {"unbound head", ~w[H030], ~w[H050],
     ~S"""
     out(x, z) :- e(x, _).
     """},
    {"unbound head dead rule", ~w[], ~w[H030 H050],
     ~S"""
     .decl dead(x: number, y: number)
     dead(x, z) :- e(x, _).
     """},
    {"neg cycle dead", ~w[], ~w[],
     ~S"""
     .decl dead(x: number)
     dead(x) :- e(x, _), !dead(x).
     """},
    {"type error dead rule", ~w[H019], ~w[],
     ~S"""
     .decl dead(x: number)
     dead(a) :- s(a, _).
     """},
    {"unbound in neg", ~w[H031], ~w[H050],
     ~S"""
     out(x, y) :- e(x, y), !e(z, x).
     """},
    {"unbound in compare", ~w[H031], ~w[H050],
     ~S"""
     out(x, y) :- e(x, y), z > 1.
     """},
    {"no positive atom", ~w[H032], ~w[],
     ~S"""
     out(1, 2) :- !e(1, 2).
     """},
    {"only assignment", ~w[], ~w[],
     ~S"""
     out(x, y) :- x = 1, y = 2.
     """},
    {"only assignment string fn", ~w[H032], ~w[],
     ~S"""
     outs(a) :- a = cat("a", "b").
     """},
    {"only assignment arith", ~w[], ~w[],
     ~S"""
     out(x, y) :- x = 1 + 2, y = 2.
     """},
    {"const false kills unbound", ~w[], ~w[H050],
     ~S"""
     out(x, z) :- e(x, _), 1 = 2.
     """},
    {"const true", ~w[], ~w[],
     ~S"""
     out(x, y) :- e(x, y), 1 = 1.
     """},
    {"const string ne", ~w[], ~w[H050],
     ~S"""
     out(x, z) :- e(x, _), "a" = "b".
     """},
    {"symbol order", ~w[], ~w[],
     ~S"""
     outs(a) :- s(a, b), a < b.
     """},
    {"symbol arithmetic", ~w[H016], ~w[],
     ~S"""
     outs(a + b) :- s(a, b).
     """},
    {"cat number", ~w[H017], ~w[],
     ~S"""
     outs(cat(a, n)) :- s(a, _), e(n, _).
     """},
    {"cat to_string", ~w[], ~w[],
     ~S"""
     outs(cat(a, to_string(n))) :- s(a, _), e(n, _).
     """},
    {"to_string of string", ~w[H017], ~w[],
     ~S"""
     outs(to_string(a)) :- s(a, _).
     """},
    {"strlen", ~w[], ~w[],
     ~S"""
     out(x, strlen(a)) :- e(x, _), s(a, _).
     """},
    {"strlen into int64", ~w[H019], ~w[],
     ~S"""
     outw(a, strlen(a)) :- s(a, _).
     """},
    {"match", ~w[], ~w[],
     ~S"""
     outs(a) :- s(a, _), match("x.*", a).
     """},
    {"match number", ~w[H015], ~w[],
     ~S"""
     out(x, y) :- e(x, y), match("x.*", x).
     """},
    {"not contains", ~w[], ~w[],
     ~S"""
     outs(a) :- s(a, b), !contains(a, b).
     """},
    {"unknown function", ~w[H017], ~w[],
     ~S"""
     outs(foo(a)) :- s(a, _).
     """},
    {"cat arity", ~w[H017], ~w[],
     ~S"""
     outs(cat(a)) :- s(a, _).
     """},
    {"tuple fact", ~w[H024], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t(("a", 1)).
     output_t(a) :- t(p), p = (a, _).
     .decl output_t(a: symbol)
     .output output_t
     """},
    {"tuple destructure too wide", ~w[H018], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t((a, 1)) :- s(a, _).
     outs(a) :- t(p), p = (a, _, _).
     """},
    {"destructure non tuple", ~w[H018], ~w[],
     ~S"""
     outs(a) :- s(a, b), b = (a, _).
     """},
    {"tuple head wrong width", ~w[H018], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t((a, 1, 2)) :- s(a, _).
     outs(a) :- t(p), p = (a, _).
     """},
    {"tuple head wrong field", ~w[H018], ~w[],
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
    {"tuple order", ~w[H015], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P)
     t((a, 1)) :- s(a, _).
     outs(a) :- t(p), t(q), p < q, p = (a, _).
     """},
    {"tuple wildcard ne", ~w[H033], ~w[],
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
    {"tuple build int too wide", ~w[H014], ~w[],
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
    {"input static", ~w[H021], ~w[],
     ~S"""
     .decl i2(x: number) static
     .input i2
     out(x, x) :- i2(x).
     """},
    {"input no mode", ~w[H021], ~w[],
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
    {"mutable derived", ~w[H021], ~w[],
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
    {"dup decl", ~w[H010], ~w[],
     ~S"""
     .decl e(x: number)
     """},
    {"dup decl case", ~w[H010], ~w[],
     ~S"""
     .decl E(x: number)
     """},
    {"dup output", ~w[H022], ~w[],
     ~S"""
     .output out
     """},
    {"dup input", ~w[H022], ~w[],
     ~S"""
     .input e
     """},
    {"two lattice", ~w[H020], ~w[],
     ~S"""
     .decl l2(a: min<number>, b: max<number>)
     """},
    {"lattice symbol", ~w[], ~w[],
     ~S"""
     .decl l2(a: symbol, b: min<symbol>)
     """},
    {"lattice tuple", ~w[H020], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl l2(a: symbol, b: min<P>)
     """},
    {"output unknown", ~w[H001], ~w[],
     ~S"""
     .output nowhere
     """},
    {"limit unknown", ~w[H001], ~w[],
     ~S"""
     .limitsize nowhere(n=5)
     """},
    {"output tuple col", ~w[H023], ~w[],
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
    {"same output file", ~w[H023], ~w[],
     ~S"""
     .decl o2(a: symbol)
     .output o2(filename="outs.csv")
     o2(a) :- s(a, _).
     """},
    {"input tuple", ~w[H021], ~w[],
     ~S"""
     .type P = (a: symbol, b: number)
     .decl t(p: P) mutable
     .input t
     """},
    {"rule derives input", ~w[], ~w[H052],
     ~S"""
     e(x, y) :- out(y, x).
     """},
    {"arity fact", ~w[H003], ~w[],
     ~S"""
     .decl f(x: number)
     f(1, 2).
     """},
    {"fact string for number", ~w[H013], ~w[],
     ~S"""
     .decl f(x: number)
     f("a").
     """},
    {"bool col output", ~w[H023], ~w[],
     ~S"""
     .decl ob(a: symbol, b: bool)
     .output ob
     ob(a, True) :- s(a, _).
     """},
    {"neg var type mismatch", ~w[H012], ~w[],
     ~S"""
     out(x, y) :- e(x, y), !s(x, _).
     """},
    {"neg const type mismatch", ~w[H013], ~w[],
     ~S"""
     out(x, y) :- e(x, y), !s(1, _).
     """},
    {"agg shared var bound inside only", ~w[], ~w[],
     ~S"""
     outw(a, n) :- w(_, _), a = "k", n = count : s(a2, a2).
     """},
    {"count unbound shared", ~w[H034], ~w[],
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
    {"two rule neg cycle", ~w[H040], ~w[],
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
    {"comp type error", ~w[H019], ~w[],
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
    {"comp unknown", ~w[H007], ~w[],
     ~S"""
     .init c = Nope
     """},
    {"disjunction unbound alt", ~w[H030], ~w[],
     ~S"""
     out(x, y) :- e(x, _), (e(y, _) ; s(_, _)).
     """},
    {"disjunction ok", ~w[], ~w[],
     ~S"""
     out(x, y) :- e(x, _), (e(y, _) ; e(_, y)).
     """},
    {"ne literal kinds", ~w[H015], ~w[],
     ~S"""
     out(x, y) :- e(x, y), x != "a".
     """},
    {"eq int64 literal", ~w[], ~w[],
     ~S"""
     outw(a, n) :- w(a, n), n = 5.
     """},
    {"int64 vs number compare", ~w[H015], ~w[],
     ~S"""
     outw(a, n) :- w(a, n), e(m, _), n = m.
     """},
    {"to_string int64", ~w[], ~w[],
     ~S"""
     outs(to_string(n)) :- w(_, n).
     """},
    {"head arithmetic lit too wide", ~w[H014], ~w[],
     ~S"""
     out(x, y + 3000000000) :- e(x, y).
     """},
    {"var = itself", ~w[H031], ~w[],
     ~S"""
     out(x, y) :- e(x, y), z = z.
     """},
    {"chain assign", ~w[], ~w[],
     ~S"""
     out(x, b) :- e(x, y), a = y + 1, b = a + 2.
     """},
    {"assign string to number head", ~w[H013], ~w[],
     ~S"""
     out(x, t) :- e(x, _), t = "a".
     """},
    {"empty relation decl zero cols", ~w[], ~w[],
     ~S"""
     .decl unit()
     unit().
     out(1, 2) :- unit().
     """},
    {"zero col output", ~w[H023], ~w[],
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
    {"parent into a subtype's column", ~w[H028], ~w[],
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
    {"parent into a subtype's column in a dead rule", ~w[H028], ~w[],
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
    {"sibling subtypes join", ~w[H026], ~w[],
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
    {"sibling subtypes join in a negated atom", ~w[H026], ~w[],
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
    {"sibling subtypes set equal", ~w[H027], ~w[],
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
    {"sibling subtypes in one head", ~w[H028], ~w[],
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
    {"sibling subtypes compared", ~w[H027], ~w[],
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
    {"sibling subtypes ordered", ~w[H027], ~w[],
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
    {"cast to a sibling compared with the first", ~w[H027], ~w[],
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
    {"string constant against a number subtype", ~w[H013], ~w[],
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
    {"number into a number subtype's column", ~w[H028], ~w[],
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
    {"cast across representations", ~w[H029], ~w[],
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
    {"cast of a constant across representations", ~w[H029], ~w[],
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
    {"cast to an undeclared type", ~w[H011], ~w[],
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
    {"the least of a subtype keeps it", ~w[H028], ~w[],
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
    {"subtype of a subtype against its uncle", ~w[H026], ~w[],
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

  defp check(source, opts \\ []) do
    Check.check(Parser.parse_string!(@base <> source).program, opts)
  end

  defp codes(diagnostics, severity) do
    for %Diagnostic{severity: ^severity, code: code} <- diagnostics,
        severity == :error or code != "H051",
        uniq: true,
        do: code
  end

  describe "the check finds" do
    for {name, errors, warnings, source} <- @cases do
      what = if errors == [], do: "nothing wrong", else: Enum.join(errors, ", ")

      test "#{what}: #{name}" do
        found = check(unquote(source))
        assert codes(found, :error) == unquote(errors)
        assert codes(found, :warning) == unquote(warnings)
      end
    end
  end

  describe "against FlowLog" do
    @describetag :flowlog
    @describetag :tmp_dir

    test "an error is found in a case if and only if FlowLog refuses it", %{tmp_dir: dir} do
      tool = Oracle.tool()

      disagreements =
        @cases
        |> Task.async_stream(fn {name, _errors, _warnings, source} ->
          program = Parser.parse_string!(@base <> source).program
          path = Path.join(dir, String.replace(name, ~r/\W+/, "_") <> ".dl")
          {name, Oracle.compare(tool, program, path)}
        end)
        |> Enum.flat_map(fn
          {:ok, {_name, :agree}} -> []
          {:ok, disagreement} -> [disagreement]
        end)

      assert disagreements == []
    end
  end

  defp found(diagnostics, code), do: Enum.filter(diagnostics, &(&1.code == code))

  defp rule(head, body), do: %IR.Rule{heads: [head], body: body}
  defp atom(relation, args), do: %IR.Atom{relation: relation, args: args}
  defp var(name), do: %IR.Var{name: name}

  # The base program with statements no file can spell.
  defp with_statements(statements) do
    %IR.Program{statements: base} = Parser.parse_string!(@base).program
    Check.check(%IR.Program{statements: base ++ statements})
  end

  describe "what no file can hold" do
    test "a name that is a word of FlowLog's" do
      relation = %IR.Relation{
        name: "count",
        fields: [%IR.Field{name: "sum", type: {:named, "mean"}}]
      }

      diagnostics =
        with_statements([
          %IR.TypeDecl{name: "mean", kind: :subtype, type: :int32},
          relation,
          rule(atom("count", [%IR.Cast{expr: var("max"), type: {:named, "mean"}}]), [
            atom("e", [var("max"), %IR.Wildcard{}])
          ]),
          rule(atom("out", [var("x"), var("x")]), [
            atom("count", [var("y")]),
            %IR.Compare{op: :eq, left: var("x"), right: %IR.Cast{expr: var("y"), type: :int32}}
          ])
        ])

      messages =
        for %Diagnostic{severity: :error} = found <- found(diagnostics, "H060"), do: found.message

      assert Enum.sort(messages) == [
               "FlowLog's program text cannot name a column `sum`",
               "FlowLog's program text cannot name a relation `count`",
               "FlowLog's program text cannot name a type `mean`",
               "FlowLog's program text cannot name a variable `max`"
             ]

      assert [] =
               for(
                 %Diagnostic{severity: :error, code: code} <- diagnostics,
                 code != "H060",
                 do: code
               )
    end

    test "a column named with a word of FlowLog's, wherever it stands" do
      fields = fn names -> Enum.map(names, &%IR.Field{name: &1, type: :int32}) end
      args = [var("a"), var("b"), var("c")]

      # The column in an input, in a relation derived from it and in an
      # output, first, between and last.
      for kind <- [:input, :derived, :output], at <- 0..2 do
        named = List.replace_at(~w[p q r], at, "count")
        columns = fn relation -> fields.(if relation == kind, do: named, else: ~w[p q r]) end

        diagnostics =
          with_statements([
            %IR.Relation{name: "given", fields: columns.(:input), mode: :mutable},
            %IR.Input{relation: "given"},
            %IR.Relation{name: "mid", fields: columns.(:derived)},
            %IR.Relation{name: "shown", fields: columns.(:output)},
            %IR.Output{relation: "shown"},
            rule(atom("mid", args), [atom("given", args)]),
            rule(atom("shown", args), [atom("mid", args)])
          ])

        assert [%Diagnostic{severity: :error} = found] = found(diagnostics, "H060")
        assert found.message == "FlowLog's program text cannot name a column `count`"

        assert found.notes == [
                 "`count` is a word of FlowLog's own",
                 "the language reserves no name: this is the engine's limit"
               ]

        assert found.help == "name it otherwise: `count_`, say"
        assert codes(diagnostics, :error) == ["H060"]
      end
    end

    test "a column named as a keyword but for its case, or with one inside it, is a column" do
      for name <- ~w[Count counted true number min_ Max] do
        diagnostics =
          with_statements([
            %IR.Relation{
              name: "mid",
              fields: [%IR.Field{name: name, type: :int32}, %IR.Field{name: "p", type: :int32}]
            },
            rule(atom("mid", [var("x"), var("y")]), [atom("e", [var("x"), var("y")])]),
            rule(atom("out", [var("x"), var("y")]), [atom("mid", [var("x"), var("y")])])
          ])

        assert {name, codes(diagnostics, :error)} == {name, []}
      end
    end

    test "a name that is no identifier" do
      diagnostics =
        with_statements([
          rule(atom("out", [var("x?"), var("?y")]), [atom("e", [var("x?"), var("?y")])])
        ])

      assert [%Diagnostic{message: message, notes: [note | _]}] = found(diagnostics, "H060")
      assert message == "FlowLog's program text cannot name a variable `x?`"
      assert note =~ "letters"
    end

    test "a relation of two columns that FlowLog reads as a string test" do
      for name <- ~w[match contains Match] do
        diagnostics =
          with_statements([
            %IR.Relation{
              name: name,
              fields: [
                %IR.Field{name: "a", type: :int32},
                %IR.Field{name: "b", type: :int32}
              ]
            },
            rule(atom(name, [var("x"), var("y")]), [atom("e", [var("x"), var("y")])]),
            rule(atom("out", [var("x"), var("y")]), [atom(name, [var("x"), var("y")])])
          ])

        assert [%Diagnostic{severity: :error, message: message, help: help}] =
                 found(diagnostics, "H062")

        assert message == "FlowLog's program text reads an atom of `#{name}` as its string test"
        assert help == "name it otherwise: `#{name}_`, say"
      end
    end

    test "a relation named as a string test with one column or three is a relation" do
      for fields <- [["a"], ["a", "b", "c"]], name <- ~w[match contains] do
        diagnostics =
          with_statements([
            %IR.Relation{
              name: name,
              fields: Enum.map(fields, &%IR.Field{name: &1, type: :int32})
            },
            rule(atom(name, Enum.map(fields, fn _ -> var("x") end)), [
              atom("e", [var("x"), %IR.Wildcard{}])
            ]),
            rule(atom("out", [var("x"), var("x")]), [
              atom(name, Enum.map(fields, fn _ -> var("x") end))
            ])
          ])

        assert found(diagnostics, "H062") == []
        assert codes(diagnostics, :error) == []
      end
    end

    test "a function's name is a relation's too" do
      for name <- ~w[cat strlen substr ord to_string to_number hash] do
        diagnostics =
          with_statements([
            %IR.Relation{
              name: name,
              fields: [
                %IR.Field{name: "a", type: :int32},
                %IR.Field{name: "b", type: :int32}
              ]
            },
            rule(atom(name, [var("x"), var("y")]), [atom("e", [var("x"), var("y")])]),
            rule(atom("out", [var("x"), var("y")]), [atom(name, [var("x"), var("y")])])
          ])

        assert codes(diagnostics, :error) == []
      end
    end

    test "is no fault of a program no engine hosts" do
      %IR.Program{statements: base} = Parser.parse_string!(@base).program

      program = %IR.Program{
        statements:
          base ++
            [
              rule(atom("out", [var("count"), var("count")]), [
                atom("e", [var("count"), %IR.Wildcard{}])
              ]),
              %IR.Relation{name: "loop", fields: [%IR.Field{name: "x", type: :int32}]},
              %IR.Output{relation: "loop"},
              rule(atom("loop", [var("x")]), [atom("e", [var("x"), %IR.Wildcard{}])])
            ]
      }

      assert Enum.filter(Check.check(program, interface: false), &Diagnostic.error?/1) == []
      assert ["H060", "H061"] = program |> Check.check() |> codes(:error) |> Enum.sort()
    end

    test "a `_` in a head is a column nothing derives" do
      diagnostics =
        with_statements([
          rule(atom("out", [var("x"), %IR.Wildcard{}]), [atom("e", [var("x"), %IR.Wildcard{}])])
        ])

      assert [%Diagnostic{severity: :error, message: message}] = found(diagnostics, "H033")
      assert message =~ "`_` stands in a head"
    end

    test "an aggregate of what is not a number" do
      sum = %IR.Aggregate{op: :sum, target: var("b"), body: [atom("s", [var("a"), var("b")])]}

      diagnostics =
        with_statements([
          rule(atom("outs", [var("a")]), [
            atom("s", [var("a"), %IR.Wildcard{}]),
            %IR.Compare{op: :gt, left: sum, right: %IR.Int{value: 1}}
          ])
        ])

      assert [%Diagnostic{severity: :error, message: message}] = found(diagnostics, "H025")
      assert message == "`sum` is taken of a `symbol`, which is not a number"
    end

    test "an aggregate's variable that no atom of it binds" do
      count = %IR.Aggregate{
        op: :count,
        body: [
          atom("e", [var("x"), %IR.Wildcard{}]),
          %IR.Compare{op: :gt, left: var("z"), right: %IR.Int{value: 1}}
        ]
      }

      diagnostics =
        with_statements([
          rule(atom("out", [var("x"), var("n")]), [
            atom("e", [var("x"), %IR.Wildcard{}]),
            %IR.Compare{op: :eq, left: var("n"), right: count}
          ])
        ])

      assert [%Diagnostic{message: message}] = found(diagnostics, "H034")
      assert message == "`z` is read inside `count` and bound by no atom there"
    end
  end

  describe "a component's rule" do
    @component """
    .comp Walk {
      .decl seed(x: number)
      .decl reach(x: number, y: number)
      reach(x, z) :- seed(x).
    }
    .init one = Walk
    .init two = Walk
    one.seed(x) :- e(x, _).
    two.seed(x) :- e(x, _).
    """

    test "is reported once, whatever the number of instances it is made in" do
      assert [%Diagnostic{severity: :warning}] = found(check(@component), "H030")
    end

    test "is in error if it is in any instance an output depends on" do
      diagnostics = check(@component <> "out(x, y) :- two.reach(x, y).\n")
      assert [%Diagnostic{severity: :error, notes: notes}] = found(diagnostics, "H030")
      refute Enum.any?(notes, &(&1 =~ "no output depends on this rule"))
    end

    test "that no output depends on is warned of, and said to be dead" do
      assert [%Diagnostic{severity: :warning, notes: notes}] = found(check(@component), "H030")
      assert List.last(notes) =~ "no output depends on this rule, so FlowLog does not check it"
    end

    test "names its relations as the flat program does" do
      diagnostics = check(@component <> "out(x, y) :- two.reach(x, y), one.reach(y, \"a\").\n")
      assert [%Diagnostic{message: message}] = found(diagnostics, "H013")
      assert message == "a string is given where `one.reach.y` holds a `number`"
    end
  end

  describe "warnings" do
    test "a variable used once, outside a count" do
      diagnostics =
        check("out(x, y) :- e(x, y), e(z, _).\nout(x, n) :- e(x, _), n = count : e(x, k).\n")

      assert [%Diagnostic{severity: :warning, message: message, help: help}] =
               found(diagnostics, "H050")

      assert message == "the variable `z` is used once in this rule"
      assert help == "write `_`, or leave the field out"
    end

    test "a relation no output depends on, unless it is an input or an output" do
      diagnostics =
        check(
          ".decl aside(x: number)\naside(x) :- e(x, _).\n.decl spare(x: number) mutable\n.input spare\n"
        )

      assert [%Diagnostic{severity: :warning, message: message}] = found(diagnostics, "H051")
      assert message == "no output depends on relation `aside`"
    end

    test "do not make a program one with errors" do
      diagnostics = check("e(x, y) :- out(y, x).\n")
      assert [_derived_input] = found(diagnostics, "H052")
      refute Check.errors?(diagnostics)
      assert Check.errors?(check("out(x, z) :- e(x, _).\n"))
    end
  end

  describe "help" do
    test "names the nearest relation to one that is not declared" do
      assert [%Diagnostic{message: message, help: help}] =
               found(check("out(x, y) :- e(x, y), ouy(x, y).\n"), "H001")

      assert message == "no relation is named `ouy`"
      assert help == "did you mean `out`?"
    end

    test "is silent when nothing is near" do
      assert [%Diagnostic{help: nil}] = found(check(".output nowhere_at_all\n"), "H001")
    end

    test "names the nearest type" do
      diagnostics = check(".type Pair = (a: symbol, b: number)\n.decl p(x: Pare)\n")
      assert [%Diagnostic{help: "did you mean `Pair`?"}] = found(diagnostics, "H011")
    end
  end

  describe "the interface an engine needs" do
    test "is not asked of a program checked without it" do
      source = ".decl i2(x: number)\n.input i2\nout(x, x) :- i2(x).\n"
      assert [%Diagnostic{message: message}] = found(check(source), "H021")
      assert message == "input relation `i2` is not declared `mutable`"
      assert found(check(source, interface: false), "H021") == []
    end

    test "is at least one input and one output that something depends on" do
      program = Parser.parse_string!(".decl r(x: number)\n.output r\nr(1).\n").program
      assert [%Diagnostic{message: message, span: nil}] = found(Check.check(program), "H023")
      assert message == "the program reads no input relation that anything depends on"
      assert Check.check(program, interface: false) == []
    end

    test "is no use to a program with no output at all" do
      program = Parser.parse_string!(".decl r(x: number)\nr(1).\n").program

      assert [%Diagnostic{message: "the program has no output" <> _} | _] =
               found(Check.check(program, interface: false), "H023")
    end
  end

  test "a unit that is not a whole program is not checked" do
    named = %IR.Program{
      statements: [%IR.Fact{relation: "edge", args: {:named, [{"from", %IR.Str{value: "a"}}]}}]
    }

    assert_raise ArgumentError, ~r/`edge` names its arguments/, fn -> Check.check(named) end

    including = Parser.parse_string!(~s(.include "other.dl"\n), includes: :keep).program
    assert_raise ArgumentError, ~r/still includes "other.dl"/, fn -> Check.check(including) end
  end

  test "a program that was not linked from modules has diagnostics with no place" do
    assert [_ | _] =
             diagnostics = check("out(x, z) :- e(x, _), !e(z, z).\nout(1, \"a\") :- e(1, 1).\n")

    assert Enum.all?(diagnostics, &(&1.span == nil and &1.labels == []))
  end
end
