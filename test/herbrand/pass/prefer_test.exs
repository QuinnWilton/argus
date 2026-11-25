defmodule Herbrand.Pass.PreferTest do
  @moduledoc """
  `Herbrand.Pass.Prefer`: what a preference is rewritten to. The first
  test shows the text once. Every program a test lowers is also held to
  the rows the written one gives, over generated rows, so the others
  name only what a host reads of the text: the relations the pass
  makes, and the ones it does not. Generated programs are held the same
  way in `Herbrand.PassPropertyTest` and
  `Herbrand.InvariantsPropertyTest`.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Conformance
  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.Pass.Prefer
  alias Herbrand.Test.Invariants

  defp program(text, marks), do: Conformance.mark(Parser.parse_string!(text).program, marks)

  # The lowered program's text. Whatever the text, the lowered program
  # gives the rows the written one gives, over generated rows.
  defp lowered(text, marks) do
    program = flat(program(text, marks))
    {lowered, _sources} = Prefer.lower(program)
    assert Invariants.rows_agree!(program, lowered) in [:ok, :nothing_derived]
    Emit.emit(lowered)
  end

  # The program as a pass is given it: its instances made, under names
  # FlowLog's text can declare.
  defp flat(program) do
    {flat, _sources} = Herbrand.Program.flat(program)
    {named, _sources} = Herbrand.Pass.Names.lower(flat)
    named
  end

  @sites """
  .decl call(f: symbol, s: symbol) mutable
  .input call
  .decl func(f: symbol) mutable
  .input func
  .decl site(f: symbol, at: symbol)
  .output site
  site(f, s) :- call(f, s).
  site(f, "") :- func(f).
  """

  test "each tier derives a relation of its own, and a later one's rows wait on the earlier" do
    assert lowered(@sites, prefer: %{"site" => ["f"]}, tiers: %{"site" => [0, 1]}) == """
           .decl call(f: symbol, s: symbol) mutable
           .input call
           .decl func(f: symbol) mutable
           .input func
           .decl site(f: symbol, at: symbol)
           .decl site__tier0(f: symbol, at: symbol)
           .decl site__tier1(f: symbol, at: symbol)
           .decl site__any0(f: symbol)

           site__any0(f) :-
             site__tier0(f, _).

           site(f, at) :-
             site__tier0(f, at).

           site(f, at) :-
             site__tier1(f, at),
             !site__any0(f).
           .output site

           site__tier0(f, s) :-
             call(f, s).

           site__tier1(f, "") :-
             func(f).
           """
  end

  test "a third tier waits on both before it, and tiers need not be consecutive" do
    text =
      lowered(@sites <> "site(f, \"none\") :- func(f).\n",
        prefer: %{"site" => ["f"]},
        tiers: %{"site" => [0, 2, 5]}
      )

    assert text =~ ".decl site__any2(f: symbol)\n"
    refute text =~ "site__any5"
    refute text =~ "site__tier1"
  end

  test "a relation whose rules are of one tier keeps its rows, and only its preference goes" do
    plain = Emit.emit(program(@sites, []))
    assert lowered(@sites, prefer: %{"site" => ["f"]}) == plain
    assert lowered(@sites, prefer: %{"site" => ["f"]}, tiers: %{"site" => [3, 3]}) == plain
  end

  test "a relation grouped by no column is one group, told by a constant" do
    text =
      lowered(
        """
        .decl call(f: symbol, s: symbol) mutable
        .input call
        .decl pick(f: symbol)
        .decl seen(f: symbol)
        .output pick
        .output seen
        pick("dflt").
        pick(f), seen(f) :- call(f, _).
        """,
        prefer: %{"pick" => []},
        tiers: %{"pick" => [1]}
      )

    # A fact is of tier 0, and each head of a rule is renamed for itself.
    assert text =~ ~s|pick__tier0("dflt").\n|
  end

  test "an instance's relation is lowered for the tiers its own rules use" do
    text =
      lowered(
        """
        .decl call(f: symbol, s: symbol) mutable
        .input call
        .comp Sited {
          .decl found(f: symbol, at: symbol)
          .decl site(f: symbol, at: symbol)
          site(f, s) :- found(f, s).
        }
        .init here = Sited
        .init there = Sited
        here.found(f, s) :- call(f, s).
        here.site(f, "") :- call(f, _).
        .decl out(f: symbol, at: symbol)
        .output out
        out(f, s) :- here.site(f, s), there.site(f, _).
        """,
        prefer: %{"site" => ["f"]},
        tiers: %{"here.site" => [2]}
      )

    for made <- ~w[here__site__tier0 here__site__tier2],
        do: assert(text =~ ".decl #{made}(f: symbol, at: symbol)\n")

    assert text =~ ".decl here__site__any0(f: symbol)\n"
    assert text =~ "here__site(f, at) :-\n  here__site__tier2(f, at),\n  !here__site__any0(f).\n"
    assert text =~ "here__site__tier0(f, s) :-\n  here__found(f, s).\n"
    assert text =~ ~s|here__site__tier2(f, "") :-\n  call(f, _).\n|

    # The other instance's rules are in one tier, and it keeps every row.
    refute text =~ "there__site__"
    assert text =~ "there__site(f, s) :-\n  there__found(f, s).\n"

    # Readers read the relation, as before.
    assert text =~ "out(f, s) :-\n  here__site(f, s),\n  there__site(f, _).\n"
  end

  test "names what it will make, and nothing for a relation of one tier" do
    assert Prefer.generated("site", [1, 0, 1]) == ["site__tier0", "site__tier1", "site__any0"]
    assert Prefer.generated("site", [4]) == []
    assert Prefer.generated("site", []) == []
  end

  test "says where each statement came from" do
    {lowered, sources} =
      Prefer.lower(program(@sites, prefer: %{"site" => ["f"]}, tiers: %{"site" => [0, 1]}))

    assert length(sources) == length(lowered.statements)
    # The declaration at 4 became four declarations and three rules.
    assert Enum.count(sources, &(&1 == 4)) == 7
    assert Enum.sort(sources) == sources
  end
end
