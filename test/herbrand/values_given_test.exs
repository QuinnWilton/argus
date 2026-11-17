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

    relation held(func: symbol, where: where), mode: :mutable
    input held
    relation seen(func: symbol, site: symbol), mode: :mutable
    input seen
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

    type mark :: red(n: number) | blue(), limit: 5

    relation held(func: symbol, mark: mark), mode: :mutable
    input held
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

    type mark :: red(n: number) | blue(), limit: 5

    relation held(func: symbol, mark: mark), mode: :mutable
    input held
    relation n(n: number), mode: :mutable
    input n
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

    relation put(func: symbol, place: place), mode: :mutable
    input put
    relation both(func: symbol, pair: pair), mode: :mutable
    input both
    relation called(func: symbol, names: names), mode: :mutable
    input called
    relation seen(func: symbol, site: symbol), mode: :mutable
    input seen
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

    type where :: at(site: symbol), limit: 2

    relation held(func: symbol, where: where), mode: :mutable
    input held
    relation seen(func: symbol, site: symbol), mode: :mutable
    input seen
    relation more(func: symbol, site: symbol), mode: :mutable
    input more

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
    test "a program reads every constructor's given rows and holds each to one row for each id" do
      {lowered, boundary} = lowered(Carries, [])

      assert given_inputs(lowered) ==
               ~w[where__at__given where__never__given where__nowhere__given]

      assert collision_rules(lowered) == ~w[where__at where__never]
      assert boundary.collision == "herbrand__collision"
      refute boundary.checked
    end
  end

  describe "checked" do
    test "a program that only carries values reads no constructor's rows and checks nothing" do
      {lowered, boundary} = lowered(Carries, given: :checked)

      assert given_inputs(lowered) == []
      assert collision_rules(lowered) == []
      assert boundary.given == %{}
      assert boundary.collision == nil
      assert boundary.checked

      refute Enum.any?(lowered.statements, &match?(%IR.Relation{name: "where__" <> _}, &1))
      refute Enum.any?(lowered.statements, &match?(%IR.Output{relation: "herbrand__" <> _}, &1))
    end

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

    test "a program that builds a constructor's values holds them against the given ones" do
      {lowered, boundary} = lowered(Builds, given: :checked)

      assert given_inputs(lowered) == ["where__at__given"]
      assert collision_rules(lowered) == ["where__at"]
      assert boundary.collision == "herbrand__collision"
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

    test "refuses another word for `given:`" do
      assert_raise ArgumentError, ~r/`given:` is `:checked` or `:unchecked`/, fn ->
        Herbrand.Pass.lower(Link.link!(Carries), :flowlog, given: :maybe)
      end
    end

    test "refuses bits no id has and a salt that is no number, wherever ids are computed" do
      program = Link.link!(Carries)

      for opts <- [[bits: 0], [bits: 65], [bits: :all], [salt: -1], [salt: "pepper"]] do
        assert_raise ArgumentError, ~r/`(bits|salt):` is a number/, fn ->
          Herbrand.Pass.lower(program, :flowlog, opts)
        end

        assert_raise ArgumentError, ~r/`(bits|salt):` is a number/, fn ->
          Herbrand.Pass.boundary(program, :flowlog, opts)
        end

        assert_raise ArgumentError, ~r/`(bits|salt):` is a number/, fn ->
          Herbrand.FlowLog.prepare(program, values: opts)
        end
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

    test "are the solve's to answer for where the program is unchecked", ctx do
      {:ok, _lowered, boundary} = Answers.lowered(ctx.program, ctx.values)

      # The encoding hands both rows on, and the solve finds them.
      assert {:ok, given} = Values.encode(ctx.inputs, boundary)
      assert length(given["where__at__given"]) == 2
      assert answer(ctx.program, ctx.inputs, ctx.values) == {:collision, "where"}
    end

    test "are the encoding's to answer for where the program is checked, though it reads neither",
         ctx do
      values = [given: :checked] ++ ctx.values
      {:ok, lowered, boundary} = Answers.lowered(ctx.program, values)

      assert given_inputs(lowered) == []
      assert Values.encode(ctx.inputs, boundary) == {:collision, "where"}
      assert answer(ctx.program, ctx.inputs, values) == {:collision, "where"}

      # Were the rows given unchecked, the solve would join the two
      # functions on one id and answer a row the definition has none of.
      {:ok, unchecked} = Values.encode(ctx.inputs, %{boundary | checked: false})

      assert {:ok, %{"same" => [["f", "g"]]}} =
               Answers.reference(lowered, unchecked, check: false)

      assert Answers.reference(ctx.program, ctx.inputs) == {:ok, %{"same" => []}}
    end

    test "are found by `collided/1` over rows written another way", ctx do
      {:ok, _lowered, boundary} = Answers.lowered(ctx.program, ctx.values)
      {:ok, given} = Values.encode(ctx.inputs, boundary)

      rows =
        Map.new(boundary.given, fn {constructor, relation} ->
          {constructor, Map.get(given, relation, [])}
        end)

      assert Values.collided(rows) == {:collision, "where"}

      apart = Map.new(rows, fn {constructor, rows} -> {constructor, Enum.take(rows, 1)} end)
      assert Values.collided(apart) == :ok
      # The same row twice is one value.
      assert Values.collided(Map.new(apart, fn {c, rows} -> {c, rows ++ rows} end)) == :ok
    end
  end

  describe "a built value under a given one's id" do
    test "is the solve's to answer for, checked or not" do
      program = Link.link!(Builds)
      salt = salt(program, "where", 1, [{:at, "s1"}, {:at, "s2"}], [{:at, "s2"}, {:nowhere}])
      inputs = %{"held" => [["g", {:at, "s2"}], ["h", {:nowhere}]], "seen" => [["f", "s1"]]}

      # The definition: the built value is no value `held` holds.
      assert Answers.reference(program, inputs) == {:ok, %{"both" => []}}

      for given <- [:checked, :unchecked] do
        values = [given: given, bits: 1, salt: salt]
        {:ok, _lowered, boundary} = Answers.lowered(program, values)

        # The given values alone share no id: the encoding has no answer.
        assert {:ok, _given} = Values.encode(inputs, boundary)
        assert answer(program, inputs, values) == {:collision, "where"}
      end
    end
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
      test "#{name}, is the solve's to answer for, checked or not" do
        program = Link.link!(unquote(module))
        inputs = unquote(Macro.escape(inputs))
        salt = salt(program, "place", 1, @places, [{:at, "s2"}, {:nowhere}])

        # The definition tells the two values apart.
        assert Answers.reference(program, inputs) == {:ok, %{"out" => unquote(definition)}}

        for given <- [:checked, :unchecked] do
          values = [given: given, bits: 1, salt: salt]
          {:ok, _lowered, boundary} = Answers.lowered(program, values)

          # The given values alone share no id: the encoding has no answer.
          assert {:ok, _given} = Values.encode(inputs, boundary)
          assert answer(program, inputs, values) == {:collision, "place"}

          # With room for both, the answer is the definition's.
          assert answer(program, inputs, given: given) ==
                   {:ok, %{"out" => unquote(definition)}}
        end
      end
    end

    test "a list of constants under the empty list's id is a collision too" do
      program = Link.link!(ListUnderEmpty)
      inputs = %{"called" => [["g", []]]}

      id = fn salt -> Values.id(["a"], Values.type(program, "names", salt: salt, bits: 1)) end
      salt = Enum.find(0..100, &(id.(&1) == 0))

      assert Answers.reference(program, inputs) == {:ok, %{"out" => [["g"]]}}

      for given <- [:checked, :unchecked] do
        assert answer(program, inputs, given: given, bits: 1, salt: salt) ==
                 {:collision, "names"}

        assert answer(program, inputs, given: given) == {:ok, %{"out" => [["g"]]}}
      end
    end

    test "a checked program reads the given rows of a constructor it compares a term of" do
      {lowered, boundary} = lowered(PositiveConstant, given: :checked)

      assert given_inputs(lowered) == ["place__at__given"]
      assert boundary.collision == "herbrand__collision"

      # The term is a row of a relation of its own, and no row of its
      # constructor's: nothing reads it but the rule that holds it apart.
      assert [%IR.Fact{args: [%IR.Int{value: id}, %IR.Str{value: "s1"}]}] =
               for(
                 %IR.Fact{relation: "place__at__compared"} = fact <- lowered.statements,
                 do: fact
               )

      assert id == Values.id({:at, "s1"}, Values.type(Link.link!(PositiveConstant), "place"))
      assert collision_rules(lowered) == ["place__at__compared"]
      refute Enum.any?(lowered.statements, &match?(%IR.Fact{relation: "place__at"}, &1))
    end

    test "a constructor with no field has one value, and nothing is held for it" do
      {lowered, boundary} = lowered(Tests, given: :checked)

      assert given_inputs(lowered) == []
      assert boundary.collision == nil
      refute Enum.any?(lowered.statements, &match?(%IR.Relation{name: "where__" <> _}, &1))
    end
  end

  describe "a limit that only two values under one id reach" do
    test "is no bound: the solve counts nothing where it finds a collision, and answers that" do
      program = Link.link!(Grows)

      # The built `{:at, "s1"}` under the given `{:at, "s2"}`'s id, and
      # the two values the join then builds under two more.
      salt =
        salt(program, "where", 2, [{:at, "s1"}, {:at, "s2"}], [
          {:at, "s1"},
          {:at, "s3"},
          {:at, "s4"}
        ])

      inputs = %{
        "held" => [["g", {:at, "s2"}]],
        "seen" => [["f", "s1"]],
        "more" => [["g", "s3"], ["g", "s4"]]
      }

      # The definition holds two values, which the limit has room for.
      rows = {:ok, %{"made" => [["f", {:at, "s1"}]], "grown" => []}}
      assert Answers.reference(program, inputs) == rows

      for given <- [:checked, :unchecked] do
        # Three ids where the type has room for two: the limit would be
        # the answer, of a count the definition never reaches.
        assert answer(program, inputs, given: given, bits: 2, salt: salt) ==
                 {:collision, "where"}

        assert answer(program, inputs, given: given) == rows
      end
    end

    test "is still the bound where no two values share an id" do
      program = Link.link!(Grows)

      inputs = %{
        "held" => [["g", {:at, "s2"}]],
        "seen" => [["f", "s1"], ["f", "s3"]],
        "more" => []
      }

      assert Answers.reference(program, inputs) == {:bound, "where"}

      for given <- [:checked, :unchecked] do
        assert answer(program, inputs, given: given) == {:bound, "where"}
      end
    end
  end

  describe "on generated programs" do
    property "at 64 bits a checked program answers as the definition does" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.program(),
              max_runs: Property.runs(100)
            ) do
        direct = Answers.reference(program, inputs, check: false)

        # A stop whose collisions the engine withheld is the
        # definition's stop at this width, marked.
        assert answer(program, inputs, given: :checked) in [direct, {:provisional, direct}],
               "#{Property.show(program, :values)}\ninputs: #{inspect(inputs, limit: :infinity)}"
      end
    end

    property "at a few bits an answer is the definition's, a collision or a stop marked " <>
               "provisional, checked or not" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.program(),
              bits <- StreamData.integer(1..6),
              salt <- StreamData.integer(0..50),
              max_runs: Property.runs(150)
            ) do
        direct = Answers.reference(program, inputs, check: false)

        for given <- [:checked, :unchecked] do
          lowered = answer(program, inputs, given: given, bits: bits, salt: salt)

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

    test "collisions are forced, and found on both sides of the boundary" do
      :rand.seed(:exsss, {7, 8, 9})
      choices = fn -> for _ <- 1..500, do: :rand.uniform(256) - 1 end
      made = for _ <- 1..200, do: GenerateValues.build(choices.())

      outcomes =
        for %{program: program, inputs: inputs} <- made do
          values = [given: :checked, bits: 2]
          {:ok, _lowered, boundary} = Answers.lowered(program, values)

          case Answers.given(inputs, boundary) do
            {:collision, _type} ->
              :given

            {:bound, _type} ->
              :bound

            {:ok, _rows} ->
              if match?({:collision, _}, answer(program, inputs, values)), do: :built, else: :none
          end
        end

      counts = Enum.frequencies(outcomes)
      # Answered by the encoding, answered by the solve, and not at all.
      assert Map.get(counts, :given, 0) > 20
      assert Map.get(counts, :built, 0) > 5
      assert Map.get(counts, :none, 0) > 5
    end

    property "a program that only compares answers as the definition does at 64 bits" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.comparing(),
              given <- StreamData.member_of([:checked, :unchecked]),
              max_runs: Property.runs(100)
            ) do
        direct = Answers.reference(program, inputs, check: false)

        assert answer(program, inputs, given: given) == direct,
               "#{Property.show(program, :values)}\ninputs: #{inspect(inputs, limit: :infinity)}"
      end
    end

    property "a program that only compares answers the definition's rows or a collision at a few bits" do
      check all(
              %{program: program, inputs: inputs} <- GenerateValues.comparing(),
              bits <- StreamData.integer(1..6),
              salt <- StreamData.integer(0..50),
              max_runs: Property.runs(300)
            ) do
        direct = Answers.reference(program, inputs, check: false)

        for given <- [:checked, :unchecked] do
          lowered = answer(program, inputs, given: given, bits: bits, salt: salt)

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

    # What the property above is worth: the same programs, lowered, with
    # the rules that hold a compared term apart taken out again. For
    # each place a compared term stands in, some of them then answer
    # rows the definition does not give, at each of these widths; so a
    # lowering that left a place unheld would not pass the property by
    # the luck of a seed.
    test "without the rules that hold compared terms apart, every place one stands in answers other rows" do
      for place <- GenerateValues.comparisons() do
        :rand.seed(:exsss, {7, 8, 9})
        choices = fn -> for _ <- 1..120, do: :rand.uniform(256) - 1 end
        made = for _ <- 1..150, do: GenerateValues.build_comparing(choices.(), [place])

        for bits <- [1, 2, 3] do
          answers =
            for {%{program: program, inputs: inputs}, salt} <- Enum.with_index(made) do
              direct = Answers.reference(program, inputs, check: false)
              values = [given: :checked, bits: bits, salt: salt]
              right? = &(match?({:collision, _type}, &1) or &1 == direct)

              {right?.(answer(program, inputs, values)),
               right?.(answer(program, inputs, values, &unheld/1))}
            end

          assert Enum.all?(answers, &elem(&1, 0)), "#{place} at #{bits} bits"

          assert Enum.any?(answers, &(not elem(&1, 1))),
                 "no program of #{place} at #{bits} bits tells a lowering that leaves it unheld"
        end
      end
    end
  end
end
