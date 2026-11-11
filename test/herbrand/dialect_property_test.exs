defmodule Herbrand.DialectPropertyTest do
  @moduledoc """
  The reference engine, the passes for inline relations and ranges, and
  FlowLog held to each other on generated programs that use floats,
  ranges, inline relations and the functions between numeric types
  (`Herbrand.Test.GenerateDialect`).

  Three answers are held equal: the reference engine's for the program
  as written, its answer for the program lowered for FlowLog, and
  FlowLog's for that. An inline relation's meaning is its rewriting, so
  the reference engine reads one through the pass, and a fourth answer
  holds the pass to something else: where every inline relation's rules
  stand alone, the program with `inline` taken off.

  FlowLog is held to the same programs where there is an engine
  (`Herbrand.FlowLog.DialectPropertyTest`, in the engine's host).
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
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

  defp errors(program),
    do: program |> Check.check() |> Enum.filter(&Herbrand.Diagnostic.error?/1)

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
    assert reads_inline.(:aggregate) > 15
    assert count.(&match?(%IR.Relation{fields: [%IR.Field{type: :f64} | _], mode: nil}, &1)) > 200
    assert count.(&match?(%IR.Fact{args: [%IR.Float{} | _]}, &1)) > 15

    # Both kinds of program: one whose inline relations all stand alone,
    # and one with a rule that needs its reader.
    with_inline = Enum.filter(made, &(inline.(&1.program) != []))
    assert Enum.count(with_inline, & &1.standalone?) > 40
    assert Enum.count(with_inline, &(not &1.standalone?)) > 40

    # Lowered, the programs reach every shape the range pass makes: the
    # numbers as facts, ends an atom holds, and ends that are computed.
    lowered = Enum.map(programs, &Pass.lower(&1, :flowlog))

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

  # Seed 967322 drew this program (shrunk here): `r3` had the rule
  # `r3(x, 1 bshl y) :- r0(x, y)` beside one that ranged over `r3`'s own
  # rows, so the program asked for every number from `-2^31` to zero.
  @tag timeout: 30_000
  test "a relation that ranges over its own rows holds no rule that is not small" do
    choices =
      [64, 174, 0, 0, 0, 0, 0, 0, 0, 0, 0, 74, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 230, 0] ++
        [0, 0, 0, 69, 0, 181, 65, 0, 201, 0, 0, 0, 122, 0, 0, 188, 0, 0, 0, 0, 71, 75] ++
        [0, 0, 0, 149, 0, 115, 244, 65, 176, 35]

    %{program: program, inputs: inputs} = GenerateDialect.build(choices)

    shifted =
      for %IR.Rule{heads: [%IR.Atom{relation: name, args: [_, %IR.BinOp{op: :bshl}]}]} <-
            program.statements,
          do: name

    assert shifted != []

    for %IR.Rule{heads: [%IR.Atom{relation: name}], body: body} <- program.statements,
        name in shifted do
      refute Enum.any?(IR.body_references(body), fn {_how, read} -> read == name end)
    end

    assert {:ok, rows} = Answers.reference(program, inputs)
    assert rows |> Map.values() |> Enum.map(&length/1) |> Enum.sum() < 1_000
  end

  property "a generated program checks, and lowered it checks and holds no range and no inline relation" do
    check all(%{program: program} <- GenerateDialect.program(), max_runs: runs(100)) do
      assert errors(program) == [], show(program)

      lowered = Pass.lower(program, :flowlog)
      assert Pass.used(lowered) == []
      assert errors(lowered) == [], show(program)
    end
  end

  property "the reference engine gives a program, its lowering and its plain form the same rows" do
    check all(
            %{program: program, inputs: inputs, standalone?: standalone?} <-
              GenerateDialect.program(),
            max_runs: runs(100)
          ) do
      direct = Answers.reference(program, inputs, check: false)
      assert match?({:ok, _rows}, direct), show(program)

      after_pass = program |> Pass.lower(:flowlog) |> Answers.reference(inputs, check: false)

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
      for solved <- [program, Pass.lower(program, :flowlog)] do
        assert Answers.reference(solved, inputs, check: false) ==
                 Answers.reference(solved, inputs, check: false, mode: :naive),
               "#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"
      end
    end
  end
end
