defmodule Herbrand.CheckFeaturesTest do
  @moduledoc """
  What `Herbrand.Check` asks of a preference and of witness columns
  (`Herbrand.Check.Features`), case by case: a small program, the marks
  put on it (FlowLog's text spells neither feature), and the codes of
  the errors the check finds.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Conformance
  alias Herbrand.Diagnostic
  alias Herbrand.Dl.Parser

  @base """
  .decl e(x: symbol, y: symbol) mutable
  .input e
  .decl n(x: symbol, v: number) mutable
  .input n
  .type Pair = (a: symbol, b: symbol)
  """

  # What the case shows, its error codes, the statements it adds to the
  # base, and its marks.
  @cases [
    {"a preference with two tiers", ~w[],
     """
     .decl site(x: symbol, y: symbol)
     .output site
     site(x, y) :- e(x, y).
     site(x, "") :- n(x, _).
     """, [prefer: %{"site" => ["x"]}, tiers: %{"site" => [0, 1]}]},
    {"a preference grouped by no column", ~w[],
     """
     .decl site(x: symbol, y: symbol)
     .output site
     site(x, y) :- e(x, y).
     site(x, "") :- n(x, _).
     """, [prefer: %{"site" => []}, tiers: %{"site" => [0, 3]}]},
    {"grouped by what is no column", ~w[H070],
     """
     .decl site(x: symbol, y: symbol)
     .output site
     site(x, y) :- e(x, y).
     """, [prefer: %{"site" => ["z"]}]},
    {"grouped by one column twice", ~w[H070],
     """
     .decl site(x: symbol, y: symbol)
     .output site
     site(x, y) :- e(x, y).
     """, [prefer: %{"site" => ["x", "x"]}]},
    {"a preference on a lattice relation", ~w[H071],
     """
     .decl lo(x: symbol, v: min<number>)
     .output lo
     lo(x, v) :- n(x, v).
     """, [prefer: %{"lo" => ["x"]}]},
    {"a preference on a relation with a witness", ~w[H071],
     """
     .decl lo(x: symbol, v: min<number>, w: symbol)
     .output lo
     lo(x, v, x) :- n(x, v).
     """, [prefer: %{"lo" => ["x"]}, witness: %{"lo" => ["w"]}]},
    {"a later tier that derives an input", ~w[H072],
     """
     .decl out(x: symbol, y: symbol)
     .output out
     out(x, y) :- e(x, y).
     e(x, x) :- n(x, _).
     """, [prefer: %{"e" => ["x"]}, tiers: %{"e" => [1]}]},
    {"an input with a preference and no later tier", ~w[],
     """
     .decl out(x: symbol, y: symbol)
     .output out
     out(x, y) :- e(x, y).
     """, [prefer: %{"e" => ["x"]}]},
    {"a later tier of a relation with no preference", ~w[H073],
     """
     .decl site(x: symbol, y: symbol)
     .output site
     site(x, y) :- e(x, y).
     site(x, "") :- n(x, _).
     """, [tiers: %{"site" => [0, 1]}]},
    {"a preference derived by its own recursion", ~w[H074],
     """
     .decl reach(x: symbol, y: symbol)
     .output reach
     reach(x, y) :- e(x, y).
     reach(x, z) :- reach(x, y), e(y, z).
     """, [prefer: %{"reach" => ["x"]}]},
    {"a preference derived through another relation's recursion", ~w[H074],
     """
     .decl reach(x: symbol, y: symbol)
     .output reach
     .decl step(x: symbol, y: symbol)
     reach(x, y) :- e(x, y).
     reach(x, y) :- step(x, y).
     step(x, z) :- reach(x, y), e(y, z).
     """, [prefer: %{"reach" => ["x"]}, tiers: %{"reach" => [1, 0]}]},
    {"a preference read by a recursion after it", ~w[],
     """
     .decl first(x: symbol, y: symbol)
     first(x, y) :- e(x, y).
     first(x, x) :- n(x, _).
     .decl reach(x: symbol, y: symbol)
     .output reach
     reach(x, y) :- first(x, y).
     reach(x, z) :- reach(x, y), first(y, z).
     """, [prefer: %{"first" => ["x"]}, tiers: %{"first" => [0, 1]}]},
    {"a witness beside a lattice column", ~w[],
     """
     .decl lo(x: symbol, v: min<number>, w: symbol)
     .output lo
     lo(x, v, y) :- n(x, v), e(x, y).
     """, [witness: %{"lo" => ["w"]}]},
    {"a witness with no lattice column", ~w[H080],
     """
     .decl lo(x: symbol, w: symbol)
     .output lo
     lo(x, y) :- e(x, y).
     """, [witness: %{"lo" => ["w"]}]},
    {"a witness with no lattice column, read in the recursion that derives it", ~w[H080],
     """
     .decl near(x: symbol, via: symbol)
     .output near
     near(y, v) :- near(x, v), e(x, y).
     near(y, x) :- e(x, y).
     """, [witness: %{"near" => ["via"]}]},
    {"a witness of a type with no order", ~w[H080],
     """
     .decl lo(x: symbol, v: min<number>, w: Pair)
     .decl seen(x: symbol)
     .output seen
     lo(x, v, (x, y)) :- n(x, v), e(x, y).
     seen(x) :- lo(x, _, _).
     """, [witness: %{"lo" => ["w"]}]},
    {"a witness on an input", ~w[H081],
     """
     .decl given(x: symbol, v: min<number>, w: symbol) mutable
     .input given
     .decl out(x: symbol)
     .output out
     out(x) :- given(x, _, _).
     """, [witness: %{"given" => ["w"]}]},
    {"a witness carried round its recursion", ~w[],
     """
     .decl first(x: symbol, d: min<number>, s: symbol)
     .output first
     first(y, 1, y) :- e("a", y).
     first(y, d + 1, s) :- first(x, d, s), e(x, y).
     first(y, d, s) :- first(x, d, s), e(y, x).
     first(y, d - 1, s) :- first(x, d, s), n(x, _), e(y, x), d < 5.
     """, [witness: %{"first" => ["s"]}]},
    {"a recursion that reads no witness and gives a new one", ~w[],
     """
     .decl near(x: symbol, d: min<number>, via: symbol)
     .output near
     near(y, 1, "a") :- e("a", y).
     near(y, d + 1, x) :- near(x, d, _), e(x, y).
     """, [witness: %{"near" => ["via"]}]},
    {"a witness joined on inside its recursion", ~w[H082],
     """
     .decl first(x: symbol, d: min<number>, s: symbol)
     .output first
     first(y, 1, y) :- e("a", y).
     first(y, d + 1, s) :- first(x, d, s), e(x, y), e(s, _).
     """, [witness: %{"first" => ["s"]}]},
    {"a witness carried into a key column", ~w[H082],
     """
     .decl first(x: symbol, d: min<number>, s: symbol)
     .output first
     first(y, 1, y) :- e("a", y).
     first(s, d + 1, y) :- first(x, d, s), e(x, y).
     """, [witness: %{"first" => ["s"]}]},
    {"two witnesses carried crosswise", ~w[H082],
     """
     .decl first(x: symbol, d: min<number>, s: symbol, t: symbol)
     .output first
     first(y, 1, y, "t") :- e("a", y).
     first(y, d + 1, t, s) :- first(x, d, s, t), e(x, y).
     """, [witness: %{"first" => ["s", "t"]}]},
    {"one of two witnesses carried", ~w[H082],
     """
     .decl first(x: symbol, d: min<number>, s: symbol, t: symbol)
     .output first
     first(y, 1, y, "t") :- e("a", y).
     first(y, d + 1, s, "u") :- first(x, d, s, _), e(x, y).
     """, [witness: %{"first" => ["s", "t"]}]},
    {"a witness carried beside a constant lattice value", ~w[H082],
     """
     .decl first(x: symbol, d: min<number>, s: symbol)
     .output first
     first(y, 1, y) :- e("a", y).
     first(y, 9, s) :- first(x, _, s), e(x, y).
     """, [witness: %{"first" => ["s"]}]},
    {"a witness carried beside a scaled lattice value", ~w[H082],
     """
     .decl first(x: symbol, d: min<number>, s: symbol)
     .output first
     first(y, 1, y) :- e("a", y).
     first(y, d * 2, s) :- first(x, d, s), e(x, y), d < 9.
     """, [witness: %{"first" => ["s"]}]},
    {"a witness read by a plain relation of its recursion", ~w[H082],
     """
     .decl first(x: symbol, d: min<number>, s: symbol)
     .output first
     .decl hop(x: symbol, s: symbol)
     first(y, 1, y) :- e("a", y).
     first(y, 2, s) :- hop(y, s).
     hop(y, s) :- first(x, _, s), e(x, y).
     """, [witness: %{"first" => ["s"]}]},
    {"a lattice value copied into a witness inside its recursion", ~w[H042],
     """
     .decl near(x: symbol, d: min<number>, was: number)
     .output near
     near(y, 1, 0) :- e("a", y).
     near(y, d + 1, d) :- near(x, d, _), e(x, y).
     """, [witness: %{"near" => ["was"]}]},
    {"a witness joined on after its recursion", ~w[],
     """
     .decl first(x: symbol, d: min<number>, s: symbol)
     first(y, 1, y) :- e("a", y).
     first(y, d + 1, s) :- first(x, d, s), e(x, y).
     .decl out(x: symbol, y: symbol)
     .output out
     out(x, y) :- first(x, _, s), e(s, y).
     """, [witness: %{"first" => ["s"]}]},
    {"a relation named as a preference's tier is", ~w[H090],
     """
     .decl site(x: symbol, y: symbol)
     .output site
     .decl site__tier1(x: symbol)
     .output site__tier1
     site(x, y) :- e(x, y).
     site(x, "") :- n(x, _).
     site__tier1(x) :- n(x, _).
     """, [prefer: %{"site" => ["x"]}, tiers: %{"site" => [0, 1]}]},
    {"a relation named as a tier no rule is in", ~w[],
     """
     .decl site(x: symbol, y: symbol)
     .output site
     .decl site__tier2(x: symbol)
     .output site__tier2
     site(x, y) :- e(x, y).
     site(x, "") :- n(x, _).
     site__tier2(x) :- n(x, _).
     """, [prefer: %{"site" => ["x"]}, tiers: %{"site" => [0, 1]}]},
    {"a relation named as a witness's least is", ~w[H090],
     """
     .decl lo(x: symbol, v: min<number>, w: symbol)
     .output lo
     .decl LO__least_w(x: symbol)
     .output LO__least_w
     lo(x, v, y) :- n(x, v), e(x, y).
     LO__least_w(x) :- n(x, _).
     """, [witness: %{"lo" => ["w"]}]},
    # An instance's relation has no dot where lowering instantiates the
    # components for an engine of text: `a.lo` is `a__lo` there.
    {"a relation named as an instance's witness relation is once lowered", ~w[H090],
     """
     .comp Least {
       .decl lo(x: symbol, v: min<number>, w: symbol)
       .output lo
       lo(x, v, y) :- n(x, v), e(x, y).
     }
     .init a = Least
     .decl a__lo__value(x: symbol)
     .output a__lo__value
     a__lo__value(x) :- n(x, _).
     """, [witness: %{"lo" => ["w"]}]},
    {"a relation named as an instance's relation is once lowered", ~w[H090],
     """
     .comp Least {
       .decl lo(x: symbol, v: min<number>, w: symbol)
       .output lo
       lo(x, v, y) :- n(x, v), e(x, y).
     }
     .init a = Least
     .decl a__lo(x: symbol)
     .output a__lo
     a__lo(x) :- n(x, _).
     """, [witness: %{"lo" => ["w"]}]}
  ]

  defp program(added, marks),
    do: Conformance.mark(Parser.parse_string!(@base <> added).program, marks)

  defp errors(program) do
    for %Diagnostic{severity: :error, code: code} <- Check.diagnostics(program, interface: false),
        do: code
  end

  describe "the check finds" do
    for {name, expected, added, marks} <- @cases do
      what = if expected == [], do: "nothing", else: Enum.join(expected, ", ")

      test "#{what}: #{name}" do
        program = program(unquote(added), unquote(Macro.escape(marks)))
        assert Enum.sort(Enum.uniq(errors(program))) == unquote(expected)
      end
    end
  end

  describe "a program the check accepts" do
    for {name, [], added, marks} <- @cases do
      test "lowers to one it accepts: #{name}" do
        program = program(unquote(added), unquote(Macro.escape(marks)))
        lowered = Herbrand.Pass.lower(program, :flowlog).program
        assert Herbrand.Pass.used(lowered) == []
        assert errors(lowered) == []
      end
    end
  end

  describe "a component's relation" do
    test "is reported once, where it is declared, and names the instance" do
      program =
        program(
          """
          .comp Sited {
            .decl site(x: symbol, v: min<number>)
            site(x, v) :- n(x, v).
          }
          .init here = Sited
          .init there = Sited
          .decl out(x: symbol)
          .output out
          out(x) :- here.site(x, _), there.site(x, _).
          """,
          prefer: %{"site" => ["x"]}
        )

      assert [%Diagnostic{code: "H071", message: message}, %Diagnostic{code: "H071"}] =
               Check.diagnostics(program, interface: false)

      assert message =~ "`here.site` has a preference and a lattice column"
    end
  end
end
