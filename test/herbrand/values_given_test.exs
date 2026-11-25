defmodule Herbrand.ValuesGivenTest do
  @moduledoc """
  The values an input gives a program lowered to ids: which
  constructors' given rows the lowered program reads (those it needs
  the rows of, and no others), who counts the given values of a type
  that limits them, and that a term a rule writes and only compares is
  its id alone, in each place one stands in.

  Generated programs are held to the definition's answer through the
  encoding and the solve of the lowered program.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Test.Answers
  alias Herbrand.Test.GenerateValues
  alias Herbrand.Test.Property
  alias Herbrand.Values

  defmodule Types do
    @moduledoc false
    use Herbrand.Rules

    type where :: at(site: symbol) | nowhere() | never(why: symbol)

    input held(func: symbol, where: where)
    input seen(func: symbol, site: symbol)
  end

  defmodule Carries do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Types

    relation carried(func: symbol, where: where)
    rule carried(f, w), do: held(f, w)

    # Joined on the value alone: two values under one id would be one.
    relation same(a: symbol, b: symbol)
    output same

    rule same(a, b) do
      carried(a, w)
      carried(b, w)
      a < b
    end
  end

  defmodule Tests do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Types

    relation placed(func: symbol)
    output placed

    rule placed(f) do
      held(f, w)
      w != {:nowhere}
    end

    relation never(func: symbol)
    output never
    rule never(f), do: held(f, {:never, _})
  end

  defmodule Reads do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Types

    relation site(func: symbol, site: symbol)
    output site
    rule site(f, s), do: held(f, {:at, s})
  end

  defmodule Builds do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Types

    relation made(func: symbol, where: where)
    rule made(f, {:at, s}), do: seen(f, s)

    relation both(func: symbol)
    output both

    rule both(f) do
      made(f, w)
      held(_, w)
    end
  end

  defmodule BuildsFieldless do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Types

    # The term is a constant of a constructor with no field, written
    # into a relation of the program's own that no output holds.
    relation made(func: symbol, where: where)
    rule made(f, {:nowhere}), do: seen(f, _)

    relation both(func: symbol)
    output both

    rule both(f) do
      made(f, w)
      held(_, w)
    end
  end

  defmodule Writes do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Types

    relation out(func: symbol, where: where)
    output out
    rule out(f, w), do: held(f, w)
  end

  defmodule Counts do
    @moduledoc false
    use Herbrand.Rules

    type mark :: red(n: number) | blue(), bound: 5

    input held(func: symbol, mark: mark)
    relation same(a: symbol, b: symbol)
    output same

    rule same(a, b) do
      held(a, m)
      held(b, m)
      a < b
    end
  end

  defmodule CountsBuilt do
    @moduledoc false
    use Herbrand.Rules

    type mark :: red(n: number) | blue(), bound: 5

    input held(func: symbol, mark: mark)
    input n(n: number)
    relation marked(mark: mark)
    output marked

    rule marked(m), do: held(_, m)
    rule marked({:red, x}), do: n(x)
  end

  defmodule Terms do
    @moduledoc false
    use Herbrand.Rules

    type place :: at(site: symbol) | inside(inner: place) | nowhere()
    type pair :: pair(tag: symbol, place: place)
    type names :: list(symbol)

    input put(func: symbol, place: place)
    input both(func: symbol, pair: pair)
    input called(func: symbol, names: names)
    input seen(func: symbol, site: symbol)
  end

  defmodule PositiveConstant do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Terms

    relation out(func: symbol)
    output out
    rule out(f), do: put(f, {:at, "s1"})
  end

  defmodule NegatedConstant do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Terms

    relation out(func: symbol)
    output out

    rule out(f) do
      seen(f, _)
      not put(f, {:at, "s1"})
    end
  end

  defmodule DifferentConstant do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Terms

    relation out(func: symbol)
    output out

    rule out(f) do
      put(f, p)
      p != {:at, "s1"}
    end
  end

  defmodule CountedConstant do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Terms

    relation out(func: symbol, n: number)
    output out

    rule out(f, n) do
      seen(f, _)
      n = count(put(_, {:at, "s1"}))
    end
  end

  defmodule ConstantInConstant do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Terms

    relation out(func: symbol)
    output out
    rule out(f), do: put(f, {:inside, {:at, "s1"}})
  end

  defmodule ConstantInPattern do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Terms

    relation out(func: symbol, tag: symbol)
    output out
    rule out(f, t), do: both(f, {:pair, t, {:at, "s1"}})
  end

  defmodule DifferentComputed do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Terms

    relation out(func: symbol, other: symbol)
    output out

    rule out(f, g) do
      put(f, p)
      seen(g, s)
      p != {:at, s}
    end
  end

  defmodule DifferentTerms do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Terms

    relation out(func: symbol, other: symbol)
    output out

    rule out(f, g) do
      seen(f, s)
      seen(g, t)
      {:at, s} != {:at, t}
    end
  end

  defmodule Grows do
    @moduledoc false
    use Herbrand.Rules

    type where :: at(site: symbol), bound: 2

    input held(func: symbol, where: where)
    input seen(func: symbol, site: symbol)
    input more(func: symbol, site: symbol)

    relation made(func: symbol, where: where)
    output made
    rule made(f, {:at, s}), do: seen(f, s)

    # Joined on the value: a built one under a given one's id is read
    # as it, and the rule builds values the definition has none of.
    relation grown(func: symbol, where: where)
    output grown

    rule grown(g, {:at, t}) do
      made(_, w)
      held(g, w)
      more(g, t)
    end
  end

  defp lowered(module) do
    {:ok, lowered, boundary} = Answers.lowered(Link.link!(module))
    {lowered, boundary}
  end

  defp inputs(%IR.Program{statements: statements}),
    do: Enum.sort(for %IR.Input{relation: name} <- statements, do: name)

  defp given_inputs(lowered),
    do: Enum.filter(inputs(lowered), &String.ends_with?(&1, "__given"))

  # The answer of the program's lowered form solved by the reference
  # engine: the inputs encoded, which may answer for them, then the
  # solve's.
  defp answer(program, inputs), do: Answers.hosted(program, inputs)

  describe "the given rows a lowered program reads" do
    test "a program that only carries values reads no constructor's rows" do
      {lowered, boundary} = lowered(Carries)

      assert given_inputs(lowered) == []
      assert boundary.given == %{}

      refute Enum.any?(lowered.statements, &match?(%IR.Relation{name: "where__" <> _}, &1))
      refute Enum.any?(lowered.statements, &match?(%IR.Output{relation: "herbrand__" <> _}, &1))
    end

    test "a test of a value's constructor reads none either: the id answers it" do
      {lowered, boundary} = lowered(Tests)

      assert given_inputs(lowered) == []
      assert boundary.given == %{}
    end

    test "a rule that takes a value apart reads that constructor's rows, and no other's" do
      {lowered, boundary} = lowered(Reads)

      assert given_inputs(lowered) == ["where__at__given"]
      assert Map.values(boundary.given) == ["where__at__given"]
    end

    test "a program that builds a constructor's values and reads none reads no given row of it" do
      {lowered, boundary} = lowered(Builds)

      # A built value and a given one of the same contents are one id,
      # and nothing looks for two values under one.
      assert given_inputs(lowered) == []
      assert boundary.given == %{}

      refute Enum.any?(lowered.statements, &match?(%IR.Output{relation: "herbrand__" <> _}, &1))
    end

    test "a program that only writes a constructor with no field reads no row for it" do
      {lowered, boundary} = lowered(BuildsFieldless)

      # No rule reads the constructor's relation.
      assert given_inputs(lowered) == []
      assert boundary.given == %{}

      inputs = %{
        "held" => [["a", {:nowhere}], ["b", {:at, "s"}]],
        "seen" => [["f", "s"], ["g", "t"]]
      }

      program = Link.link!(BuildsFieldless)
      direct = Answers.reference(program, inputs, check: false)
      assert answer(program, inputs) == direct
      assert {:ok, %{"both" => [["f"], ["g"]]}} = direct
    end

    test "an output's values are written back through every constructor's rows" do
      {lowered, boundary} = lowered(Writes)

      assert given_inputs(lowered) ==
               ~w[where__at__given where__never__given where__nowhere__given]

      assert Enum.sort(for %{relation: relation} <- boundary.constructors["where"], do: relation) ==
               ~w[where__at where__never where__nowhere]
    end

    test "a type that limits its values is counted by the solve that builds one, given with built" do
      {lowered, boundary} = lowered(CountsBuilt)

      assert given_inputs(lowered) == ~w[mark__blue__given mark__red__given]
      assert Enum.any?(lowered.statements, &match?(%IR.Limit{relation: "mark__ids"}, &1))
      assert boundary.bound == "herbrand__bound"
      assert boundary.limited == %{"mark__ids" => "mark"}
      assert boundary.uncounted == %{}

      program = Link.link!(CountsBuilt)
      held = for n <- 1..3, do: ["f", {:red, n}]

      # Three given and two built are at the limit; a third built is past it.
      for {built, expected} <- [{[[4], [5]], :ok}, {[[4], [5], [6]], :bound}] do
        inputs = %{"held" => held, "n" => built}
        direct = Answers.reference(program, inputs)

        case expected do
          :ok -> assert {:ok, %{"marked" => [_, _, _, _, _]}} = direct
          :bound -> assert direct == {:bound, "mark"}
        end

        assert answer(program, inputs) == direct
      end
    end

    test "a type that limits its values is counted by whoever gives them where the program builds none" do
      {lowered, boundary} = lowered(Counts)

      # Every value the solve holds is a given one: it reads no
      # constructor's rows, counts nothing and has no bound to answer.
      assert given_inputs(lowered) == []
      assert [] == for(%IR.Limit{} = limit <- lowered.statements, do: limit)
      assert boundary.bound == nil
      assert boundary.limited == %{}
      assert boundary.uncounted == %{"mark" => 5}

      program = Link.link!(Counts)

      marks = fn n ->
        [["a", {:blue}], ["b", {:blue}] | for(i <- 2..n//1, do: ["c", {:red, i}])]
      end

      # Five different marks are at the limit, a sixth is past it, and
      # the answer is the definition's, counted where they are given.
      at = marks.(5)
      past = marks.(6)
      assert {:ok, %{"same" => [["a", "b"]]}} = Answers.reference(program, %{"held" => at})
      assert Answers.reference(program, %{"held" => past}) == {:bound, "mark"}

      assert {:ok, _given} = Values.encode(%{"held" => at}, boundary)
      assert Values.encode(%{"held" => past}, boundary) == {:bound, "mark"}
      assert Values.encode(%{"held" => past}, boundary, memo: false) == {:bound, "mark"}

      for held <- [at, past] do
        assert answer(program, %{"held" => held}) == Answers.reference(program, %{"held" => held})
      end
    end
  end

  describe "a term a rule only compares" do
    # `{:at, "s1"}` is written by the rule and built by nothing; the
    # input gives `{:at, "s2"}`. The term is its id, no row holds it,
    # and the lowered program reads none to compare it.
    @given %{"put" => [["g", {:at, "s2"}]], "seen" => [["g", "x"]]}

    for {name, module, inputs, definition} <- [
          {"as a positive atom's argument", PositiveConstant, @given, []},
          {"as a negated atom's argument", NegatedConstant, @given, [["g"]]},
          {"on a side of `!=`", DifferentConstant, @given, [["g"]]},
          {"as a counted atom's argument", CountedConstant, @given, [["g", 0]]},
          {"inside another term of constants", ConstantInConstant,
           %{"put" => [["g", {:inside, {:at, "s2"}}]]}, []},
          {"inside a pattern", ConstantInPattern, %{"both" => [["g", {:pair, "t", {:at, "s2"}}]]},
           []},
          {"computed, on a side of `!=`", DifferentComputed,
           %{"put" => [["f", {:at, "s2"}]], "seen" => [["g", "s1"]]}, [["f", "g"]]},
          {"computed, with another computed term on the other side", DifferentTerms,
           %{"seen" => [["f", "s1"], ["g", "s2"]]}, [["f", "g"], ["g", "f"]]}
        ] do
      test "#{name}, answers as the definition does" do
        program = Link.link!(unquote(module))
        inputs = unquote(Macro.escape(inputs))

        assert Answers.reference(program, inputs) == {:ok, %{"out" => unquote(definition)}}
        assert answer(program, inputs) == {:ok, %{"out" => unquote(definition)}}

        {:ok, lowered, _boundary} = Answers.lowered(program)
        refute Enum.any?(lowered.statements, &match?(%IR.Relation{name: "herbrand__" <> _}, &1))
      end
    end
  end

  describe "a type's bound" do
    test "is the solve's answer where the program builds a value past it" do
      program = Link.link!(Grows)

      inputs = %{
        "held" => [["g", {:at, "s2"}]],
        "seen" => [["f", "s1"], ["f", "s3"]],
        "more" => []
      }

      assert Answers.reference(program, inputs) == {:bound, "where"}

      assert answer(program, inputs) == {:bound, "where"}
    end
  end

  describe "on generated programs" do
    property "a program answers as the definition does" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.program(),
              max_runs: Property.runs(100)
            ) do
        direct = Answers.reference(program, inputs, check: false)

        assert answer(program, inputs) == direct,
               "#{Property.show(program, :values)}\ninputs: #{inspect(inputs, limit: :infinity)}"
      end
    end

    property "a program that only compares answers as the definition does" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.comparing(),
              max_runs: Property.runs(100)
            ) do
        direct = Answers.reference(program, inputs, check: false)

        assert answer(program, inputs) == direct,
               "#{Property.show(program, :values)}\ninputs: #{inspect(inputs, limit: :infinity)}"
      end
    end
  end
end
