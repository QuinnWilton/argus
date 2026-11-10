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
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Test.Engines
  alias Herbrand.Test.Generate

  defp runs(default) do
    case System.get_env("HERBRAND_PROPERTY_RUNS") do
      nil -> default
      runs -> String.to_integer(runs)
    end
  end

  # A featured program as text a reader can run: FlowLog's text does not
  # spell the features, so the lowered program is shown with what was
  # lowered.
  defp show(program) do
    marks =
      for statement <- program.statements, line <- marks(statement), do: line

    Enum.join(marks, "\n") <> "\nlowered:\n" <> Emit.emit(Pass.lower(program, :flowlog))
  end

  defp marks(%IR.Component{body: body}), do: Enum.flat_map(body, &marks/1)

  defp marks(%IR.Relation{name: name, fields: fields, prefer: by}) do
    witnesses = for %IR.Field{name: field, type: {:witness, _}} <- fields, do: field

    if(by, do: ["#{name} prefers by #{inspect(by)}"], else: []) ++
      if witnesses == [], do: [], else: ["#{name} has witnesses #{inspect(witnesses)}"]
  end

  defp marks(%IR.Rule{heads: [head | _], tier: tier}) when tier > 0,
    do: ["a rule of #{head.relation} is in tier #{tier}"]

  defp marks(_other), do: []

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
      direct = Engines.reference(program, inputs, check: false)

      assert not match?({:error, _}, direct), show(program)

      after_pass =
        lowered |> Engines.reference(inputs, check: false) |> Engines.written(program, [])

      assert direct == after_pass,
             "#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"
    end
  end

  property "semi-naive evaluation equals naive evaluation, before lowering and after" do
    check all(%{program: program, inputs: inputs} <- Generate.featured(), max_runs: runs(100)) do
      lowered = Pass.lower(program, :flowlog)

      for solved <- [program, lowered] do
        assert Engines.reference(solved, inputs, check: false) ==
                 Engines.reference(solved, inputs, check: false, mode: :naive),
               "#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"
      end
    end
  end

  # Each run starts an engine of its own (see the reference property's
  # note on its timeout).
  @flowlog_timeout 600_000 +
                     500 * String.to_integer(System.get_env("HERBRAND_PROPERTY_RUNS", "0"))

  @tag :flowlog
  @tag :tmp_dir
  @tag timeout: @flowlog_timeout
  property "FlowLog gives the lowered program the rows the definition gives", %{tmp_dir: dir} do
    check all(%{program: program, inputs: inputs} <- Generate.featured(), max_runs: runs(60)) do
      run = Path.join(dir, Integer.to_string(System.unique_integer([:positive])))
      reference = Engines.reference(program, inputs, check: false)
      flowlog = Engines.flowlog(program, inputs, run, timeout: 30_000)
      File.rm_rf!(run)

      assert reference == flowlog,
             """
             #{show(program)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """
    end
  end
end
