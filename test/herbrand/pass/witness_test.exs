defmodule Herbrand.Pass.WitnessTest do
  @moduledoc """
  `Herbrand.Pass.Witness`: what witness columns are rewritten to, as
  FlowLog text. That the rewritten program means the same is held
  elsewhere (`Herbrand.PassPropertyTest`, and the conformance suite,
  which FlowLog runs lowered).
  """

  use ExUnit.Case, async: true

  alias Herbrand.Conformance
  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.Pass.Witness

  defp program(text, marks), do: Conformance.mark(Parser.parse_string!(text).program, marks)

  defp lowered(text, marks) do
    {lowered, _sources} = Witness.lower(program(text, marks))
    Emit.emit(lowered)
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
  far("k", "a", 0, 0, as("root", Id)).
  far(k, y, d - 1, n, id) :- far(k, _, d, n, id), (e(k, y, _) ; e(y, k, _)).
  far(k, y, 5, strlen(y), id) :- e(k, y, id).
  .decl uses(x: symbol, id: Id)
  .output uses
  uses(x, id) :- far(_, x, _, _, id), !far(x, _, _, _, _).
  """

  test "witnesses are chosen a column at a time, each among the least of those before it" do
    text = lowered(@far, witness: %{"far" => ["n", "id"]})

    assert text =~ """
           .decl far__value(k: symbol, x: symbol, d: max<number>)
           .decl far__found(k: symbol, x: symbol, n: number, id: Id)
           .decl far__least_n(k: symbol, x: symbol, n: min<number>)
           .decl far__least_id(k: symbol, x: symbol, n: number, id: min<Id>)
           .decl far(k: symbol, x: symbol, d: number, n: number, id: Id)

           far__least_n(k, x, n) :-
             far__found(k, x, n, _).

           far__least_id(k, x, n, id) :-
             far__found(k, x, n, id),
             far__least_n(k, x, n).

           far(k, x, d, n, id) :-
             far__value(k, x, d),
             far__least_id(k, x, n, id).
           """
  end

  test "a carried witness is read from every witness found for the row, its key named in full" do
    text = lowered(@far, witness: %{"far" => ["n", "id"]})

    # One rule for each alternative of the disjunction.
    for edge <- ["e(k, y, _)", "e(y, k, _)"] do
      assert text =~ """
             far__value(k, y, d - 1) :-
               far__value(k, _, d),
               #{edge}.

             far__found(k, y, n, id) :-
               far__value(k, key, d),
               far__found(k, key, n, id),
               #{edge},
               value = d - 1,
               far__value(k, y, value).
             """
    end
  end

  test "a computed witness is held to a value where the value is derived, naming no variable" do
    text = lowered(@far, witness: %{"far" => ["n", "id"]})

    assert text =~ """
           far__value(k, y, 5) :-
             e(k, y, _),
             strlen(y) = strlen(y).

           far__found(k, y, strlen(y), id) :-
             e(k, y, id),
             far__value(k, y, 5).
           """
  end

  test "a witness only its atom and the head name is `_` where the value is derived" do
    text =
      lowered(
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
      )

    # `f` is named nowhere else, and `r` still is.
    assert text =~ """
           first__value(w, n) :-
             race(_, r, w, n),
             !seen(r).

           first__found(w, r, f) :-
             race(f, r, w, n),
             !seen(r),
             first__value(w, n).
           """
  end

  test "a fact gives a value, and a witness where the value is the final one" do
    text = lowered(@far, witness: %{"far" => ["n", "id"]})

    assert text =~ """
           far__value("k", "a", 0).

           far__found("k", "a", 0, as("root", Id)) :-
             far__value("k", "a", 0).
           """
  end

  test "a rule that reads witnesses after the recursion reads the relation itself" do
    text = lowered(@far, witness: %{"far" => ["n", "id"]})

    assert text =~ """
           uses(x, id) :-
             far(_, x, _, _, id),
             !far(x, _, _, _, _).
           """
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

  test "a fresh variable takes a name the rule does not use" do
    text =
      lowered(
        """
        .decl w(x: symbol, v: number) mutable
        .input w
        .decl lo(x: symbol, v: min<number>, why: symbol)
        .output lo
        lo(x, value + 1, cat(x, "!")) :- w(x, value).
        """,
        witness: %{"lo" => ["why"]}
      )

    assert text =~ "value1 = value + 1,\n  lo__value(x, value1)."
  end

  test "a component's relation is lowered inside it" do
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

    assert text =~ "  .decl lo__value(x: symbol, v: min<number>)\n"
    assert text =~ "  lo__found(x, why) :-\n    seed(x, v, why),\n    lo__value(x, v).\n"
    assert text =~ ~s|a.lo__value(x, 0) :-\n  w(x, _).\n|
    assert text =~ ~s|a.lo__found(x, "zero") :-\n  w(x, _),\n  a.lo__value(x, 0).\n|
    assert text =~ "out(x, why) :-\n  a.lo(x, _, why).\n"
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
    written = program(source, marks)
    assert Witness.limited(written, "cheapest__value") == "cheapest"
    assert Witness.limited(written, "offer") == "offer"
    assert Witness.limited(written, "priced__value") == "priced__value"
    assert Herbrand.Pass.refusal(written, "cheapest__value") == {:limit, "cheapest"}
    assert Herbrand.Pass.refusal(written, "offer") == {:limit, "offer"}
  end

  test "names what it will make" do
    assert Witness.generated("far", ["n", "id"]) ==
             ["far__value", "far__found", "far__least_n", "far__least_id"]
  end
end
