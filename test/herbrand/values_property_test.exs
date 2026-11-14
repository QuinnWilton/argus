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

  FlowLog is held to the same programs where there is an engine
  (`Herbrand.FlowLog.ValuesPropertyTest`, in the engine's host).
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.Check.Normal
  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Test.Answers
  alias Herbrand.Test.GenerateValues
  alias Herbrand.Test.Property

  defp runs(default), do: Property.runs(default)

  defp show(program), do: Property.show(program, :values)

  defp errors(program),
    do: program |> Check.check() |> Enum.filter(&Herbrand.Diagnostic.error?/1)

  defp lowered_answer(program, inputs, opts \\ []) do
    {:ok, lowered, boundary} = Answers.lowered(program)

    with {:ok, inputs} <- Answers.given(inputs, boundary) do
      lowered
      |> Answers.reference(inputs, [check: false] ++ opts)
      |> Answers.decoded(boundary)
      |> Answers.written(program, [])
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

    aparts =
      count.(fn rule ->
        Enum.any?(rule.body, fn
          %IR.Compare{op: :ne, left: left, right: right} ->
            Herbrand.Check.Normal.apart?(left, right)

          _other ->
            false
        end)
      end)

    assert aparts > 20
    assert builds > 250
    assert matches > 180
    assert negates > 60
    assert counts > 40
    assert compares > 20

    # Constructors built at more than one level, which is what splits a
    # constructor's relation, and lattices beside values.
    split =
      Enum.count(programs, fn program ->
        {:ok, lowered, _boundary} = Answers.lowered(program)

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
          Answers.reference(made.program, made.inputs, check: false)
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
        {:ok, _lowered, boundary} = Answers.lowered(made.program)

        with {:ok, rows} <- Answers.given(made.inputs, boundary) do
          for {name, rows} <- rows, String.ends_with?(name, "__given"), row <- rows, do: row
        end
      end

    assert Enum.count(encoded, &(is_list(&1) and length(&1) > 5)) > 150
    assert Enum.count(encoded, &match?({:bound, _type}, &1)) > 5

    # Terms a rule writes and only compares, in each place one stands:
    # a term of constants as a positive, a negated or a counted atom's
    # argument, and a term that is no pattern on a side of `!=`, of
    # constants or computed.
    constant? = &(IR.term?(&1) and not is_struct(&1, IR.Nil) and Normal.ground?(&1))
    holds? = fn args -> Enum.any?(args, constant?) end

    assert count.(fn rule ->
             Enum.any?(rule.body, &(is_struct(&1, IR.Atom) and holds?.(&1.args)))
           end) > 150

    assert count.(fn rule ->
             Enum.any?(
               rule.body,
               &match?(%IR.Not{literal: %IR.Atom{args: args}} when is_list(args), &1)
             ) and
               Enum.any?(rule.body, fn
                 %IR.Not{literal: %IR.Atom{args: args}} -> holds?.(args)
                 _other -> false
               end)
           end) > 60

    assert count.(fn rule ->
             Enum.any?(rule.body, fn
               %IR.Compare{right: %IR.Aggregate{body: [%IR.Atom{args: args}]}} -> holds?.(args)
               _other -> false
             end)
           end) > 40

    differs = fn pick ->
      count.(fn rule ->
        Enum.any?(rule.body, fn
          %IR.Compare{op: :ne, left: left, right: right} ->
            not Normal.apart?(left, right) and IR.term?(right) and
              not is_struct(right, IR.Nil) and pick.(left, right)

          _other ->
            false
        end)
      end)
    end

    assert differs.(fn _left, right -> Normal.ground?(right) end) > 60
    assert differs.(fn _left, right -> not Normal.ground?(right) end) > 60
    assert differs.(fn left, _right -> IR.term?(left) end) > 20
  end

  property "a generated program checks, and lowered it checks and holds no value" do
    check all(%{program: program} <- GenerateValues.program(), max_runs: runs(100)) do
      assert errors(program) == [], show(program)
      assert :constructors in Pass.used(program)

      {:ok, lowered, _boundary} = Answers.lowered(program)
      assert Pass.used(lowered) -- [:components] == []
      assert errors(lowered) == [], show(program)
    end
  end

  property "an input's values are encoded the same with each value's id kept and without" do
    check all(
            %{program: program, inputs: inputs} <- GenerateValues.program(),
            max_runs: runs(100)
          ) do
      {:ok, _lowered, boundary} = Answers.lowered(program)

      # Every row twice over, and the relations' rows in two orders: a
      # value is met again in its own relation and in another's.
      doubled = Map.new(inputs, fn {name, rows} -> {name, rows ++ Enum.reverse(rows)} end)

      for rows <- [inputs, doubled] do
        plain = Herbrand.Values.encode(rows, boundary, memo: false)
        assert Herbrand.Values.encode(rows, boundary) == plain, show(program)
        assert Herbrand.Values.encode(rows, boundary, memo: true) == plain, show(program)
      end
    end
  end

  property "the reference engine gives a program and its lowering the same rows" do
    check all(
            %{program: program, inputs: inputs} <- GenerateValues.program(),
            max_runs: runs(100)
          ) do
      direct = Answers.reference(program, inputs, check: false)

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
      assert Answers.reference(program, inputs, check: false) ==
               Answers.reference(program, inputs, check: false, mode: :naive),
             "#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"

      assert lowered_answer(program, inputs) == lowered_answer(program, inputs, mode: :naive),
             "#{show(program)}\ninputs: #{inspect(inputs, limit: :infinity)}"
    end
  end
end
