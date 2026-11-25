defmodule Herbrand.ValuesGivenTest do
  @moduledoc """
  A program lowered to take its given values as checked
  (`given: :checked`, `t:Herbrand.Values.given_option/0`): what it still
  reads and checks, who answers for a collision among the given values,
  and that between `Herbrand.Values.encode/2` and the solve no collision
  goes unanswered. The last is held on generated programs with ids of a
  few bits, where values share ids all the time: an answer is the
  definition's rows or a collision, and never other rows.

  A term a rule writes and only compares is a value the solve holds
  too, checked or not: each place one stands in has a program here in
  which it shares an id with a given value, and generated programs
  that only compare are held to the same answer.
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

  defmodule ListUnderEmpty do
    @moduledoc false
    use Herbrand.Rules
    include Herbrand.ValuesGivenTest.Terms

    relation out(func: symbol)
    output out

    rule out(f) do
      called(f, l)
      l != ["a"]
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

  defp lowered(module, values) do
    {:ok, lowered, boundary} = Answers.lowered(Link.link!(module), values)
    {lowered, boundary}
  end

  defp inputs(%IR.Program{statements: statements}),
    do: Enum.sort(for %IR.Input{relation: name} <- statements, do: name)

  defp given_inputs(lowered),
    do: Enum.filter(inputs(lowered), &String.ends_with?(&1, "__given"))

  defp collision_rules(%IR.Program{statements: statements}) do
    for %IR.Rule{
          heads: [%IR.Atom{relation: "herbrand__collision"}],
          body: [%IR.Atom{relation: relation} | _]
        } <- statements,
        uniq: true,
        do: relation
  end

  # The answer of the program lowered with `values`, its lowered form
  # solved by the reference engine: the inputs encoded, which may answer
  # for them, then the solve's.
  defp answer(program, inputs, values, edit \\ & &1),
    do: Answers.hosted(program, inputs, values, edit)

  # A lowered program without the rules that hold compared terms apart
  # from the values a solve holds: those that read a relation of them.
  defp unheld(%IR.Program{statements: statements} = program) do
    compared? = fn
      %IR.Atom{relation: relation} -> String.ends_with?(relation, "__compared")
      _other -> false
    end

    kept =
      Enum.reject(statements, fn
        %IR.Rule{body: body} -> Enum.any?(body, compared?)
        _other -> false
      end)

    %{program | statements: kept}
  end

  # The least salt at which `collide` share an id at `bits` bits and no
  # two of `apart` do.
  defp salt(program, type, bits, collide, apart) do
    id = fn value, salt ->
      Values.id(value, Values.type(program, type, salt: salt, bits: bits))
    end

    Enum.find(0..10_000, fn salt ->
      [one, other] = Enum.map(collide, &id.(&1, salt))
      held = Enum.map(apart, &id.(&1, salt))
      one == other and length(Enum.uniq(held)) == length(held)
    end)
  end

  describe "unchecked, as before" do
  end

  describe "checked" do
    test "a test of a value's constructor reads none either: the id answers it" do
      {lowered, boundary} = lowered(Tests, given: :checked)

      assert given_inputs(lowered) == []
      assert boundary.collision == nil
    end

    test "a rule that takes a value apart reads that constructor's rows, and no other's" do
      {lowered, boundary} = lowered(Reads, given: :checked)

      assert given_inputs(lowered) == ["where__at__given"]
      assert Map.values(boundary.given) == ["where__at__given"]
      # Its rows are given ones alone, and they were checked.
      assert collision_rules(lowered) == []
      assert boundary.collision == nil
    end

    test "a program that only writes a constructor with no field reads no row for it" do
      {lowered, boundary} = lowered(BuildsFieldless, given: :checked)

      # The constructor has one value, so no given row can be another
      # under its id, and no rule reads its relation.
      assert given_inputs(lowered) == []
      assert boundary.given == %{}
      assert collision_rules(lowered) == []

      inputs = %{
        "held" => [["a", {:nowhere}], ["b", {:at, "s"}]],
        "seen" => [["f", "s"], ["g", "t"]]
      }

      program = Link.link!(BuildsFieldless)
      direct = Answers.reference(program, inputs, check: false)
      assert answer(program, inputs, given: :checked) == direct
      assert {:ok, %{"both" => [["f"], ["g"]]}} = direct
    end

    test "an output's values are written back through every constructor's rows" do
      {lowered, boundary} = lowered(Writes, given: :checked)

      assert given_inputs(lowered) ==
               ~w[where__at__given where__never__given where__nowhere__given]

      assert collision_rules(lowered) == []

      assert Enum.sort(for %{relation: relation} <- boundary.constructors["where"], do: relation) ==
               ~w[where__at where__never where__nowhere]
    end

    test "a type that limits its values is counted by the solve that builds one, given with built" do
      {lowered, boundary} = lowered(CountsBuilt, given: :checked)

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

        for given <- [:checked, :unchecked] do
          assert answer(program, inputs, given: given) == direct, "#{given}"
        end
      end
    end

    test "a type that limits its values is counted by whoever gives them where the program builds none" do
      {lowered, boundary} = lowered(Counts, given: :checked)

      # Every value the solve holds is a given one: it reads no
      # constructor's rows, counts nothing and has no bound to answer.
      assert given_inputs(lowered) == []
      assert [] == for(%IR.Limit{} = limit <- lowered.statements, do: limit)
      assert collision_rules(lowered) == []
      assert boundary.collision == nil
      assert boundary.bound == nil
      assert boundary.limited == %{}
      assert boundary.uncounted == %{"mark" => 5}

      # Unchecked, the solve counts them itself, and the encoding leaves it to.
      {unchecked, theirs} = lowered(Counts, given: :unchecked)
      assert given_inputs(unchecked) == ~w[mark__blue__given mark__red__given]
      assert Enum.any?(unchecked.statements, &match?(%IR.Limit{relation: "mark__ids"}, &1))
      assert theirs.uncounted == %{}

      program = Link.link!(Counts)

      marks = fn n ->
        [["a", {:blue}], ["b", {:blue}] | for(i <- 2..n//1, do: ["c", {:red, i}])]
      end

      # Five different marks are at the limit, a sixth is past it, and
      # the answer is the definition's whoever counts.
      at = marks.(5)
      past = marks.(6)
      assert {:ok, %{"same" => [["a", "b"]]}} = Answers.reference(program, %{"held" => at})
      assert Answers.reference(program, %{"held" => past}) == {:bound, "mark"}

      assert {:ok, _given} = Values.encode(%{"held" => at}, boundary)
      assert Values.encode(%{"held" => past}, boundary) == {:bound, "mark"}
      assert Values.encode(%{"held" => past}, boundary, memo: false) == {:bound, "mark"}
      assert {:ok, _given} = Values.encode(%{"held" => past}, theirs)

      for given <- [:checked, :unchecked], held <- [at, past] do
        assert answer(program, %{"held" => held}, given: given) ==
                 Answers.reference(program, %{"held" => held}),
               "#{given}"
      end
    end
  end

  describe "two given values under one id" do
    setup do
      program = Link.link!(Carries)
      values = [{:at, "s1"}, {:at, "s2"}]
      salt = salt(program, "where", 1, values, [{:at, "s1"}, {:never, "x"}])

      inputs = %{
        "held" => [["f", {:at, "s1"}], ["g", {:at, "s2"}], ["h", {:never, "x"}]],
        "seen" => []
      }

      %{program: program, inputs: inputs, values: [bits: 1, salt: salt]}
    end
  end

  describe "a built value under a given one's id" do
  end

  describe "a term a rule only compares, under a given value's id" do
    # `{:at, "s1"}` is written by the rule and built by nothing; the
    # input gives `{:at, "s2"}`, and the salt puts the two under one id.
    @places [{:at, "s1"}, {:at, "s2"}]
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
    end
  end

  describe "a limit that only two values under one id reach" do
  end

  describe "on generated programs" do
  end
end
