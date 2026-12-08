defmodule Herbrand.WideningPropertyTest do
  @moduledoc """
  Integers of two types (`docs/herbrand/semantics.md`,
  `integer.widening` and `convert.to-integer`), held on the reference
  engine and through the passes:

    * where two types meet nothing is lost: a value is the same number
      at the type that holds both, in a head's column, under `as` and
      under the conversion to that type;
    * a conversion has a value exactly where its type holds the number;
    * a program over columns of several types derives what the same
      program derives with every column an `int64`, where no number of
      it leaves a type;
    * a generated program checks, its two modes agree, and it derives
      the same rows lowered for an engine that holds any of its
      features, the widening written out as conversions among them.

  FlowLog is held to the same programs where there is an engine
  (`Herbrand.FlowLog.WideningPropertyTest`, in the engine's host).
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check.Types
  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Reference
  alias Herbrand.Reference.Value
  alias Herbrand.Test.Answers
  alias Herbrand.Test.GenerateWidths
  alias Herbrand.Test.Invariants
  alias Herbrand.Test.Property
  alias Herbrand.Typing

  @integers GenerateWidths.integers()

  # A number of `type`: its ends, the numbers beside them, and any
  # between.
  defp number(type) do
    {low, high} = Value.range(type)

    one_of([
      member_of(
        Enum.uniq([low, low + 1, -1, 0, 1, high - 1, high] |> Enum.filter(&(&1 in low..high)))
      ),
      integer(low..high)
    ])
  end

  # Some numbers of `type`, each once. Half the draws are of a type's
  # few ends, so a list is given many tries to find another number: the
  # ten StreamData gives run out in a run of some thousands.
  defp numbers(type),
    do: uniq_list_of(number(type), min_length: 1, max_length: 8, max_tries: 100)

  defp solve(text, inputs) do
    Reference.solve(Herbrand.TestCheck.check!(Answers.parse(text)), inputs)
  end

  describe "where two types meet" do
    property "an integer is the same number in a column of any type that holds its own" do
      check all(
              from <- member_of(@integers),
              to <- member_of(Enum.filter(@integers, &(Types.holding(from, &1) == &1))),
              values <- numbers(from)
            ) do
        text = """
        .decl n(x: #{from}) mutable
        .input n
        .decl head(x: #{to})
        .output head
        head(x) :- n(x).
        .decl cast(x: #{to})
        .output cast
        cast(as(x, #{to})) :- n(x).
        .decl converted(x: #{to})
        .output converted
        converted(to_#{to}(x)) :- n(x).
        .decl equal(x: #{from})
        .output equal
        equal(x) :- n(x), as(x, #{to}) = x.
        """

        rows = values |> Enum.map(&[&1]) |> Enum.sort()

        assert solve(text, %{"n" => rows}) ==
                 {:ok, %{"head" => rows, "cast" => rows, "converted" => rows, "equal" => rows}}
      end
    end

    property "two numbers of two types compare, add and order as the numbers they are" do
      check all(
              a <- member_of(@integers),
              b <- member_of(Enum.filter(@integers, &(Types.holding(a, &1) != nil))),
              wide = Types.holding(a, b),
              x <- number(a),
              y <- number(b)
            ) do
        text = """
        .decl l(x: #{a}) mutable
        .input l
        .decl r(y: #{b}) mutable
        .input r
        .decl less()
        .output less
        less() :- l(x), r(y), x < y.
        .decl same()
        .output same
        same() :- l(x), r(y), x = y.
        .decl total(s: #{wide})
        .output total
        total(x + y) :- l(x), r(y).
        .decl lower(m: #{wide})
        .output lower
        lower(min(x, y)) :- l(x), r(y).
        """

        assert {:ok, answer} = solve(text, %{"l" => [[x]], "r" => [[y]]})

        assert answer["less"] == if(x < y, do: [[]], else: [])
        assert answer["same"] == if(x == y, do: [[]], else: [])
        # The sum is at the type the two meet at, and has no value past it.
        assert answer["total"] == if(Value.fits?(x + y, wide), do: [[x + y]], else: [])
        assert answer["lower"] == [[min(x, y)]]
      end
    end
  end

  describe "a conversion" do
    property "has a value exactly where its type holds the number, and is that number" do
      check all(
              from <- member_of(@integers),
              to <- member_of(@integers),
              values <- numbers(from)
            ) do
        text = """
        .decl n(x: #{from}) mutable
        .input n
        .decl converted(x: #{from}, y: #{to})
        .output converted
        converted(x, to_#{to}(x)) :- n(x).
        .decl held(x: #{from})
        .output held
        held(x) :- n(x), to_#{to}(x) = to_#{to}(x).
        """

        held = values |> Enum.filter(&Value.fits?(&1, to)) |> Enum.sort()

        assert solve(text, %{"n" => Enum.map(values, &[&1])}) ==
                 {:ok,
                  %{"converted" => Enum.map(held, &[&1, &1]), "held" => Enum.map(held, &[&1])}}
      end
    end
  end

  describe "generated programs over several integer types" do
    # The places of an elaborated program where integers of two types
    # still meet with no cast between them: the two operands of an
    # operator, the two sides of a comparison, and a head's value beside
    # its column. A reader after the checker computes each at one type
    # (`Herbrand.Typing`), so there is none.
    defp mixed(%IR.Program{statements: statements} = program) do
      ctx = Typing.context(program)

      for %IR.Rule{heads: heads, body: body} <- statements,
          env = Typing.variables(heads ++ body, ctx),
          place <- places(heads, body, ctx),
          [_, _ | _] <-
            [
              place
              |> Enum.map(&integer_type(&1, env, ctx))
              |> Enum.reject(&is_nil/1)
              |> Enum.uniq()
            ],
          do: place
    end

    # The casts of a program that name an integer a type of another
    # width.
    defp widening_casts(%IR.Program{statements: statements} = program) do
      ctx = Typing.context(program)

      for %IR.Rule{heads: heads, body: body} <- statements,
          env = Typing.variables(heads ++ body, ctx),
          %IR.Cast{expr: inner, type: type} = cast <- Enum.flat_map(heads ++ body, &casts/1),
          held = integer_type(inner, env, ctx),
          held != nil and held != integer_type({:type, type}, env, ctx),
          do: cast
    end

    defp casts(%IR.Atom{args: args}), do: Enum.flat_map(args, &casts/1)
    defp casts(%IR.Not{literal: literal}), do: casts(literal)
    defp casts(%IR.Compare{left: left, right: right}), do: casts(left) ++ casts(right)

    defp casts(%IR.Aggregate{target: target, body: body}),
      do: if(target, do: casts(target), else: []) ++ Enum.flat_map(body, &casts/1)

    defp casts(%IR.Cast{expr: inner} = cast), do: [cast | casts(inner)]
    defp casts(%_{} = value), do: value |> IR.parts() |> Enum.flat_map(&casts/1)

    defp places(heads, body, ctx) do
      columns =
        for %IR.Atom{relation: relation, args: args} <- heads,
            {arg, type} <- Typing.placed(relation, args, ctx),
            do: [arg, {:type, type}]

      columns ++ Enum.flat_map(heads ++ body, &operations/1)
    end

    defp operations(%IR.Atom{args: args}), do: Enum.flat_map(args, &operations/1)
    defp operations(%IR.Not{literal: literal}), do: operations(literal)

    defp operations(%IR.Compare{left: left, right: right}),
      do: [[left, right] | operations(left) ++ operations(right)]

    defp operations(%IR.BinOp{left: left, right: right}),
      do: [[left, right] | operations(left) ++ operations(right)]

    defp operations(%IR.Call{name: name, args: args}) when name in ~w[min max],
      do: [args | Enum.flat_map(args, &operations/1)]

    defp operations(%IR.Aggregate{target: target, body: body}),
      do: if(target, do: operations(target), else: []) ++ Enum.flat_map(body, &operations/1)

    defp operations(%_{} = value), do: value |> IR.parts() |> Enum.flat_map(&operations/1)

    defp integer_type({:type, type}, _env, ctx),
      do: whole(Typing.primitive(Typing.canonical(type, ctx), ctx))

    defp integer_type(value, env, ctx),
      do: whole(Typing.primitive(Typing.type_of(value, env, ctx), ctx))

    defp whole(type), do: if(Types.integer?(type), do: type)

    defp shown(%{program: program, inputs: inputs}),
      do: Property.show(program, :dialect) <> "\ninputs: " <> inspect(inputs, limit: :infinity)

    property "derive what they derive with every column an int64, where no number leaves a type" do
      check all(
              %{program: program, wide: wide, inputs: inputs} = made <-
                GenerateWidths.program(small: true),
              max_runs: Property.runs(150)
            ) do
        assert {:ok, mixed} = Answers.reference(program, inputs), shown(made)
        assert Answers.reference(wide, inputs) == {:ok, mixed}, shown(made)
      end
    end

    property "check, agree in both modes, and derive the same rows however they are lowered" do
      check all(
              %{program: program, inputs: inputs} = made <- GenerateWidths.program(),
              max_runs: Property.runs(150)
            ) do
        elaborated = Herbrand.TestCheck.check!(program)
        assert mixed(elaborated.program) == [], shown(made)
        assert {:ok, answer} = Reference.solve(elaborated, inputs), shown(made)
        assert Reference.solve(elaborated, inputs, mode: :naive) == {:ok, answer}, shown(made)

        # Each feature the program uses lowered alone, and all of them.
        # A widening is lowered in a program whose inline relations
        # are written in (`Herbrand.Pass.Widen`).
        used = Pass.used(elaborated)

        alone =
          for feature <- used,
              do: used -- if(feature == :widening, do: [:widening, :inline], else: [feature])

        for held <- [[] | alone] do
          lowered = Pass.lower(elaborated, held)
          assert Pass.used(lowered.program) -- held == [], shown(made)

          # An engine that does not hold a widening is given none: no
          # cast of its program changes an integer's width.
          if :widening not in held,
            do: assert(widening_casts(lowered.program) == [], shown(made))

          assert Answers.reference(lowered, inputs) == {:ok, answer},
                 "held #{inspect(held)}\n" <> shown(made)
        end
      end
    end

    property "with an inline relation's column retyped are refused with a code, or run" do
      table = Invariants.codes()

      check all(
              %{program: program, inputs: inputs} = made <- GenerateWidths.program(),
              pick <- integer(0..10_000),
              max_runs: Property.runs(150)
            ) do
        with {:ok, what, mutant} <- GenerateWidths.retyped(program, pick) do
          shown = fn -> what <> "\n" <> shown(%{made | program: mutant}) end

          case Invariants.refusal(mutant, table) do
            {:refused, _codes} -> :ok
            :accepted -> Invariants.mutant_runs!(mutant, inputs, shown)
          end
        end
      end
    end

    test "read an inline relation in many programs, at another width when a column is retyped" do
      programs = Property.draw(GenerateWidths.program(), 200)
      table = Invariants.codes()

      verdicts =
        for {%{program: program}, pick} <- Enum.with_index(programs),
            {:ok, _what, mutant} <- [GenerateWidths.retyped(program, pick)],
            do: Invariants.refusal(mutant, table)

      strict = Enum.count(verdicts, &match?({:refused, ["H0401" | _]}, &1))

      # Far under what the generator gives: that the property above is
      # of inline relations, and that a reader of another width than a
      # column's is what a retyped column mostly makes.
      assert length(verdicts) > 60
      assert strict > 20
    end

    test "meet two types in most programs, and convert in many" do
      programs = Property.draw(GenerateWidths.program(), 200)

      widened =
        Enum.count(programs, fn %{program: program} ->
          Pass.Widen.used?(Herbrand.TestCheck.check!(program).program)
        end)

      converted = Enum.count(programs, fn %{program: program} -> converts?(program) end)

      # Far under what the generator gives (about nine programs in ten
      # widen, one in three converts): the test is that the properties
      # above are not vacuous, not a measure of the generator.
      assert widened > 100
      assert converted > 20
    end
  end

  # Whether a conversion function stands anywhere in the program. Read
  # from the terms, not from `inspect/1`: the count taken from its text
  # was half as large on Elixir 1.19 as on 1.20.
  defp converts?(%{name: "to_" <> _}), do: true
  defp converts?(%_{} = struct), do: struct |> Map.from_struct() |> converts?()
  defp converts?(map) when is_map(map), do: Enum.any?(map, fn {_, v} -> converts?(v) end)
  defp converts?(list) when is_list(list), do: Enum.any?(list, &converts?/1)
  defp converts?(tuple) when is_tuple(tuple), do: tuple |> Tuple.to_list() |> converts?()
  defp converts?(_other), do: false
end
