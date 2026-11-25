defmodule Herbrand.ValuesLimitsTest do
  @moduledoc """
  A limit and two values under one id in one solve
  (`docs/herbrand/semantics.md`, "Bounds"): an engine that stops at a
  limit writes what it holds, the collisions among it, and
  `Herbrand.FlowLog.answer/2` reads the stop with them. The reference
  engine solves the lowered programs here in an engine's place, as one
  that publishes at a limit (`Herbrand.Test.Answers.hosted/4`).

  The answer is held in the three places a limit sits
  (`Herbrand.Test.LimitCases`) and on generated programs that all hold
  something to a number, at ids of a few bits: the definition's answer
  or a collision, a stop marked provisional where the engine withheld
  its collisions, and never a limit, a bound or rows the definition
  does not give.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.FlowLog
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Pass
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

  # A value built where a rule negates the relation a limit stops: the
  # engine vouches for no row of the value's constructor then, and so
  # for none of the collisions.
  defmodule Lonely do
    @moduledoc false
    use Herbrand.Rules

    type where :: at(site: symbol)

    input edge(from: symbol, to: symbol)
    relation reach(from: symbol, to: symbol)
    limit reach, 2
    relation lonely(where: where)
    output lonely

    rule reach(a, b), do: edge(a, b)
    rule reach(a, c), do: reach(a, b) and edge(b, c)
    rule lonely({:at, a}), do: edge(a, _) and not reach(_, a)
  end

  # The lowered program's answer with a stop read as the limit it names
  # and its collisions not looked at.
  defp stop_alone(program, inputs, values) do
    {:ok, prepared} = FlowLog.prepare(Herbrand.TestCheck.check!(program), values: values)

    with {:ok, given} <- Answers.given(inputs, prepared.boundary) do
      prepared.lowered.program
      |> Answers.reference(given, check: false)
      |> Answers.decoded(prepared.boundary)
      |> Answers.written(program, values)
    end
  end

  describe "a limit that only two values under one id pass" do
    for name <- LimitCases.names(), given <- [:checked, :unchecked] do
    end

    test "the boundary names each relation that counts a type's values, with the type" do
      for name <- LimitCases.names(), given <- [:checked, :unchecked] do
        program = LimitCases.program(name)
        values = [given: given]
        {:ok, prepared} = FlowLog.prepare(Herbrand.TestCheck.check!(program), values: values)

        # Every limit of the lowered program, as `Herbrand.Lowered.stop/2` reads a stop at it.
        types =
          for %IR.Limit{relation: relation} <- prepared.lowered.program.statements,
              {:bound, type} <- [Herbrand.Lowered.stop(prepared.lowered, relation)],
              into: %{},
              do: {relation, type}

        assert prepared.boundary.limited == types, "#{name}, #{given}"

        case LimitCases.passed(name) do
          {:bound, type} -> assert type in Map.values(types)
          {:limit, %{relation: own}} -> refute is_map_key(types, own)
        end
      end
    end
  end

  describe "answer/2 of a stop" do
    setup do
      {:ok, prepared} = FlowLog.prepare(Herbrand.TestCheck.check!(LimitCases.program(:budget)))
      [file] = FlowLog.stop_files(prepared)
      exceeded = %{relation: "pairs", limit: 1, rows: 2}

      stopped = fn standing, files ->
        {:stopped, exceeded, %{standing: Map.new(standing), files: Map.new(files)}}
      end

      %{prepared: prepared, collisions: file, exceeded: exceeded, stopped: stopped}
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
  end
end
