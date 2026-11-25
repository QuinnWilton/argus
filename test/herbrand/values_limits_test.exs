defmodule Herbrand.ValuesLimitsTest do
  @moduledoc """
  A limit in a program that holds values as ids
  (`docs/herbrand/semantics.md`, "Bounds"): a stop of the lowered
  program is read back as the written program's limit or as a type's
  bound (`Herbrand.FlowLog.answer/2`). The reference engine solves the
  lowered programs here in an engine's place
  (`Herbrand.Test.Answers.hosted/3`).

  The answer is held in the three places a limit sits
  (`Herbrand.Test.LimitCases`) and on generated programs that all hold
  something to a number: the definition's answer, and nothing else.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.FlowLog
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Test.Answers
  alias Herbrand.Test.GenerateValues
  alias Herbrand.Test.LimitCases
  alias Herbrand.Test.Property

  defmodule Turns do
    @moduledoc false
    use Herbrand.Rules

    type where :: at(site: symbol)

    input seed(where: where)
    relation odd(where: where)
    relation even(where: where)
    output even
    limit odd, 5
    limit even, 5

    rule even(w), do: seed(w)
    rule odd(w), do: even(w)
    rule even(w), do: odd(w)
  end

  defmodule Records do
    @moduledoc false
    use Herbrand.Rules

    type names :: list(symbol)
    type rec :: record(n: number, held: names)

    input seen(s: symbol)
    relation made(s: symbol, r: rec)
    limit made, 1
    relation out(s: symbol)
    output out

    rule made(s, {1, [s]}), do: seen(s)
    rule out(s), do: made(s, _)
  end

  # The record as `Records` has it, reached through a name of a name of
  # it.
  defmodule Renamed do
    @moduledoc false
    use Herbrand.Rules

    type names :: list(symbol)
    type rec :: record(n: number, held: names)
    type pair :: rec
    type held :: pair

    input seen(s: symbol)
    relation made(s: symbol, r: held)
    limit made, 1
    relation out(s: symbol)
    output out

    rule made(s, {1, [s]}), do: seen(s)
    rule out(s), do: made(s, _)
  end

  describe "a limit, wherever it sits" do
    for name <- LimitCases.names() do
      test "is the limit where the definition passes it: #{name}" do
        name = unquote(name)
        program = LimitCases.program(name)
        inputs = LimitCases.past(name)

        assert Answers.reference(program, inputs) == LimitCases.passed(name)

        assert Answers.hosted(program, inputs) == LimitCases.passed(name)
      end
    end

    test "the boundary names each relation that counts a type's values, with the type" do
      for name <- LimitCases.names() do
        program = LimitCases.program(name)
        {:ok, prepared} = FlowLog.prepare(Herbrand.TestCheck.check!(program))

        # Every limit of the lowered program, as `Herbrand.Lowered.stop/2` reads a stop at it.
        types =
          for %IR.Limit{relation: relation} <- prepared.lowered.program.statements,
              {:bound, type} <- [Herbrand.Lowered.stop(prepared.lowered, relation)],
              into: %{},
              do: {relation, type}

        assert prepared.boundary.limited == types, "#{name}"

        case LimitCases.passed(name) do
          {:bound, type} -> assert type in Map.values(types)
          {:limit, %{relation: own}} -> refute is_map_key(types, own)
        end
      end
    end
  end

  describe "the lowered program" do
    test "a relation of one recursion with another stops as the definition does" do
      program = Link.link!(Turns)
      inputs = %{"seed" => [[{:at, "s"}]]}
      assert Answers.hosted(program, inputs) == Answers.reference(program, inputs)

      many = %{"seed" => for(n <- 1..7, do: [{:at, "s#{n}"}])}
      assert {:limit, _exceeded} = Answers.reference(program, many)
      assert Answers.hosted(program, many) == Answers.reference(program, many)
    end

    test "a limited relation that holds a record stops as the definition does" do
      for module <- [Records, Renamed],
          inputs <- [%{"seen" => [["a"]]}, %{"seen" => [["a"], ["b"]]}] do
        program = Link.link!(module)
        assert Answers.hosted(program, inputs) == Answers.reference(program, inputs)
      end
    end
  end

  describe "on generated programs that all hold something to a number" do
    test "every program passes the checker" do
      :rand.seed(:exsss, {3, 4, 5})

      for _ <- 1..100 do
        choices = for _ <- 1..500, do: :rand.uniform(256) - 1
        %{program: program} = GenerateValues.build_limited(choices)
        assert [] == for(d <- Herbrand.Check.diagnostics(program), d.severity == :error, do: d)
      end
    end

    property "an answer is the definition's: its rows, its limit or its bound" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.limited(),
              max_runs: Property.runs(100)
            ) do
        direct = Answers.reference(program, inputs, check: false)

        assert Answers.hosted(program, inputs) == direct,
               "#{Property.show(program, :values)}\ninputs: #{inspect(inputs, limit: :infinity)}"
      end
    end
  end
end
