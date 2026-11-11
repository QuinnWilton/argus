defmodule Herbrand.ValuesPropertyTest do
  @moduledoc """
  The lowering of union values and lists held to the semantics on
  generated programs (`Herbrand.Test.GenerateValues`).

  The reference engine evaluates values from their definition: a term is
  the value it spells. So a program solved there as written, solved
  there again after `Herbrand.Pass.Constructors` with its ids read back
  (`Herbrand.Values.decode/2`), and solved by FlowLog after the pass,
  is three answers that must be one: the pass's meaning, the reference
  engine's `hash`, and FlowLog's, held to each other. The programs'
  inputs hold values too, which the reference engine reads as written
  and the other two are given as ids and constructor rows
  (`Herbrand.Values.encode/2`).
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Test.Engines
  alias Herbrand.Test.GenerateValues

  defp runs(default) do
    case System.get_env("HERBRAND_PROPERTY_RUNS") do
      nil -> default
      runs -> String.to_integer(runs)
    end
  end

  # FlowLog's text spells no value, so a failing program is shown as
  # its IR and as what it lowers to.
  defp show(program) do
    written =
      for statement <- program.statements,
          is_struct(statement, IR.Rule) or is_struct(statement, IR.Fact) or
            is_struct(statement, IR.Relation) do
        inspect(statement, limit: :infinity, printable_limit: :infinity)
      end

    lowered =
      case Engines.lowered(program) do
        {:ok, lowered, _boundary} -> Emit.emit(lowered)
        {:error, reason} -> inspect(reason)
      end

    Enum.join(written, "\n") <> "\nlowered:\n" <> lowered
  end

  defp errors(program),
    do: program |> Check.check() |> Enum.filter(&Herbrand.Diagnostic.error?/1)

  defp lowered_answer(program, inputs, opts \\ []) do
    {:ok, lowered, boundary} = Engines.lowered(program)

    with {:ok, inputs} <- Engines.given(inputs, boundary) do
      lowered
      |> Engines.reference(inputs, [check: false] ++ opts)
      |> Engines.decoded(boundary)
      |> Engines.written(program, [])
    end
  end

  test "generated programs build, match, negate and count values, across strata" do
    # The same programs on every run: the choices come from a fixed seed.
    :rand.seed(:exsss, {7, 8, 9})
    choices = fn -> for _ <- 1..500, do: :rand.uniform(256) - 1 end
    programs = for _ <- 1..300, do: GenerateValues.build(choices.()).program

    rules = fn program -> for %IR.Rule{} = rule <- program.statements, do: rule end
    count = fn pick -> Enum.count(programs, &Enum.any?(rules.(&1), pick)) end
    term? = fn args -> Enum.any?(args, &IR.term?/1) end

    builds = count.(fn rule -> term?.(hd(rule.heads).args) end)

    matches =
      count.(fn rule -> Enum.any?(rule.body, &(is_struct(&1, IR.Atom) and term?.(&1.args))) end)

    negates =
      count.(fn rule ->
        Enum.any?(
          rule.body,
          &match?(%IR.Not{literal: %IR.Atom{args: args}} when is_list(args), &1)
        ) and
          Enum.any?(rule.body, fn
            %IR.Not{literal: %IR.Atom{args: args}} -> term?.(args)
            _other -> false
          end)
      end)

    counts =
      count.(fn rule ->
        Enum.any?(rule.body, fn
          %IR.Compare{right: %IR.Aggregate{body: [%IR.Atom{args: args}]}} -> term?.(args)
          _other -> false
        end)
      end)

    compares =
      count.(fn rule ->
        Enum.any?(rule.body, fn
          %IR.Compare{op: :ne, right: right} -> IR.term?(right)
          _other -> false
        end)
      end)

    assert builds > 250
    assert matches > 180
    assert negates > 60
    assert counts > 40
    assert compares > 20

    # Constructors built at more than one level, which is what splits a
    # constructor's relation, and lattices beside values.
    split =
      Enum.count(programs, fn program ->
        {:ok, lowered, _boundary} = Engines.lowered(program)

        Enum.any?(lowered.statements, &match?(%IR.Relation{name: name} when is_binary(name), &1)) and
          Enum.any?(lowered.statements, fn
            %IR.Relation{name: name} -> name =~ ~r/__upto\d+$/ or name =~ ~r/__at\d+$/
            _other -> false
          end)
      end)

    assert split > 100

    lattices =
      Enum.count(programs, fn program ->
        Enum.any?(program.statements, fn
          %IR.Relation{fields: fields} ->
            Enum.any?(fields, &match?(%IR.Field{type: {:min, _}}, &1))

          _other ->
            false
        end)
      end)

    assert lattices > 60

    # Bounds of both kinds, reached and not: a solve past one answers
    # the bound, and one within it answers rows.
    bounded? = fn program, kind ->
      Enum.any?(program.statements, fn
        %IR.TypeDecl{type: {:list, _element, max}} when kind == :max -> max != nil
        %IR.TypeDecl{limit: limit} when kind == :limit -> limit != nil
        _other -> false
      end)
    end

    :rand.seed(:exsss, {7, 8, 9})
    solved = for _ <- 1..300, do: GenerateValues.build(choices.())

    for kind <- [:max, :limit] do
      answers =
        for made <- solved, bounded?.(made.program, kind) do
          Engines.reference(made.program, made.inputs, check: false)
        end

      assert length(answers) > 50
      assert Enum.count(answers, &match?({:bound, _}, &1)) > 10
      assert Enum.count(answers, &match?({:ok, _}, &1)) > 10
    end

    # Values an input gives: read, taken apart by a term, given as rows
    # of their constructors, and some lists past their type's bound.
    given? = &(&1 in ["in_v", "in_l"])

    assert count.(fn rule ->
             Enum.any?(IR.body_references(rule.body), fn {_how, name} -> given?.(name) end)
           end) > 250

    assert count.(fn rule ->
             Enum.any?(
               rule.body,
               &(is_struct(&1, IR.Atom) and given?.(&1.relation) and term?.(&1.args))
             )
           end) > 200

    encoded =
      for made <- solved do
        {:ok, _lowered, boundary} = Engines.lowered(made.program)

        with {:ok, rows} <- Engines.given(made.inputs, boundary) do
          for {name, rows} <- rows, String.ends_with?(name, "__given"), row <- rows, do: row
        end
      end

    assert Enum.count(encoded, &(is_list(&1) and length(&1) > 5)) > 150
    assert Enum.count(encoded, &match?({:bound, _type}, &1)) > 5
  end

  property "a generated program checks, and lowered it checks and holds no value" do
    check all(%{program: program} <- GenerateValues.program(), max_runs: runs(100)) do
      assert errors(program) == [], show(program)
      assert :constructors in Pass.used(program)

      {:ok, lowered, _boundary} = Engines.lowered(program)
      assert Pass.used(lowered) -- [:components] == []
      assert errors(lowered) == [], show(program)
    end
  end

  property "the reference engine gives a program and its lowering the same rows" do
    check all(
            %{program: program, inputs: inputs} <- GenerateValues.program(),
            max_runs: runs(100)
          ) do
      direct = Engines.reference(program, inputs, check: false)

      assert match?({:ok, _}, direct) or match?({:bound, _}, direct),
             "#{inspect(direct)}\n#{show(program)}"

      assert direct == lowered_answer(program, inputs),
             "#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"
    end
  end

  property "semi-naive evaluation equals naive evaluation, before lowering and after" do
    check all(
            %{program: program, inputs: inputs} <- GenerateValues.program(),
            max_runs: runs(100)
          ) do
      assert Engines.reference(program, inputs, check: false) ==
               Engines.reference(program, inputs, check: false, mode: :naive),
             "#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"

      assert lowered_answer(program, inputs) == lowered_answer(program, inputs, mode: :naive),
             "#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"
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
    check all(%{program: program, inputs: inputs} <- GenerateValues.program(), max_runs: runs(60)) do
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
