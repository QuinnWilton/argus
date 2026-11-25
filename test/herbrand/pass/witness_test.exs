defmodule Herbrand.Pass.WitnessTest do
  @moduledoc """
  `Herbrand.Pass.Witness`: what witness columns are rewritten to. The
  first test shows the text once. The others hold a lowered program to
  the rows the written one gives, over generated rows, and to the text
  only where a name is what a host reads: the relations the pass makes,
  a limit's, and a reader that is not to wait for the witnesses.
  Generated programs are held the same way in
  `Herbrand.PassPropertyTest` and `Herbrand.InvariantsPropertyTest`.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Conformance
  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.Pass.Witness
  alias Herbrand.Test.Invariants

  defp program(text, marks), do: Conformance.mark(Parser.parse_string!(text).program, marks)

  defp lowered(text, marks) do
    {lowered, _sources} = Witness.lower(flat(program(text, marks)))
    Emit.emit(lowered)
  end

  # The program as a pass is given it: its instances made, under names
  # FlowLog's text can declare.
  defp flat(program) do
    {flat, _sources} = Herbrand.Program.flat(program)
    {named, _sources} = Herbrand.Pass.Names.lower(flat)
    named
  end

  # The lowered program held to the written one over generated rows.
  defp rows_agree(text, marks) do
    program = flat(program(text, marks))
    {lowered, _sources} = Witness.lower(program)
    Invariants.rows_agree!(program, lowered)
  end

  test "the value is solved alone, and each rule gives its witnesses for the final value" do
    text =
      lowered(
        """
        .decl root(r: symbol) mutable
        .input root
        .decl edge(x: symbol, y: symbol) mutable
        .input edge
        .decl near(root: symbol, func: symbol, depth: min<number>, via: symbol)
        .output near
        near(r, r, 0, r) :- root(r).
        near(r, h, d + 1, g) :- near(r, g, d, _), edge(g, h).
        """,
        witness: %{"near" => ["via"]}
      )

    assert text == """
           .decl root(r: symbol) mutable
           .input root
           .decl edge(x: symbol, y: symbol) mutable
           .input edge
           .decl near__value(root: symbol, func: symbol, depth: min<number>)
           .decl near__found(root: symbol, func: symbol, via: symbol)
           .decl near__least_via(root: symbol, func: symbol, via: min<symbol>)
           .decl near(root: symbol, func: symbol, depth: number, via: symbol)

           near__least_via(root, func, via) :-
             near__found(root, func, via).

           near(root, func, depth, via) :-
             near__value(root, func, depth),
             near__least_via(root, func, via).
           .output near

           near__value(r, r, 0) :-
             root(r).

           near__found(r, r, r) :-
             root(r),
             near__value(r, r, 0).

           near__value(r, h, d + 1) :-
             near__value(r, g, d),
             edge(g, h).

           near__found(r, h, g) :-
             near__value(r, g, d),
             edge(g, h),
             value = d + 1,
             near__value(r, h, value).
           """
  end

  @far """
  .type Id <: symbol
  .decl e(x: symbol, y: symbol, id: Id) mutable
  .input e
  .decl far(k: symbol, x: symbol, d: max<number>, n: number, id: Id)
  .output far
  far("k", "a", 0, 0, "root").
  far(k, y, d - 1, n, id) :- far(k, _, d, n, id), (e(k, y, _) ; e(y, k, _)).
  far(k, y, 5, strlen(y), id) :- e(k, y, id).
  .decl uses(x: symbol, id: Id)
  .output uses
  uses(x, id) :- far(_, x, _, _, id), !far(x, _, _, _, _).
  """

  # What each rule of a lowered program spells is the pass's own
  # business. What it must come to is the written program's rows, which
  # the reference engine reads from the definition: witnesses chosen a
  # column at a time, a witness carried round a recursion, one computed
  # by a partial function, a fact's, and a reader after the recursion.
  describe "the lowered program answers as the written one" do
    test "with two witnesses, carried, computed, stated by a fact and read after the recursion" do
      assert rows_agree(@far, witness: %{"far" => ["n", "id"]}) == :ok
    end

    test "with a witness that only its atom and the head name" do
      assert rows_agree(
               """
               .decl race(f: symbol, r: symbol, w: symbol, n: number) mutable
               .input race
               .decl seen(r: symbol) mutable
               .input seen
               .decl first(w: symbol, n: min<number>, r: symbol, f: symbol)
               .output first
               first(w, n, r, f) :- race(f, r, w, n), !seen(r).
               """,
               witness: %{"first" => ["r", "f"]}
             ) == :ok
    end

    test "with a variable of the rule named as the pass names its own" do
      assert rows_agree(
               """
               .decl w(x: symbol, v: number) mutable
               .input w
               .decl lo(x: symbol, v: min<number>, why: symbol)
               .output lo
               lo(x, value + 1, cat(x, "!")) :- w(x, value).
               """,
               witness: %{"lo" => ["why"]}
             ) == :ok
    end
  end

  test "an atom that reads no witness reads the value alone, whoever derives" do
    text =
      lowered(
        """
        .decl w(x: symbol, v: number) mutable
        .input w
        .decl lo(x: symbol, v: min<number>, why: symbol)
        lo(x, v, "given") :- w(x, v).
        .decl out(x: symbol, v: number)
        .output out
        out(x, v) :- lo(x, v, _).
        """,
        witness: %{"lo" => ["why"]}
      )

    assert text =~ "out(x, v) :-\n  lo__value(x, v).\n"
  end

  test "an instance's relation is lowered under the instance's name" do
    text =
      lowered(
        """
        .decl w(x: symbol, v: number) mutable
        .input w
        .comp Least {
          .decl seed(x: symbol, v: number, why: symbol)
          .decl lo(x: symbol, v: min<number>, why: symbol)
          lo(x, v, why) :- seed(x, v, why).
        }
        .init a = Least
        a.seed(x, v, "given") :- w(x, v).
        a.lo(x, 0, "zero") :- w(x, _).
        .decl out(x: symbol, why: symbol)
        .output out
        out(x, why) :- a.lo(x, _, why).
        """,
        witness: %{"lo" => ["why"]}
      )

    assert text =~ ".decl a__lo__value(x: symbol, v: min<number>)\n"
    assert text =~ "a__lo__found(x, why) :-\n  a__seed(x, v, why),\n  a__lo__value(x, v).\n"
    assert text =~ ~s|a__lo__value(x, 0) :-\n  w(x, _).\n|
    assert text =~ ~s|a__lo__found(x, "zero") :-\n  w(x, _),\n  a__lo__value(x, 0).\n|
    assert text =~ "out(x, why) :-\n  a__lo(x, _, why).\n"
  end

  test "a limit on the relation is a limit on its values, which every reader depends on" do
    source = """
    .decl offer(item: symbol, seller: symbol, price: number) mutable
    .input offer
    .decl cheapest(item: symbol, price: min<number>, seller: symbol)
    cheapest(i, p, s) :- offer(i, s, p).
    .limitsize cheapest(n=1)
    .decl offer_limit(item: symbol) mutable
    .limitsize offer(n=5)
    .decl priced(item: symbol, price: number)
    .output priced
    priced(i, p) :- cheapest(i, p, _).
    """

    marks = [witness: %{"cheapest" => ["seller"]}]
    text = lowered(source, marks)

    assert text =~ ".limitsize cheapest__value(n=1)"
    refute text =~ ".limitsize cheapest("
    assert text =~ ".limitsize offer(n=5)"

    # An engine that stops there names the relation it counted, which is
    # read back as the relation the program limits.
    written = Herbrand.Pass.lower(Herbrand.TestCheck.check!(program(source, marks)), :flowlog)
    assert Herbrand.Lowered.stop(written, "priced__value") == {:limit, "priced__value"}
    assert Herbrand.Lowered.stop(written, "cheapest__value") == {:limit, "cheapest"}
    assert Herbrand.Lowered.stop(written, "offer") == {:limit, "offer"}
  end

  test "names what it will make" do
    assert Witness.generated("far", ["n", "id"]) ==
             ["far__value", "far__found", "far__least_n", "far__least_id"]
  end
end
