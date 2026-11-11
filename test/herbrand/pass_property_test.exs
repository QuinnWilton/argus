defmodule Herbrand.PassPropertyTest do
  @moduledoc """
  The lowering passes held to the semantics on generated programs that
  use witness columns and preferences
  (`Herbrand.Test.Generate.featured/0`).

  The reference engine evaluates both features from their definitions,
  so a program solved there as written and solved again after
  `Herbrand.Pass.lower/2` is the passes' meaning held to the
  definition's. FlowLog, which holds neither feature, solves the lowered
  program and must give the same rows.

  FlowLog is held to the same programs where there is an engine
  (`Herbrand.FlowLog.PassPropertyTest`, in the engine's host).
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Test.Answers
  alias Herbrand.Test.Generate
  alias Herbrand.Test.Property

  defp runs(default), do: Property.runs(default)

  defp show(program), do: Property.show(program, :featured)

  defp errors(program),
    do: program |> Check.check() |> Enum.filter(&Herbrand.Diagnostic.error?/1)

  defp statements(%IR.Program{statements: statements}) do
    Enum.flat_map(statements, fn
      %IR.Component{body: body} -> body
      statement -> [statement]
    end)
  end

  test "generated programs use both features, in the shapes the passes take apart" do
    # The same programs on every run: the choices come from a fixed seed.
    :rand.seed(:exsss, {4, 5, 6})
    choices = fn count -> for _ <- 1..count, do: :rand.uniform(256) - 1 end
    programs = for _ <- 1..300, do: Generate.build_featured(choices.(400), choices.(160)).program

    count = fn pick -> Enum.count(programs, &Enum.any?(statements(&1), pick)) end
    witness? = &match?(%IR.Field{type: {:witness, _}}, &1)

    assert count.(&match?(%IR.Relation{prefer: [_ | _]}, &1)) > 50
    assert count.(&match?(%IR.Relation{prefer: []}, &1)) > 10
    assert count.(&match?(%IR.Rule{tier: 2}, &1)) > 30
    assert count.(&(is_struct(&1, IR.Relation) and Enum.any?(&1.fields, witness?))) > 80
    assert count.(&(is_struct(&1, IR.Relation) and Enum.count(&1.fields, witness?) == 2)) > 20

    # A witness relation's recursive rule names its own relation first,
    # and carries a witness when a variable `w<n>` reads one.
    recursive? = fn
      %IR.Rule{heads: [%IR.Atom{relation: "w" <> _ = name}], body: [%IR.Atom{relation: name} | _]} ->
        true

      _other ->
        false
    end

    carries? = fn rule ->
      recursive?.(rule) and
        Enum.any?(hd(rule.body).args, &match?(%IR.Var{name: "w" <> _}, &1))
    end

    assert count.(recursive?) > 40
    assert count.(carries?) > 20

    in_component =
      Enum.count(programs, fn program ->
        Enum.any?(program.statements, fn
          %IR.Component{body: body} ->
            Enum.any?(body, fn
              %IR.Relation{prefer: by, fields: fields} -> by != nil or Enum.any?(fields, witness?)
              _other -> false
            end)

          _other ->
            false
        end)
      end)

    assert in_component > 30

    # A limit on a relation with witnesses and on one with a preference:
    # each is counted where the lowered program holds its rows.
    limited = fn pick ->
      Enum.count(programs, fn program ->
        all = statements(program)
        limits = for %IR.Limit{relation: name} <- all, do: name
        Enum.any?(all, &(is_struct(&1, IR.Relation) and &1.name in limits and pick.(&1)))
      end)
    end

    assert limited.(&Enum.any?(&1.fields, witness?)) > 10
    assert limited.(&(&1.prefer != nil)) > 10
  end

  property "a generated program checks, and lowered it checks and uses neither feature" do
    check all(%{program: program} <- Generate.featured(), max_runs: runs(100)) do
      assert errors(program) == [], show(program)
      assert Pass.used(program) -- [:components] != []

      lowered = Pass.lower(program, :flowlog)
      assert Pass.used(lowered) -- [:components] == []
      assert errors(lowered) == [], show(program)
    end
  end

  property "the reference engine gives a program and its lowering the same rows" do
    check all(%{program: program, inputs: inputs} <- Generate.featured(), max_runs: runs(100)) do
      lowered = Pass.lower(program, :flowlog)
      direct = Answers.reference(program, inputs, check: false)

      assert not match?({:error, _}, direct), show(program)

      after_pass =
        lowered |> Answers.reference(inputs, check: false) |> Answers.written(program, [])

      assert direct == after_pass,
             "#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"
    end
  end

  property "semi-naive evaluation equals naive evaluation, before lowering and after" do
    check all(%{program: program, inputs: inputs} <- Generate.featured(), max_runs: runs(100)) do
      lowered = Pass.lower(program, :flowlog)

      for solved <- [program, lowered] do
        assert Answers.reference(solved, inputs, check: false) ==
                 Answers.reference(solved, inputs, check: false, mode: :naive),
               "#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"
      end
    end
  end
end
