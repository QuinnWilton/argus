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

  # A value built where a rule negates the relation a limit stops: the
  # engine vouches for no row of the value's constructor then, and so
  # for none of the collisions.
  defmodule Lonely do
    @moduledoc false
    use Herbrand.Rules

    type where :: at(site: symbol)

    relation edge(from: symbol, to: symbol), mode: :mutable
    input edge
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
    {:ok, prepared} = FlowLog.prepare(Herbrand.Test.Answers.check!(program), values: values)

    with {:ok, given} <- Answers.given(inputs, prepared.boundary) do
      prepared.lowered.program
      |> Answers.reference(given, check: false)
      |> Answers.decoded(prepared.boundary)
      |> Answers.written(program, values)
    end
  end

  describe "a limit that only two values under one id pass" do
    for name <- LimitCases.names(), given <- [:checked, :unchecked] do
      test "is a collision, read from the stop: #{name}, #{given}" do
        name = unquote(name)
        program = LimitCases.program(name)
        inputs = LimitCases.rows(name)
        values = [given: unquote(given)] ++ LimitCases.values(name)

        # The definition is within the limit, and has rows.
        assert {:ok, rows} = Answers.reference(program, inputs)

        # The engine's stop, read alone, names the limit.
        assert stop_alone(program, inputs, values) in [
                 LimitCases.passed(name),
                 {:collision, LimitCases.collides(name)}
               ]

        assert Answers.hosted(program, inputs, values) ==
                 {:collision, LimitCases.collides(name)}

        # With room for every value, the answer is the definition's.
        assert Answers.hosted(program, inputs, given: unquote(given)) == {:ok, rows}
      end

      test "is the limit where the definition passes it: #{name}, #{given}" do
        name = unquote(name)
        program = LimitCases.program(name)
        inputs = LimitCases.past(name)

        assert Answers.reference(program, inputs) == LimitCases.passed(name)

        assert Answers.hosted(program, inputs, given: unquote(given)) ==
                 LimitCases.passed(name)
      end
    end

    test "the boundary names each relation that counts a type's values, with the type" do
      for name <- LimitCases.names(), given <- [:checked, :unchecked] do
        program = LimitCases.program(name)
        values = [given: given]
        {:ok, prepared} = FlowLog.prepare(Herbrand.Test.Answers.check!(program), values: values)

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

    test "the stop alone is read as the limit, which is what its collisions are read for" do
      for name <- LimitCases.names() do
        values = [given: :unchecked] ++ LimitCases.values(name)

        assert stop_alone(LimitCases.program(name), LimitCases.rows(name), values) ==
                 LimitCases.passed(name)
      end
    end

    test "a limit passed with no two values under one id is the limit" do
      # `Below` and `Budget` pass their limits with one value of the
      # type that collides elsewhere: the narrow ids change nothing.
      for name <- [:below, :budget], given <- [:checked, :unchecked] do
        values = [given: given] ++ LimitCases.values(name)

        assert Answers.hosted(LimitCases.program(name), LimitCases.past(name), values) ==
                 LimitCases.passed(name)
      end
    end
  end

  describe "answer/2 of a stop" do
    setup do
      {:ok, prepared} = FlowLog.prepare(Herbrand.Test.Answers.check!(LimitCases.program(:budget)))
      [file] = FlowLog.stop_files(prepared)
      exceeded = %{relation: "pairs", limit: 1, rows: 2}

      stopped = fn standing, files ->
        {:stopped, exceeded, %{standing: Map.new(standing), files: Map.new(files)}}
      end

      %{prepared: prepared, collisions: file, exceeded: exceeded, stopped: stopped}
    end

    test "is not asked of an answer that is no stop", %{prepared: prepared} do
      assert FlowLog.answer(prepared, {:error, :down}) == {:error, :down}
    end

    test "a program that holds no value has no collisions to read" do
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

      {:ok, prepared} = FlowLog.prepare(Herbrand.Test.Answers.check!(program))
      exceeded = %{relation: "reach", limit: 1, rows: 2}

      assert FlowLog.stop_files(prepared) == []

      # Whatever the engine wrote of the program's own output, none of
      # it is read: a prefix of `reach` is no answer.
      stop = {:stopped, exceeded, %{standing: %{"reach.csv" => :prefix}, files: %{}}}
      assert FlowLog.answer(prepared, stop) == {:limit, exceeded}
    end

    test "is the limit where the collisions written hold no row", ctx do
      %{prepared: prepared, collisions: file, exceeded: exceeded, stopped: stopped} = ctx

      for standing <- [:whole, :prefix] do
        assert FlowLog.answer(prepared, stopped.([{file, standing}], [{file, []}])) ==
                 {:limit, exceeded}
      end
    end

    test "is the collision where they hold one, the first type by name", ctx do
      %{prepared: prepared, collisions: file, stopped: stopped} = ctx

      for standing <- [:whole, :prefix] do
        assert FlowLog.answer(prepared, stopped.([{file, standing}], [{file, [["where"]]}])) ==
                 {:collision, "where"}

        rows = [["where"], ["other"], ["where"]]

        assert FlowLog.answer(prepared, stopped.([{file, standing}], [{file, rows}])) ==
                 {:collision, "other"}
      end
    end

    test "is provisional where the engine withheld them, and never the definition's", ctx do
      %{prepared: prepared, collisions: file, exceeded: exceeded, stopped: stopped} = ctx

      answer = FlowLog.answer(prepared, stopped.([{file, :withheld}], []))
      assert answer == {:provisional, {:limit, exceeded}}

      assert Herbrand.Conformance.answer(answer) ==
               {:refused, {:provisional, {:limit, "pairs", 1}}}
    end

    test "is refused where the host handed over no rows or no standing of them", ctx do
      %{prepared: prepared, collisions: file, stopped: stopped} = ctx

      assert_raise ArgumentError, ~r/were not handed over/, fn ->
        FlowLog.answer(prepared, stopped.([{file, :prefix}], []))
      end

      assert_raise ArgumentError, ~r/standing .* was not handed over/, fn ->
        FlowLog.answer(prepared, stopped.([], [{file, []}]))
      end
    end

    test "a value built under a negation of the relation stopped is withheld, and its stop provisional" do
      program = Link.link!(Lonely)
      inputs = %{"edge" => [["a", "b"], ["b", "c"], ["c", "d"]]}

      assert Answers.reference(program, inputs) == {:limit, %{relation: "reach", limit: 2}}

      {:ok, prepared} = FlowLog.prepare(Herbrand.Test.Answers.check!(program))
      {:ok, given} = Answers.given(inputs, prepared.boundary)
      [file] = FlowLog.stop_files(prepared)

      assert {:stopped, %{relation: "reach"}, %{standing: %{^file => :withheld}, files: files}} =
               Answers.solved(prepared, given)

      refute is_map_key(files, file)

      assert Answers.hosted(program, inputs) ==
               {:provisional, {:limit, %{relation: "reach", limit: 2}}}

      # Within the limit, the same program answers its rows.
      short = %{"edge" => [["a", "b"]]}
      assert Answers.hosted(program, short) == Answers.reference(program, short)
    end
  end

  describe "the lowered program" do
    test "derives its collisions outside any recursion" do
      for name <- LimitCases.names(), given <- [:checked, :unchecked] do
        {:ok, prepared} =
          FlowLog.prepare(Herbrand.Test.Answers.check!(LimitCases.program(name)),
            values: [given: given]
          )

        assert Pass.collisions_apart!(prepared.lowered.program) == prepared.lowered.program
      end
    end

    test "is refused where a collision is derived from the collisions" do
      {:ok, prepared} = FlowLog.prepare(Herbrand.Test.Answers.check!(LimitCases.program(:budget)))
      collision = Pass.Constructors.collision()
      found = %IR.Atom{relation: collision, args: [%IR.Var{name: "type"}]}

      # Through another relation, as a recursion a lowering might make.
      again = [
        %IR.Relation{name: "again", fields: [%IR.Field{name: "type", type: :symbol}]},
        %IR.Rule{heads: [%{found | relation: "again"}], body: [found]},
        %IR.Rule{heads: [found], body: [%{found | relation: "again"}]}
      ]

      looped = %{
        prepared.lowered.program
        | statements: prepared.lowered.program.statements ++ again
      }

      assert_raise RuntimeError, ~r/inside a recursion/, fn -> Pass.collisions_apart!(looped) end
    end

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

    # A stop whose collisions the engine withheld is the definition's
    # stop at this width, marked: no two values share an id.
    property "at 64 bits an answer is the definition's, checked or not" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.limited(),
              given <- StreamData.member_of([:checked, :unchecked]),
              max_runs: Property.runs(100)
            ) do
        direct = Answers.reference(program, inputs, check: false)

        assert Answers.hosted(program, inputs, given: given) in [direct, {:provisional, direct}],
               "#{Property.show(program, :values)}\ninputs: #{inspect(inputs, limit: :infinity)}"
      end
    end

    property "at a few bits an answer is the definition's, a collision or a stop marked " <>
               "provisional, checked or not" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.limited(),
              bits <- StreamData.integer(1..5),
              salt <- StreamData.integer(0..50),
              max_runs: Property.runs(200)
            ) do
        direct = Answers.reference(program, inputs, check: false)

        for given <- [:checked, :unchecked] do
          lowered = Answers.hosted(program, inputs, given: given, bits: bits, salt: salt)

          assert match?({:collision, _type}, lowered) or match?({:provisional, _stop}, lowered) or
                   lowered == direct,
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
    # read alone. Some of them then answer a limit or a bound the
    # definition does not, at each of these widths (a few of the three
    # hundred: most solves that collide say so before any limit), and
    # read with its collisions none does; so a reading that ignored them
    # would not pass the property by the luck of a seed. A stop marked
    # provisional is few of them: were it most, the property would hold
    # of a reading that marked every stop.
    test "read without its collisions, some stops are limits the definition never passes" do
      :rand.seed(:exsss, {7, 8, 9})
      choices = fn -> for _ <- 1..500, do: :rand.uniform(256) - 1 end
      made = for _ <- 1..300, do: GenerateValues.build_limited(choices.())

      for bits <- [1, 2, 3, 4] do
        answers =
          for {%{program: program, inputs: inputs}, salt} <- Enum.with_index(made) do
            direct = Answers.reference(program, inputs, check: false)
            values = [given: :unchecked, bits: bits, salt: rem(salt, 51)]
            right? = &(match?({:collision, _type}, &1) or &1 == direct)
            hosted = Answers.hosted(program, inputs, values)

            {right?.(hosted) or match?({:provisional, _stop}, hosted),
             right?.(stop_alone(program, inputs, values)), match?({:provisional, _stop}, hosted)}
          end

        assert Enum.all?(answers, &elem(&1, 0)), "read with its collisions, at #{bits} bits"

        assert Enum.any?(answers, &(not elem(&1, 1))),
               "no program at #{bits} bits tells a stop read alone from one read with its collisions"

        assert Enum.count(answers, &elem(&1, 2)) * 10 < length(answers),
               "at #{bits} bits, too many stops are marked provisional to mean anything"
      end
    end
  end
end
