defmodule Herbrand.Pass.PreferTest do
  @moduledoc """
  `Herbrand.Pass.Prefer`: what a preference is rewritten to, as FlowLog
  text. That the rewritten program means the same is held elsewhere
  (`Herbrand.PassPropertyTest`, and the conformance suite, which FlowLog
  runs lowered).
  """

  use ExUnit.Case, async: true

  alias Herbrand.Conformance
  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.Pass.Prefer

  defp program(text, marks), do: Conformance.mark(Parser.parse_string!(text).program, marks)

  defp lowered(text, marks) do
    {lowered, _sources} = Prefer.lower(program(text, marks))
    Emit.emit(lowered)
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

    assert text =~ """
           site(f, at) :-
             site__tier5(f, at),
             !site__any0(f),
             !site__any2(f).
           """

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

    assert text =~ """
           .decl pick__any0(any: symbol)

           pick__any0("any") :-
             pick__tier0(_).
           """

    assert text =~ """
           pick(f) :-
             pick__tier1(f),
             !pick__any0("any").
           """

    # A fact is of tier 0, and each head of a rule is renamed for itself.
    assert text =~ ~s|pick__tier0("dflt").\n|
    assert text =~ "pick__tier1(f), seen(f) :-\n"
  end

  test "a component's relation is lowered inside it, for every tier an instance uses" do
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

    assert text =~ """
           .comp Sited {
             .decl found(f: symbol, at: symbol)
             .decl site(f: symbol, at: symbol)
             .decl site__tier0(f: symbol, at: symbol)
             .decl site__tier2(f: symbol, at: symbol)
             .decl site__any0(f: symbol)

             site__any0(f) :-
               site__tier0(f, _).

             site(f, at) :-
               site__tier0(f, at).

             site(f, at) :-
               site__tier2(f, at),
               !site__any0(f).

             site__tier0(f, s) :-
               found(f, s).
           }
           """

    assert text =~ ~s|here.site__tier2(f, "") :-\n  call(f, _).\n|
    # Readers read the relation, as before.
    assert text =~ "out(f, s) :-\n  here.site(f, s),\n  there.site(f, _).\n"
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
