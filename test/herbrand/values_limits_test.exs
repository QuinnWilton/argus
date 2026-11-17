defmodule Herbrand.ValuesLimitsTest do
  @moduledoc """
  A limit and two values under one id in one solve
  (`docs/herbrand/semantics.md`, "Bounds"): an engine that stops at a
  limit cannot say which of the two made it stop, and
  `Herbrand.FlowLog.confirm/3` finds out, by solves of the program with
  its limits gated (`Herbrand.FlowLog.Gate`). The reference engine
  solves the lowered programs here in an engine's place
  (`Herbrand.Test.Answers.confirmed/4`).

  The answer is held in the three places a limit sits
  (`Herbrand.Test.LimitCases`) and on generated programs that all hold
  something to a number, at ids of a few bits: the definition's answer
  or a collision, and never a limit, a bound or rows the definition
  does not give.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.FlowLog
  alias Herbrand.FlowLog.Gate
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

    relation seed(where: where), mode: :mutable
    input seed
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

    relation seen(s: symbol), mode: :mutable
    input seen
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

    relation seen(s: symbol), mode: :mutable
    input seen
    relation made(s: symbol, r: held)
    limit made, 1
    relation out(s: symbol)
    output out

    rule made(s, {1, [s]}), do: seen(s)
    rule out(s), do: made(s, _)
  end

  defmodule Flagged do
    @moduledoc false
    use Herbrand.Rules

    type names :: list(symbol)
    type flag :: bool

    relation seen(s: symbol), mode: :mutable
    input seen
    relation made(names: names, on: flag)
    limit made, 1
    relation out(names: names)
    output out

    rule made([s], true), do: seen(s)
    rule out(n), do: made(n, _)
  end

  # The lowered program's answer as an engine's stop is read without
  # being confirmed (`Herbrand.FlowLog.answer/2`).
  defp unconfirmed(program, inputs, values) do
    {:ok, prepared} = FlowLog.prepare(program, values: values)

    with {:ok, given} <- Answers.given(inputs, prepared.boundary) do
      prepared.lowered
      |> Answers.reference(given, check: false)
      |> Answers.decoded(prepared.boundary)
      |> Answers.written(program, values)
    end
  end

  describe "a limit that only two values under one id pass" do
    for name <- LimitCases.names(), given <- [:checked, :unchecked] do
      test "is a collision once confirmed: #{name}, #{given}" do
        name = unquote(name)
        program = LimitCases.program(name)
        inputs = LimitCases.rows(name)
        values = [given: unquote(given)] ++ LimitCases.values(name)

        # The definition is within the limit, and has rows.
        assert {:ok, rows} = Answers.reference(program, inputs)

        # The engine's stop, read as it is, names the limit.
        assert unconfirmed(program, inputs, values) in [
                 LimitCases.passed(name),
                 {:collision, LimitCases.collides(name)}
               ]

        assert Answers.confirmed(program, inputs, values) ==
                 {:collision, LimitCases.collides(name)}

        # With room for every value, the answer is the definition's.
        assert Answers.confirmed(program, inputs, given: unquote(given)) == {:ok, rows}
      end

      test "is the limit where the definition passes it: #{name}, #{given}" do
        name = unquote(name)
        program = LimitCases.program(name)
        inputs = LimitCases.past(name)

        assert Answers.reference(program, inputs) == LimitCases.passed(name)

        assert Answers.confirmed(program, inputs, given: unquote(given)) ==
                 LimitCases.passed(name)
      end
    end

    test "the boundary names each relation that counts a type's values, with the type" do
      for name <- LimitCases.names(), given <- [:checked, :unchecked] do
        program = LimitCases.program(name)
        values = [given: given]
        {:ok, prepared} = FlowLog.prepare(program, values: values)

        # Every limit of the lowered program, as `Herbrand.Pass.refusal/4` reads a stop at it.
        types =
          for %IR.Limit{relation: relation} <- prepared.lowered.statements,
              {:bound, type} <- [Herbrand.Pass.refusal(program, relation, :flowlog, values)],
              into: %{},
              do: {relation, type}

        assert prepared.boundary.limited == types, "#{name}, #{given}"

        case LimitCases.passed(name) do
          {:bound, type} -> assert type in Map.values(types)
          {:limit, %{relation: own}} -> refute is_map_key(types, own)
        end
      end
    end

    test "the stop alone is read as the limit, which is what confirming is for" do
      for name <- LimitCases.names() do
        values = [given: :unchecked] ++ LimitCases.values(name)

        assert unconfirmed(LimitCases.program(name), LimitCases.rows(name), values) ==
                 LimitCases.passed(name)
      end
    end

    test "a limit passed with no two values under one id is confirmed as the limit" do
      # `Below` and `Budget` pass their limits with one value of the
      # type that collides elsewhere: the narrow ids change nothing.
      for name <- [:below, :budget], given <- [:checked, :unchecked] do
        values = [given: given] ++ LimitCases.values(name)

        assert Answers.confirmed(LimitCases.program(name), LimitCases.past(name), values) ==
                 LimitCases.passed(name)
      end
    end
  end

  describe "confirm/3" do
    test "solves nothing again for an answer that is no stop" do
      program = LimitCases.program(:budget)
      {:ok, prepared} = FlowLog.prepare(program)
      never = fn _gated, _files -> flunk("solved again") end

      assert FlowLog.confirm(prepared, {:error, :down}, never) == {:error, :down}
      refute FlowLog.provisional?(prepared, {:error, :down})
    end

    test "solves nothing again for a program that holds no value" do
      program =
        Answers.parse("""
        .decl edge(a: symbol, b: symbol) mutable
        .input edge
        .decl reach(a: symbol, b: symbol)
        .output reach
        .limitsize reach(n=1)
        reach(a, b) :- edge(a, b).
        reach(a, c) :- reach(a, b), edge(b, c).
        """)

      {:ok, prepared} = FlowLog.prepare(program)
      stop = {:limit, %{relation: "reach", limit: 1, rows: 2}}
      never = fn _gated, _files -> flunk("solved again") end

      refute FlowLog.provisional?(prepared, stop)
      assert FlowLog.confirm(prepared, stop, never) == stop
    end

    test "a stop of a program whose solve looks for collisions is provisional" do
      {:ok, prepared} = FlowLog.prepare(LimitCases.program(:budget))
      stop = {:limit, %{relation: "pairs", limit: 1, rows: 2}}

      assert FlowLog.provisional?(prepared, stop)
      refute FlowLog.provisional?(prepared, {:ok, %{}})
    end

    test "a provisional stop is answered as one, and never as the definition's" do
      {:ok, prepared} = FlowLog.prepare(LimitCases.program(:budget))
      stop = {:limit, %{relation: "pairs", limit: 1, rows: 2}}

      assert FlowLog.answer(prepared, stop) == {:provisional, stop}

      assert Herbrand.Conformance.answer(FlowLog.answer(prepared, stop)) ==
               {:refused, {:provisional, {:limit, "pairs", 1}}}

      # A stop no collision can have made is final as it is read.
      plain =
        Answers.parse("""
        .decl edge(a: number, b: number) mutable
        .input edge
        .decl reach(a: number, b: number)
        .output reach
        .limitsize reach(n=1)
        reach(a, b) :- edge(a, b).
        """)

      {:ok, unvalued} = FlowLog.prepare(plain)
      final = {:limit, %{relation: "reach", limit: 1, rows: 2}}
      assert FlowLog.answer(unvalued, final) == final
    end

    test "a confirmed stop is never provisional" do
      for name <- LimitCases.names(), inputs <- [LimitCases.rows(name), LimitCases.past(name)] do
        program = LimitCases.program(name)

        for values <- [[], LimitCases.values(name)] do
          answer = Answers.confirmed(program, inputs, values)
          refute match?({:provisional, _stop}, answer), inspect({name, inputs, values})
        end
      end
    end
  end

  describe "the gated program" do
    test "has no limit, and derives a limited relation only where a row is allowed" do
      {:ok, prepared} = FlowLog.prepare(LimitCases.program(:budget))
      gate = Gate.gate(prepared)

      assert [
               %{
                 relation: "pairs",
                 limit: 1,
                 allowed: "pairs__allowed.facts",
                 wanted: "pairs__wanted.csv",
                 held: "pairs__held.csv",
                 needs: [],
                 below: []
               }
             ] = gate.relations

      statements = gate.prepared.lowered.statements
      assert [] == for(%IR.Limit{} = limit <- statements, do: limit)
      assert gate.prepared.manifest.limits == []

      assert [[%IR.Atom{relation: "pairs__allowed", args: [%IR.Var{}, %IR.Var{}]}]] =
               for(
                 %IR.Rule{heads: [%IR.Atom{relation: "pairs"}], body: body} <- statements,
                 do: Enum.filter(body, &match?(%IR.Atom{relation: "pairs__allowed"}, &1))
               )

      assert Enum.any?(
               statements,
               &match?(%IR.Rule{heads: [%IR.Atom{relation: "pairs__wanted"}]}, &1)
             )

      # Nothing waits: no rule reads `pairs` as complete.
      assert gate.done == nil
      assert gate.prepared.text =~ "pairs__allowed"
    end

    test "holds back a rule that reads a limited relation as complete" do
      # The relation that counts a type's values negates the collisions,
      # which depend on the relation the recursion builds into.
      {:ok, prepared} = FlowLog.prepare(LimitCases.program(:below))
      gate = Gate.gate(prepared)

      assert gate.done == "herbrand__done.facts"

      assert [counted, built] = Enum.sort_by(gate.relations, &length(&1.needs), :desc)
      assert counted.relation == "chain__ids"
      assert counted.needs == [built.relation]
      assert counted.below == [built.relation]
      assert built.needs == []

      waits =
        for %IR.Rule{heads: [%IR.Atom{relation: "chain__ids"}], body: body} <-
              gate.prepared.lowered.statements,
            %IR.Atom{relation: "herbrand__done", args: [%IR.Str{value: name}]} <- body,
            uniq: true,
            do: name

      assert waits == [built.relation]
    end

    test "a relation of one recursion with another is done with it, and not before" do
      program = Link.link!(Turns)

      {:ok, prepared} = FlowLog.prepare(program)
      gate = Gate.gate(prepared)

      assert [%{relation: "even", needs: ["odd"], below: []}, %{relation: "odd", below: []}] =
               gate.relations

      inputs = %{"seed" => [[{:at, "s"}]]}
      assert Answers.confirmed(program, inputs) == Answers.reference(program, inputs)
    end

    test "a record's components are columns of a gate's files" do
      program = Link.link!(Records)

      {:ok, prepared} = FlowLog.prepare(program)

      columns =
        for %IR.Relation{name: "made__allowed", fields: fields} <-
              Gate.gate(prepared).prepared.lowered.statements,
            field <- fields,
            do: field.name

      assert columns == ["s", "r__n", "r__held"]

      for inputs <- [%{"seen" => [["a"]]}, %{"seen" => [["a"], ["b"]]}] do
        assert Answers.confirmed(program, inputs) == Answers.reference(program, inputs)
      end
    end

    test "a record is one through a name of a name of it" do
      program = Link.link!(Renamed)
      {:ok, prepared} = FlowLog.prepare(program)
      gated = Gate.gate(prepared).prepared

      columns =
        for %IR.Relation{name: "made__allowed", fields: fields} <- gated.lowered.statements,
            field <- fields,
            do: field.name

      assert columns == ["s", "r__n", "r__held"]

      # Every column of a gate's files is text or a number.
      for %{name: "made__" <> _, columns: types} <-
            gated.manifest.inputs ++ gated.manifest.outputs do
        assert Enum.all?(types, &(&1 in ["symbol", "number", "uint64"])), inspect(types)
      end

      for inputs <- [%{"seen" => [["a"]]}, %{"seen" => [["a"], ["b"]]}] do
        assert Answers.confirmed(program, inputs) == Answers.reference(program, inputs)
      end
    end

    test "a program that declares a relation under a gate's name is refused, not merged" do
      # The checker refuses the name (`H111`); unchecked, the gate would
      # declare `pairs__held` a second time.
      %IR.Program{statements: statements} = program = LimitCases.program(:budget)

      named = %IR.Relation{name: "pairs__held", fields: [%IR.Field{name: "x", type: :int32}]}
      taken = %{program | statements: statements ++ [named]}

      assert "H111" in for(d <- Herbrand.Check.check(taken, interface: false), do: d.code)

      {:ok, prepared} = FlowLog.prepare(taken)

      assert_raise Herbrand.Pass.Error, ~r/declares the relation `pairs__held` twice/, fn ->
        Gate.gate(prepared)
      end
    end

    test "a boolean key column is refused where the gate is made, under a name of `bool` too" do
      {:ok, prepared} = FlowLog.prepare(Link.link!(Flagged))

      assert_raise ArgumentError,
                   ~r/`made` is held to a limit and its column `on` is a boolean/,
                   fn ->
                     Gate.gate(prepared)
                   end
    end
  end

  describe "on generated programs that all hold something to a number" do
    test "every program passes the checker" do
      :rand.seed(:exsss, {3, 4, 5})

      for _ <- 1..100 do
        choices = for _ <- 1..500, do: :rand.uniform(256) - 1
        %{program: program} = GenerateValues.build_limited(choices)
        assert [] == for(d <- Herbrand.Check.check(program), d.severity == :error, do: d)
      end
    end

    property "at 64 bits an answer is the definition's, checked or not" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.limited(),
              given <- StreamData.member_of([:checked, :unchecked]),
              max_runs: Property.runs(100)
            ) do
        direct = Answers.reference(program, inputs, check: false)

        assert Answers.confirmed(program, inputs, given: given) == direct,
               "#{Property.show(program, :values)}\ninputs: #{inspect(inputs, limit: :infinity)}"
      end
    end

    property "at a few bits an answer is the definition's or a collision, checked or not" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.limited(),
              bits <- StreamData.integer(1..5),
              salt <- StreamData.integer(0..50),
              max_runs: Property.runs(200)
            ) do
        direct = Answers.reference(program, inputs, check: false)

        for given <- [:checked, :unchecked] do
          lowered = Answers.confirmed(program, inputs, given: given, bits: bits, salt: salt)

          assert match?({:collision, _type}, lowered) or lowered == direct,
                 """
                 given: #{given}, bits: #{bits}, salt: #{salt}
                 #{Property.show(program, :values)}
                 inputs: #{inspect(inputs, limit: :infinity)}
                 definition: #{inspect(direct, limit: :infinity)}
                 lowered: #{inspect(lowered, limit: :infinity)}
                 """
        end
      end
    end

    # What the property above is worth: the same programs with a stop
    # read as it is. Some of them then answer a limit or a bound the
    # definition does not, at each of these widths (a few of the three
    # hundred: most solves that collide say so before any limit), and
    # confirmed none does; so a reading that left a stop unconfirmed would not pass the
    # property by the luck of a seed.
    test "read without confirming, some stops are limits the definition never passes" do
      :rand.seed(:exsss, {7, 8, 9})
      choices = fn -> for _ <- 1..500, do: :rand.uniform(256) - 1 end
      made = for _ <- 1..300, do: GenerateValues.build_limited(choices.())

      for bits <- [1, 2, 3, 4] do
        answers =
          for {%{program: program, inputs: inputs}, salt} <- Enum.with_index(made) do
            direct = Answers.reference(program, inputs, check: false)
            values = [given: :unchecked, bits: bits, salt: rem(salt, 51)]
            right? = &(match?({:collision, _type}, &1) or &1 == direct)

            {right?.(Answers.confirmed(program, inputs, values)),
             right?.(unconfirmed(program, inputs, values))}
          end

        assert Enum.all?(answers, &elem(&1, 0)), "confirmed, at #{bits} bits"

        assert Enum.any?(answers, &(not elem(&1, 1))),
               "no program at #{bits} bits tells a stop read unconfirmed from a confirmed one"
      end
    end
  end
end
