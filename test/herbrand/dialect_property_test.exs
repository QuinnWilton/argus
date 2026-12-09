defmodule Herbrand.DialectPropertyTest do
  @moduledoc """
  The reference engine, the passes for inline relations and ranges, and
  FlowLog held to each other on generated programs that use floats,
  ranges, inline relations and the functions between numeric types
  (`Herbrand.Test.GenerateDialect`).

  Three answers are held equal: the reference engine's for the program
  as written, its answer for the program lowered for FlowLog, and
  FlowLog's for that. The reference engine reads an inline relation
  from its definition and through no pass
  (`Herbrand.Reference.Inline`), so the first two hold
  `Herbrand.Pass.Inline` to it. A fourth answer holds that reading
  itself: where every inline relation's rules stand alone, the program
  with `inline` taken off.

  FlowLog is held to the same programs where there is an engine
  (`Herbrand.FlowLog.DialectPropertyTest`, in the engine's host).
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Test.Answers
  alias Herbrand.Test.GenerateDialect
  alias Herbrand.Test.Property

  defp runs(default), do: Property.runs(default)

  defp show(program), do: Property.show(program, :dialect)

  # The program with `inline` taken off every relation.
  defp plain(%IR.Program{statements: statements} = program) do
    statements =
      Enum.map(statements, fn
        %IR.Relation{} = relation -> %{relation | inline: false}
        other -> other
      end)

    %{program | statements: statements}
  end

  test "generated programs use what they are for, in the shapes the passes take apart" do
    # The same programs on every run: the choices come from a fixed seed.
    :rand.seed(:exsss, {7, 8, 9})
    choices = fn -> for _ <- 1..240, do: :rand.uniform(256) - 1 end
    made = for _ <- 1..400, do: GenerateDialect.build(choices.())
    programs = Enum.map(made, & &1.program)
    count = fn pick -> Enum.count(programs, &Enum.any?(&1.statements, pick)) end

    range? = fn
      %IR.Compare{op: :eq, left: %IR.Call{name: "range"}} -> true
      %IR.Compare{op: :eq, right: %IR.Call{name: "range"}} -> true
      _other -> false
    end

    rule? = fn pick -> &(is_struct(&1, IR.Rule) and pick.(&1)) end

    inline = fn program ->
      for %IR.Relation{name: n, inline: true} <- program.statements, do: n
    end

    reads_inline = fn how ->
      Enum.count(programs, fn program ->
        names = inline.(program)

        Enum.any?(program.statements, fn
          %IR.Rule{heads: [head], body: body} ->
            head.relation not in names and
              Enum.any?(IR.body_references(body), fn {h, name} -> h == how and name in names end)

          _other ->
            false
        end)
      end)
    end

    assert count.(rule?.(&Enum.any?(&1.body, range?))) > 200
    assert count.(rule?.(&(Enum.count(&1.body, range?) == 2))) > 20
    assert count.(&match?(%IR.Relation{inline: true}, &1)) > 200
    assert reads_inline.(:positive) > 100
    assert reads_inline.(:negative) > 15

    # A negation of a relation that only tests is read with nothing
    # computed: the relation is gone from the lowered program.
    negated_tests =
      Enum.count(programs, fn program ->
        lowered = Pass.lower(Herbrand.TestCheck.check!(program), [:constructors, :range]).program
        kept = for %IR.Relation{name: name} <- lowered.statements, do: name

        Enum.any?(program.statements, fn
          %IR.Rule{body: body} ->
            Enum.any?(IR.body_references(body), fn {how, name} ->
              how == :negative and name in inline.(program) and name not in kept
            end)

          _other ->
            false
        end)
      end)

    assert negated_tests > 15

    # A column of an inline relation that only some groups have, left unread.
    assert count.(
             rule?.(fn rule ->
               Enum.any?(rule.body, &match?(%IR.Compare{right: %IR.Aggregate{op: :max}}, &1)) and
                 match?(%IR.Rule{heads: [%IR.Atom{relation: "q" <> _}]}, rule)
             end)
           ) > 20

    assert count.(
             &match?(
               %IR.Rule{heads: [%IR.Atom{relation: "q" <> _, args: [_, %IR.Aggregate{}]}]},
               &1
             )
           ) > 20

    assert reads_inline.(:aggregate) > 8

    # A reader that has nothing bound in either column of an inline
    # relation whose rule holds one variable in both and names it in no
    # literal: the reading that holds a `_` to nothing, and a variable
    # nothing gives a value to nothing either.
    loose_read =
      Enum.count(programs, fn program ->
        twice =
          for %IR.Rule{heads: [%IR.Atom{relation: "q" <> _ = name, args: [first, same]}]} = rule <-
                program.statements,
              is_struct(same, IR.Var),
              first == same,
              same.name not in Enum.flat_map(rule.body, &IR.variables/1),
              do: name

        Enum.any?(program.statements, fn
          %IR.Rule{heads: [%IR.Atom{args: held}], body: [_source, %IR.Atom{} = read]} ->
            read.relation in twice and
              Enum.all?(read.args, &(is_struct(&1, IR.Wildcard) or is_struct(&1, IR.Var))) and
              not Enum.any?(read.args, &(&1 in held))

          _other ->
            false
        end)
      end)

    assert loose_read > 15

    # The same reading where the head's first column is a cast of the
    # variable: a `_` against a value that always has one reads nothing.
    cast_read =
      Enum.count(programs, fn program ->
        cast =
          for %IR.Rule{
                heads: [%IR.Atom{relation: "q" <> _ = name, args: [%IR.Cast{expr: same}, same]}]
              } <-
                program.statements,
              do: name

        Enum.any?(program.statements, fn
          %IR.Rule{body: [_source, %IR.Atom{relation: read, args: [%IR.Wildcard{}, _]}]} ->
            read in cast

          _other ->
            false
        end)
      end)

    assert cast_read > 8
    assert count.(&match?(%IR.Relation{fields: [%IR.Field{type: :f64} | _], mode: nil}, &1)) > 200
    assert count.(&match?(%IR.Fact{args: [%IR.Float{} | _]}, &1)) > 15

    # Both kinds of program: one whose inline relations all stand alone,
    # and one with a rule that needs its reader.
    with_inline = Enum.filter(made, &(inline.(&1.program) != []))
    assert Enum.count(with_inline, & &1.standalone?) > 40
    assert Enum.count(with_inline, &(not &1.standalone?)) > 40

    # Lowered, the programs reach every shape the range pass makes: the
    # numbers as facts, ends an atom holds, and ends that are computed.
    lowered = Enum.map(programs, &Pass.lower(Herbrand.TestCheck.check!(&1), :flowlog).program)

    made? = fn suffix ->
      &(match?(%IR.Relation{name: "herbrand__range" <> rest} when rest != "", &1) and
          String.ends_with?(&1.name, suffix))
    end

    assert Enum.count(lowered, &Enum.any?(&1.statements, made?.("__site"))) > 40
    assert Enum.count(lowered, &Enum.any?(&1.statements, made?.("__demand"))) > 150

    assert Enum.count(lowered, fn program ->
             Enum.any?(
               program.statements,
               &match?(%IR.Fact{relation: "herbrand__range" <> _}, &1)
             )
           end) > 60
  end

  # Seed 967322 once drew a program whose `r3` had the rule
  # `r3(x, 1 bshl y) :- r0(x, y)` beside one that ranged over `r3`'s own
  # rows, so the program asked for every number from `-2^31` to zero.
  @tag timeout: 60_000
  test "a relation that ranges over its own rows holds no rule that is not small" do
    :rand.seed(:exsss, {7, 8, 9})
    choices = fn -> for _ <- 1..240, do: :rand.uniform(256) - 1 end
    made = for _ <- 1..400, do: GenerateDialect.build(choices.())

    shifted = fn program ->
      for %IR.Rule{heads: [%IR.Atom{relation: name, args: [_, %IR.BinOp{op: :bshl}]}]} <-
            program.statements,
          do: name
    end

    assert Enum.count(made, &(shifted.(&1.program) != [])) > 3

    for %{program: program} <- made,
        names = shifted.(program),
        %IR.Rule{heads: [%IR.Atom{relation: name}], body: body} <- program.statements,
        name in names do
      refute Enum.any?(IR.body_references(body), fn {_how, read} -> read == name end)
    end
  end

  property "the reference engine gives a program, its lowering and its plain form the same rows" do
    check all(
            %{program: program, inputs: inputs, standalone?: standalone?} <-
              GenerateDialect.program(),
            # Enough that a fault in the rarer readings is met at most seeds: an
            # inline fact read with a constant, a column left unread.
            max_runs: runs(300)
          ) do
      direct = Answers.reference(program, inputs, check: false)
      assert match?({:ok, _rows}, direct), show(program)

      after_pass =
        Pass.lower(Herbrand.TestCheck.check!(program), :flowlog).program
        |> Answers.reference(inputs, check: false)

      assert direct == after_pass,
             "#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"

      if standalone? do
        assert direct == Answers.reference(plain(program), inputs, check: false),
               "with `inline` taken off:\n#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"
      end
    end
  end

  property "semi-naive evaluation equals naive evaluation, before lowering and after" do
    check all(
            %{program: program, inputs: inputs} <- GenerateDialect.program(),
            max_runs: runs(60)
          ) do
      for solved <- [program, Pass.lower(Herbrand.TestCheck.check!(program), :flowlog).program] do
        assert Answers.reference(solved, inputs, check: false) ==
                 Answers.reference(solved, inputs, check: false, mode: :naive),
               "#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"
      end
    end
  end
end
