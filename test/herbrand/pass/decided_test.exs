defmodule Herbrand.Pass.DecidedTest do
  @moduledoc """
  A preference inside a recursion, decided below it
  (`Herbrand.Pass.Decided`): which programs are read so, that the
  reading is the preference's own meaning wherever a preference has
  one (outside a recursion), that inside one the reference engine,
  which solves the recursion in rounds and reads no rule's shape,
  answers as the lowered program and as the negation an author would
  write by hand, and what the checker says of a program that does not
  fit.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.Conformance
  alias Herbrand.Diagnostic
  alias Herbrand.Dl.Parser
  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Pass.Decided
  alias Herbrand.Test.Answers
  alias Herbrand.Test.Property

  defp program(text, marks), do: Conformance.mark(Parser.parse_string!(text).program, marks)

  defp errors(program), do: program |> Check.diagnostics() |> Enum.filter(&Diagnostic.error?/1)

  @inputs """
  .decl start(f: symbol, s: symbol) mutable
  .input start
  .decl clause(s: symbol, t: symbol) mutable
  .input clause
  .decl next(t: symbol, f: symbol, s: symbol) mutable
  .input next
  .decl bad(t: symbol) mutable
  .input bad
  """

  # `asked` is derived from `site`, so `site` is inside a recursion.
  @recursive @inputs <>
               """
               .decl asked(f: symbol, s: symbol)
               asked(f, s) :- start(f, s).
               asked(f, s) :- site(_, _, t), next(t, f, s).
               .decl site(f: symbol, s: symbol, t: symbol)
               .output site
               """

  # `asked` is given, so `site` is in no recursion and its preference
  # means what a preference means.
  @flat @inputs <>
          """
          .decl asked(f: symbol, s: symbol)
          asked(f, s) :- start(f, s).
          .decl site(f: symbol, s: symbol, t: symbol)
          .output site
          """

  @marks [prefer: %{"site" => ["f", "s"]}, tiers: %{"site" => [0, 1]}]

  # Each shape: its rules of `site`, and its marks.
  @shapes [
    {"a good way and its fallback",
     """
     site(f, s, t) :- asked(f, s), clause(s, t).
     site(f, s, "any") :- asked(f, s).
     """, @marks},
    {"three tiers, each asking of its own",
     """
     site(f, s, t) :- asked(f, s), clause(s, t).
     site(f, s, "bad") :- asked(f, s), bad(f).
     site(f, s, "any") :- asked(f, s).
     """, [prefer: %{"site" => ["f", "s"]}, tiers: %{"site" => [0, 1, 2]}]},
    {"two rules of the first tier, a negation and a test in a condition",
     """
     site(f, s, t) :- asked(f, s), clause(s, t), !bad(t), t != "c".
     site(f, s, "own") :- asked(f, s), bad(s).
     site(f, s, "any") :- asked(f, s).
     """, [prefer: %{"site" => ["f", "s"]}, tiers: %{"site" => [0, 0, 1]}]},
    {"a fallback that asks more than the good way holds",
     """
     site(f, s, t) :- asked(f, s), clause(s, t).
     site(f, s, "any") :- asked(f, s), next(_, f, _), !bad(f).
     """, @marks},
    {"one group of every row, decided by what names no column",
     """
     site(f, s, t) :- asked(f, s), clause(s, t), bad(b), next(b, _, _).
     site(f, s, "any") :- asked(f, s), clause(s, _).
     """, [prefer: %{"site" => []}, tiers: %{"site" => [0, 1]}]},
    {"a group of one column, and a constant in it",
     """
     site("a", s, t) :- asked("a", s), clause("a", t), bad(t).
     site("a", s, "any") :- asked("a", s).
     """, [prefer: %{"site" => ["f"]}, tiers: %{"site" => [0, 1]}]}
  ]

  defp rows(width) do
    value = StreamData.member_of(~w[a b c])

    value
    |> StreamData.list_of(length: width)
    |> StreamData.list_of(max_length: 6)
    |> StreamData.map(&Enum.uniq/1)
  end

  defp inputs do
    StreamData.fixed_map(%{
      "start" => rows(2),
      "clause" => rows(2),
      "next" => rows(3),
      "bad" => rows(1)
    })
  end

  for {title, rules, marks} <- @shapes do
    property "outside a recursion the reading is the preference: #{title}" do
      written = program(@flat <> unquote(rules), unquote(Macro.escape(marks)))
      {read, sources} = Decided.rewrite(written, where: :fitting)

      # The shape fits: the preference is gone, and conditions stand in its place.
      assert length(sources) == length(read.statements)
      refute Pass.Prefer.used?(read)
      assert Enum.any?(read.statements, &match?(%IR.Relation{name: "site__decided0"}, &1))
      assert errors(read) == []

      check all(inputs <- inputs(), max_runs: Property.runs(200)) do
        assert Answers.reference(read, inputs) == Answers.reference(written, inputs)
      end
    end

    property "inside a recursion the lowered program answers as the reference engine: #{title}" do
      written = program(@recursive <> unquote(rules), unquote(Macro.escape(marks)))
      assert errors(written) == []
      assert Decided.verdicts(written) == %{"site" => :ok}

      lowered = Pass.lower(Herbrand.TestCheck.check!(written), :flowlog).program

      check all(inputs <- inputs(), max_runs: Property.runs(100)) do
        assert {:ok, _rows} = answer = Answers.reference(written, inputs)
        assert Answers.reference(lowered, inputs) == answer
      end
    end
  end

  property "inside a recursion the program means the negation an author would write" do
    {_title, rules, marks} = List.keyfind(@shapes, "three tiers, each asking of its own", 0)
    written = program(@recursive <> rules, marks)

    # No preference and no pass: the conditions as relations of the
    # author's own, negated where a later tier would have waited.
    by_hand =
      program(
        @recursive <>
          """
          .decl has_clause(s: symbol)
          has_clause(s) :- clause(s, _).
          .decl is_bad(f: symbol)
          is_bad(f) :- bad(f).
          site(f, s, t) :- asked(f, s), clause(s, t).
          site(f, s, "bad") :- asked(f, s), bad(f), !has_clause(s).
          site(f, s, "any") :- asked(f, s), !has_clause(s), !is_bad(f).
          """,
        []
      )

    check all(inputs <- inputs(), max_runs: Property.runs(100)) do
      assert {:ok, _rows} = answer = Answers.reference(written, inputs)
      assert Answers.reference(by_hand, inputs) == answer
    end
  end

  test "what decides a relation stands where the relation is declared" do
    {_title, rules, marks} = List.keyfind(@shapes, "three tiers, each asking of its own", 0)
    {read, _sources} = Decided.rewrite(program(@recursive <> rules, marks))

    assert [
             %IR.Relation{name: "site", prefer: nil},
             %IR.Relation{name: "site__decided0"},
             %IR.Relation{name: "site__decided1"},
             %IR.Rule{heads: [%IR.Atom{relation: "site__decided0"}]},
             %IR.Rule{heads: [%IR.Atom{relation: "site__decided1"}]}
             | _rules
           ] = Enum.drop_while(read.statements, &(not match?(%IR.Relation{name: "site"}, &1)))
  end

  test "a preference outside a recursion is lowered tier by tier, as before" do
    {_title, rules, marks} = List.first(@shapes)

    lowered =
      Pass.lower(Herbrand.TestCheck.check!(program(@flat <> rules, marks)), :flowlog).program

    names = for %IR.Relation{name: name} <- lowered.statements, do: name
    assert "site__tier0" in names
    refute Enum.any?(names, &Decided.made?(&1, "site"))
  end

  test "a program with components is instantiated for a preference inside a recursion" do
    written =
      program(
        @inputs <>
          """
          .comp Sites {
            .decl asked(f: symbol, s: symbol)
            asked(f, s) :- start(f, s).
            asked(f, s) :- site(_, _, t), next(t, f, s).
            .decl site(f: symbol, s: symbol, t: symbol)
            site(f, s, t) :- asked(f, s), clause(s, t).
            site(f, s, "any") :- asked(f, s).
          }
          .init here = Sites
          .decl out(f: symbol, s: symbol, t: symbol)
          .output out
          out(f, s, t) :- here.site(f, s, t).
          """,
        @marks
      )

    assert errors(written) == []
    lowered = Pass.lower(Herbrand.TestCheck.check!(written), :flowlog).program
    assert Enum.any?(lowered.statements, &match?(%IR.Relation{name: "here__site__decided0"}, &1))

    inputs = %{
      "start" => [["f", "s1"], ["f", "s2"]],
      "clause" => [["s1", "a"], ["s3", "c"]],
      "next" => [["a", "g", "s3"], ["any", "h", "s4"]],
      "bad" => []
    }

    assert {:ok, %{"out" => [_, _, _, _]}} = answer = Answers.reference(written, inputs)
    assert Answers.reference(lowered, inputs) == answer
  end

  # What does not fit: the rules, and words of why.
  @unfit [
    {"an earlier rule that reads the recursion where the later one does not",
     """
     site(f, s, t) :- asked(f, s), asked(s, f), clause(s, t).
     site(f, s, "any") :- asked(f, s).
     """, "the earlier rule reads `asked`, which is derived inside the recursion"},
    {"an earlier rule that asks nothing more",
     """
     site(f, s, s) :- asked(f, s).
     site(f, s, "any") :- asked(f, s).
     """, "asks nothing the later rule does not"},
    {"a condition tied to the rest of the body by what is no grouping column",
     """
     site(f, s, t) :- asked(f, s), asked(n, s), clause(n, t).
     site(f, s, "any") :- asked(f, s), asked(_, s).
     """, "shares a variable with the rest of its body that is no grouping column"},
    {"a head that computes",
     """
     site(f, s, cat(t, "!")) :- asked(f, s), clause(s, t).
     site(f, s, "any") :- asked(f, s).
     """, "the earlier rule's head computes a value"},
    {"a grouping column that holds a variable in one head and a constant in the other",
     """
     site(f, "s", t) :- asked(f, "s"), clause(f, t).
     site(f, s, "any") :- asked(f, s).
     """, "neither a variable each nor the same constant"}
  ]

  for {title, rules, why} <- @unfit do
    test "#{title} is refused, and the checker says why" do
      written = program(@recursive <> unquote(rules), @marks)
      assert %{"site" => {:error, {1, 0, reason}}} = Decided.verdicts(written)
      assert reason =~ unquote(why)

      assert [%Diagnostic{code: "H0805", notes: notes} | _] = errors(written)
      assert Enum.any?(notes, &(&1 =~ "of a rule of tier 1 and one of tier 0"))
      assert Enum.any?(notes, &(&1 =~ unquote(why)))

      # Left as it is, for the checker to have refused.
      assert {^written, _sources} = Decided.rewrite(written)
    end
  end

  test "a relation named as a condition's is refused" do
    {_title, rules, marks} = List.first(@shapes)

    written =
      program(
        @recursive <>
          rules <>
          """
          .decl site__decided7(s: symbol)
          site__decided7(s) :- clause(s, _).
          """,
        marks
      )

    assert [%Diagnostic{code: "H1115", message: message}] = errors(written)
    assert message =~ "`site__decided7` has a name that lowering `site` makes"
  end
end
