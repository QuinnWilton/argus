defmodule Herbrand.Pass.ApartTest do
  @moduledoc """
  A value held apart from a constructor's term with `_` in it
  (`s != {:circle, _}`): the reference engine reads it from its
  definition (the value is none the term spells), the constructor pass
  rewrites it to the matches that say so, and both are held here to
  each other and to the definition worked out in Elixir, on generated
  values and terms. Then what the lowering leaves, and what the checker
  still refuses.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Test.Answers
  alias Herbrand.Test.Property

  defmodule Base do
    @moduledoc false
    use Herbrand.Rules

    type place :: record(x: number, y: number)

    type shape ::
           circle(r: number)
           | rect(w: number, h: number)
           | named(name: symbol, of: shape)
           | put(place: place, of: shape)
           | dot()

    type only :: one(n: number)

    relation given(tag: number, shape: shape), mode: :mutable
    input given
    relation key(k: number), mode: :mutable
    input key
    relation single(only: only), mode: :mutable
    input single

    relation out(tag: number, k: number)
    output out
  end

  defmodule Recursive do
    @moduledoc false
    use Herbrand.Rules

    type step :: stop() | go(to: symbol) | back(to: symbol, by: number)

    relation edge(from: symbol, step: step), mode: :mutable
    input edge

    relation reach(node: symbol)
    output reach

    fact reach("a")

    # The test is of what the recursion itself reaches: a negation of a
    # relation here would not stratify.
    rule reach(to) do
      reach(from)
      edge(from, step)
      step != {:stop}
      step != {:back, _, 0}
      (step = {:go, to}) or (step = {:back, to, _})
    end
  end

  defp var(name), do: %IR.Var{name: name}
  defp wild, do: %IR.Wildcard{}
  defp int(value), do: %IR.Int{value: value}
  defp term(name, args), do: %IR.Construct{constructor: name, args: args}

  # `out(t, k) :- given(t, s), key(k), <the comparison>.`
  defp program(compare) do
    %IR.Program{statements: statements} = base = Link.link!(Base)

    rule = %IR.Rule{
      heads: [%IR.Atom{relation: "out", args: [var("t"), var("k")]}],
      body: [
        %IR.Atom{relation: "given", args: [var("t"), var("s")]},
        %IR.Atom{relation: "key", args: [var("k")]},
        compare
      ]
    }

    %{base | statements: statements ++ [rule]}
  end

  defp apart(pattern, flipped? \\ false) do
    if flipped?,
      do: %IR.Compare{op: :ne, left: pattern, right: var("s")},
      else: %IR.Compare{op: :ne, left: var("s"), right: pattern}
  end

  defp errors(program), do: program |> Check.check() |> Enum.filter(&Diagnostic.error?/1)

  defp codes(program), do: program |> errors() |> Enum.map(& &1.code) |> Enum.uniq()

  defp lowered_answer(program, inputs) do
    {:ok, lowered, boundary} = Answers.lowered(program)
    {:ok, inputs} = Answers.given(inputs, boundary)

    lowered
    |> Answers.reference(inputs, check: false)
    |> Answers.decoded(boundary)
  end

  # ---------------------------------------------------------------------------
  # Generated values and terms
  # ---------------------------------------------------------------------------

  defp number, do: StreamData.integer(0..2)
  defp name, do: StreamData.member_of(["a", "b"])

  defp shape(0) do
    StreamData.one_of([
      StreamData.map(number(), &{:circle, &1}),
      StreamData.map({number(), number()}, fn {w, h} -> {:rect, w, h} end),
      StreamData.constant({:dot})
    ])
  end

  defp shape(depth) do
    inner = shape(depth - 1)

    StreamData.one_of([
      shape(0),
      StreamData.map({name(), inner}, fn {name, of} -> {:named, name, of} end),
      StreamData.map({number(), number(), inner}, fn {x, y, of} -> {:put, {x, y}, of} end)
    ])
  end

  # A term's part: `_`, a constant, or (for a number) the rule's `k`.
  defp number_part do
    StreamData.frequency([
      {3, StreamData.constant(:any)},
      {3, number()},
      {1, StreamData.constant(:k)}
    ])
  end

  defp name_part, do: StreamData.frequency([{1, StreamData.constant(:any)}, {1, name()}])

  defp place_part do
    StreamData.frequency([
      {1, StreamData.constant(:any)},
      {2, StreamData.map({number_part(), number_part()}, fn {x, y} -> {:record, x, y} end)}
    ])
  end

  defp pattern(0) do
    StreamData.one_of([
      StreamData.map(number_part(), &{:circle, &1}),
      StreamData.map({number_part(), number_part()}, fn {w, h} -> {:rect, w, h} end),
      StreamData.constant({:dot})
    ])
  end

  defp pattern(depth) do
    inner = StreamData.frequency([{1, StreamData.constant(:any)}, {3, pattern(depth - 1)}])

    StreamData.one_of([
      pattern(0),
      StreamData.map({name_part(), inner}, fn {name, of} -> {:named, name, of} end),
      StreamData.map({place_part(), inner}, fn {place, of} -> {:put, place, of} end)
    ])
  end

  # The term a generated pattern spells.
  defp spelled(:any), do: wild()
  defp spelled(:k), do: var("k")
  defp spelled(n) when is_integer(n), do: int(n)
  defp spelled(s) when is_binary(s), do: %IR.Str{value: s}
  defp spelled({:record, x, y}), do: %IR.Tuple{elements: [spelled(x), spelled(y)]}

  defp spelled(pattern) when is_tuple(pattern) do
    [tag | fields] = Tuple.to_list(pattern)
    term(Atom.to_string(tag), Enum.map(fields, &spelled/1))
  end

  # The definition: whether the pattern spells the value, given `k`.
  defp spells?(:any, _value, _k), do: true
  defp spells?(:k, value, k), do: value == k
  defp spells?({:record, x, y}, {vx, vy}, k), do: spells?(x, vx, k) and spells?(y, vy, k)

  defp spells?(pattern, value, k) when is_tuple(pattern) and is_tuple(value) do
    tuple_size(pattern) == tuple_size(value) and elem(pattern, 0) == elem(value, 0) and
      pattern
      |> Tuple.to_list()
      |> Enum.zip(Tuple.to_list(value))
      |> Enum.drop(1)
      |> Enum.all?(fn {part, held} -> spells?(part, held, k) end)
  end

  defp spells?(constant, value, _k), do: constant == value

  defp open?(:any), do: true

  defp open?(pattern) when is_tuple(pattern),
    do: pattern |> Tuple.to_list() |> Enum.any?(&open?/1)

  defp open?(_other), do: false

  property "a value is apart from a term exactly where the term does not spell it" do
    check all(
            pattern <- pattern(2),
            shapes <- StreamData.list_of(shape(2), max_length: 8),
            keys <- StreamData.map(StreamData.list_of(number(), max_length: 3), &Enum.uniq/1),
            flipped? <- StreamData.boolean(),
            max_runs: Property.runs(300)
          ) do
      program = program(apart(spelled(pattern), flipped?))
      given = shapes |> Enum.uniq() |> Enum.with_index(fn shape, tag -> [tag, shape] end)
      inputs = %{"given" => given, "key" => Enum.map(keys, &[&1]), "single" => []}

      expected =
        for [tag, shape] <- given, k <- keys, not spells?(pattern, shape, k), do: [tag, k]

      assert errors(program) == []

      assert {:ok, %{"out" => rows}} = Answers.reference(program, inputs, check: false)
      assert Enum.sort(rows) == Enum.sort(expected)

      assert {:ok, %{"out" => lowered}} = lowered_answer(program, inputs)
      assert Enum.sort(lowered) == Enum.sort(expected)
    end
  end

  test "the generated terms hold `_` in most runs, at every depth" do
    patterns = Enum.take(pattern(2), 300)
    assert Enum.count(patterns, &open?/1) > 150
    assert Enum.count(patterns, &match?({:named, _, of} when of != :any, &1)) > 20
    assert Enum.count(patterns, &match?({:put, {:record, _, _}, _}, &1)) > 20
  end

  describe "the lowering" do
    test "reads the other constructors and the term's own with a field apart, and negates nothing" do
      program = program(apart(term("rect", [var("k"), wild()])))
      {:ok, lowered, _boundary} = Answers.lowered(program)

      rules =
        for %IR.Rule{heads: [%IR.Atom{relation: "out"} | _], body: body} <- lowered.statements,
            do: body

      read = fn body ->
        for %IR.Atom{relation: "shape__" <> constructor} <- body, do: constructor
      end

      assert rules |> Enum.map(read) |> Enum.sort() ==
               [["circle"], ["dot"], ["named"], ["put"], ["rect"]]

      refute Enum.any?(List.flatten(rules), &is_struct(&1, IR.Not))

      # The rule of the term's own constructor holds its first field
      # apart from `k`.
      [own] = Enum.filter(rules, &(read.(&1) == ["rect"]))
      assert Enum.any?(own, &match?(%IR.Compare{op: :ne}, &1))
    end

    test "of a term that spells every value of its type derives nothing" do
      %IR.Program{statements: statements} = base = Link.link!(Base)

      rule = %IR.Rule{
        heads: [%IR.Atom{relation: "out", args: [int(0), int(0)]}],
        body: [
          %IR.Atom{relation: "single", args: [var("s")]},
          apart(term("one", [wild()]))
        ]
      }

      program = %{base | statements: statements ++ [rule]}
      inputs = %{"given" => [], "key" => [], "single" => [[{:one, 1}], [{:one, 2}]]}

      assert errors(program) == []
      assert {:ok, %{"out" => []}} = Answers.reference(program, inputs, check: false)
      assert {:ok, %{"out" => []}} = lowered_answer(program, inputs)
    end

    test "stands inside a recursion, where a negated relation would not" do
      program = Link.link!(Recursive)

      inputs = %{
        "edge" => [
          ["a", {:go, "b"}],
          ["a", {:stop}],
          ["b", {:back, "c", 1}],
          ["b", {:back, "d", 0}],
          ["d", {:go, "e"}]
        ]
      }

      assert errors(program) == []
      expected = {:ok, %{"reach" => [["a"], ["b"], ["c"]]}}
      assert Answers.reference(program, inputs, check: false) == expected
      assert lowered_answer(program, inputs) == expected
    end
  end

  describe "the checker" do
    test "takes `_` in a constructor's term on either side of `!=`" do
      assert codes(program(apart(term("circle", [wild()])))) == []
      assert codes(program(apart(term("circle", [wild()]), true))) == []

      nested =
        term("put", [%IR.Tuple{elements: [wild(), int(1)]}, term("named", [wild(), wild()])])

      assert codes(program(apart(nested))) == []
    end

    test "refuses `_` on both sides, and says what `!=` does take" do
      compare = %IR.Compare{
        op: :ne,
        left: term("circle", [wild()]),
        right: term("rect", [wild(), int(1)])
      }

      assert [%Diagnostic{code: "H033", notes: notes}] = errors(program(compare))
      assert Enum.any?(notes, &(&1 =~ "none the term spells"))
    end

    test "refuses a term of another type than the value's" do
      assert [%Diagnostic{code: "H102", message: message}] =
               errors(program(apart(term("one", [wild()]))))

      assert message =~ "`:one` makes a `only`"
    end

    test "refuses a field that is not the constructor's" do
      assert codes(program(apart(term("circle", [%IR.Str{value: "a"}, wild()])))) == ["H101"]
      assert codes(program(apart(term("rect", [%IR.Str{value: "a"}, wild()])))) == ["H102"]
    end

    test "refuses `_` under an order: a value has none" do
      compare = %IR.Compare{op: :lt, left: var("s"), right: term("circle", [wild()])}
      assert codes(program(compare)) != []
    end
  end
end
