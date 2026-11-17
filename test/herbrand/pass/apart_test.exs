defmodule Herbrand.Pass.ApartTest do
  @moduledoc """
  A value held apart from a constructor's term with `_` in it
  (`s != {:circle, _}`): the reference engine reads it from its
  definition (the value is none the term spells), the constructor pass
  rewrites it to the matches that say so (a variable is of another
  constructor where its id says so), and both are held
  here to each other and to the definition worked out in Elixir, on
  generated values and terms. Then what the lowering leaves, and what
  the checker still refuses.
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

  defmodule Levels do
    @moduledoc false
    use Herbrand.Rules

    type step :: stop() | go(to: symbol) | back(to: symbol, by: number)

    relation edge(from: symbol, step: step), mode: :mutable
    input edge

    # Built below the negation: a value of the first level.
    relation first(node: symbol, step: step)
    rule first(n, {:go, n}), do: edge(n, _)
    rule first(n, s), do: edge(n, s)

    relation leaves(node: symbol)
    rule leaves(n), do: first(n, {:stop})

    # Built above it: a constructor no rule below builds a value of
    # that the inputs do not give.
    relation second(node: symbol, step: step)

    rule second(n, {:back, n, 7}) do
      edge(n, _)
      not leaves(n)
    end

    rule second(n, s), do: first(n, s)

    # The same test at both levels: below, where no `back` of the
    # second level can be held, and above, where one can.
    relation low(node: symbol, step: step)

    rule low(n, s) do
      first(n, s)
      s != {:go, _}
    end

    relation high(node: symbol, step: step)

    rule high(n, s) do
      second(n, s)
      s != {:go, _}
    end

    output low
    output high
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

  defp errors(program), do: program |> Check.diagnostics() |> Enum.filter(&Diagnostic.error?/1)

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
    test "asks the id which constructor the value is of, reads the term's own with a field apart, and negates nothing" do
      program = program(apart(term("rect", [var("k"), wild()])))
      {:ok, lowered, _boundary} = Answers.lowered(program)

      rules =
        for %IR.Rule{heads: [%IR.Atom{relation: "out"} | _], body: body} <- lowered.statements,
            do: body

      read = fn body ->
        for %IR.Atom{relation: "shape__" <> constructor} <- body, do: constructor
      end

      assert rules |> Enum.map(read) |> Enum.sort() == [[], ["rect"]]
      refute Enum.any?(List.flatten(rules), &is_struct(&1, IR.Not))

      # The rule of the term's own constructor holds its first field
      # apart from `k`.
      [own] = Enum.filter(rules, &(read.(&1) == ["rect"]))
      assert Enum.any?(own, &match?(%IR.Compare{op: :ne}, &1))

      # The rule of every other constructor reads no relation: `rect` is
      # the second of the type's five, and the place is in the id's low
      # three bits.
      [other] = Enum.filter(rules, &(read.(&1) == []))

      assert %IR.Compare{
               op: :ne,
               left: %IR.BinOp{
                 op: :band,
                 left: %IR.Cast{expr: %IR.Var{name: "s"}, type: :uint64},
                 right: %IR.Int{value: 7}
               },
               right: %IR.Int{value: 1}
             } in other

      # No relation of the other constructors' ids is made.
      refute Enum.any?(
               lowered.statements,
               &match?(%IR.Relation{name: "shape__rect__other" <> _}, &1)
             )
    end

    test "of several values held apart is one rule, not one for each choice of constructors" do
      %IR.Program{statements: statements} = base = Link.link!(Base)

      rule = %IR.Rule{
        heads: [%IR.Atom{relation: "out", args: [var("t"), var("k")]}],
        body: [
          %IR.Atom{relation: "given", args: [var("t"), var("s")]},
          %IR.Atom{relation: "key", args: [var("k")]},
          apart(term("circle", [wild()])),
          apart(term("rect", [wild(), wild()])),
          apart(term("named", [wild(), wild()]))
        ]
      }

      program = %{base | statements: statements ++ [rule]}
      {:ok, lowered, _boundary} = Answers.lowered(program)

      assert [body] =
               for(
                 %IR.Rule{heads: [%IR.Atom{relation: "out"} | _], body: body} <-
                   lowered.statements,
                 do: body
               )

      # Three tests of the one id, and no relation of the type's read.
      assert for(%IR.Atom{relation: "shape__" <> read} <- body, do: read) == []

      assert Enum.sort(
               for %IR.Compare{
                     op: :ne,
                     left: %IR.BinOp{op: :band, right: %IR.Int{value: 7}},
                     right: %IR.Int{value: place}
                   } <- body,
                   do: place
             ) == [0, 1, 2]

      shapes = [
        {:circle, 1},
        {:rect, 1, 2},
        {:named, "a", {:dot}},
        {:dot},
        {:put, {0, 1}, {:dot}}
      ]

      given = Enum.with_index(shapes, fn shape, tag -> [tag, shape] end)
      inputs = %{"given" => given, "key" => [[0]], "single" => []}

      assert errors(program) == []
      expected = {:ok, %{"out" => [[3, 0], [4, 0]]}}
      assert Answers.reference(program, inputs, check: false) == expected
      assert lowered_answer(program, inputs) == expected
    end

    test "is the same test at every level, whichever levels build the constructors" do
      program = Link.link!(Levels)
      {:ok, lowered, _boundary} = Answers.lowered(program)

      # `go` is the second of three: two bits tell them apart.
      tests = fn head ->
        for %IR.Rule{heads: [%IR.Atom{relation: ^head} | _], body: body} <- lowered.statements,
            %IR.Compare{
              op: :ne,
              left: %IR.BinOp{op: :band, right: %IR.Int{value: 3}},
              right: %IR.Int{value: place}
            } <- body,
            do: place
      end

      assert tests.("low") == [1]
      assert tests.("high") == [1]

      refute Enum.any?(
               lowered.statements,
               &match?(%IR.Relation{name: "step__go__other" <> _}, &1)
             )

      inputs = %{"edge" => [["a", {:stop}], ["b", {:go, "x"}], ["c", {:back, "y", 1}]]}

      expected =
        {:ok,
         %{
           "low" => [["a", {:stop}], ["c", {:back, "y", 1}]],
           "high" => [
             ["a", {:stop}],
             ["b", {:back, "b", 7}],
             ["c", {:back, "c", 7}],
             ["c", {:back, "y", 1}]
           ]
         }}

      assert errors(program) == []
      assert Answers.reference(program, inputs, check: false) == expected
      assert lowered_answer(program, inputs) == expected
    end

    test "of a value that is no variable matches each other constructor in turn" do
      %IR.Program{statements: statements} = base = Link.link!(Base)

      # `{:named, "a", s} != {:named, _, {:circle, _}}`: the value is a
      # term the rule spells, and what is inside it is held apart.
      rule = %IR.Rule{
        heads: [%IR.Atom{relation: "out", args: [var("t"), var("k")]}],
        body: [
          %IR.Atom{relation: "given", args: [var("t"), var("s")]},
          %IR.Atom{relation: "key", args: [var("k")]},
          %IR.Compare{
            op: :ne,
            left: term("named", [%IR.Str{value: "a"}, var("s")]),
            right: term("named", [wild(), term("circle", [wild()])])
          }
        ]
      }

      program = %{base | statements: statements ++ [rule]}
      inputs = %{"given" => [[0, {:circle, 1}], [1, {:dot}]], "key" => [[0]], "single" => []}

      assert errors(program) == []
      expected = {:ok, %{"out" => [[1, 0]]}}
      assert Answers.reference(program, inputs, check: false) == expected
      assert lowered_answer(program, inputs) == expected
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

  describe "two terms of constants held apart" do
    # Whether two terms of constants are one value is asked of the
    # values they spell: a cast is the value under it, a constructor is
    # the one its union declares however the term spells it, and a
    # float is its number at its field's width.
    defp spelling(literals) do
      field = &%IR.Field{name: &1, type: &2}
      term = &%IR.Construct{constructor: &1, args: &2}

      rules =
        for {literal, k} <- Enum.with_index(literals) do
          %IR.Rule{
            heads: [%IR.Atom{relation: "out", args: [var("s"), %IR.Int{value: k}]}],
            body: [
              %IR.Atom{relation: "seen", args: [var("s")]},
              %IR.Atom{relation: "held", args: [var("x")]},
              literal.(term)
            ]
          }
        end

      %IR.Program{
        statements:
          [
            %IR.TypeDecl{
              name: "u",
              kind: :alias,
              type: {:union, [{"a", [{"n", :int32}]}, {"b", []}]}
            },
            %IR.TypeDecl{
              name: "w",
              kind: :alias,
              type: {:union, [{"f", [{"x", :f32}]}, {"g", [{"y", :f64}]}]}
            },
            %IR.TypeDecl{name: "ns", kind: :alias, type: {:list, :int32, nil}},
            %IR.Relation{name: "seen", fields: [field.("s", :symbol)], mode: :mutable},
            %IR.Input{relation: "seen"},
            %IR.Relation{name: "held", fields: [field.("l", {:named, "ns"})], mode: :mutable},
            %IR.Input{relation: "held"},
            %IR.Relation{name: "out", fields: [field.("s", :symbol), field.("k", :int32)]},
            %IR.Output{relation: "out"}
          ] ++ rules
      }
    end

    defp lowered_rows(program, inputs) do
      {:ok, lowered, boundary} = Answers.lowered(program)
      {:ok, given} = Answers.given(inputs, boundary)
      lowered |> Answers.reference(given, check: false) |> Answers.decoded(boundary)
    end

    test "are one value or two by what they spell, lowered as the definition reads them" do
      int = &%IR.Int{value: &1}
      float = &%IR.Float{text: &1}
      ne = &%IR.Compare{op: :ne, left: &1, right: &2}
      list = fn elements -> List.foldr(elements, %IR.Nil{}, &%IR.Cons{head: &1, tail: &2}) end

      cases = [
        # One value: the rule derives nothing.
        {false,
         &ne.(%IR.Cast{expr: &1.("a", [int.(1)]), type: {:named, "u"}}, &1.("a", [int.(1)]))},
        {false, &ne.(&1.("A", [int.(1)]), &1.("a", [int.(1)]))},
        {false, &ne.(&1.("f", [float.("1.0")]), &1.("f", [float.("1.00")]))},
        {false, &ne.(&1.("f", [float.("0.1")]), &1.("f", [float.("0.10000000001")]))},
        {false,
         fn _term ->
           ones = %IR.Cast{expr: list.([int.(1)]), type: {:named, "ns"}}
           ne.(ones, ones)
         end},
        # Two values: the rule derives its row.
        {true, &ne.(&1.("a", [int.(1)]), &1.("a", [int.(2)]))},
        {true, &ne.(&1.("b", []), &1.("a", [int.(1)]))},
        {true, &ne.(&1.("g", [float.("0.1")]), &1.("g", [float.("0.10000000001")]))},
        {true, &ne.(&1.("f", [float.("1.0")]), &1.("f", [float.("2.0")]))},
        # A list says its type by a cast, on either side of a variable.
        {true,
         fn _term -> ne.(var("x"), %IR.Cast{expr: list.([int.(1)]), type: {:named, "ns"}}) end},
        {true,
         fn _term ->
           ne.(
             %IR.Cast{expr: list.([int.(1)]), type: {:named, "ns"}},
             %IR.Cast{expr: list.([int.(2)]), type: {:named, "ns"}}
           )
         end}
      ]

      program = spelling(Enum.map(cases, &elem(&1, 1)))
      assert codes(program) == []

      expected = for {{true, _literal}, k} <- Enum.with_index(cases), do: ["s", k]
      inputs = %{"seen" => [["s"]], "held" => [[[1]], [[2]]]}

      assert Answers.reference(program, inputs) == {:ok, %{"out" => expected}}
      assert lowered_rows(program, inputs) == {:ok, %{"out" => expected}}
    end

    test "an equality of two terms takes them apart whatever case names the constructor" do
      eq = &%IR.Compare{op: :eq, left: &1, right: &2}

      # `v` is given a term by its first equality, so the second holds
      # two terms equal: `{:A, n} = {:a, 1}`.
      program =
        spelling([
          fn term ->
            %IR.Or{
              alternatives: [
                [
                  eq.(var("x"), %IR.Cons{head: var("n"), tail: %IR.Wildcard{}}),
                  eq.(var("v"), term.("A", [var("n")])),
                  eq.(var("v"), term.("a", [%IR.Int{value: 1}]))
                ]
              ]
            }
          end
        ])

      assert codes(program) == []
      inputs = %{"seen" => [["s"]], "held" => [[[1]], [[2]]]}
      assert Answers.reference(program, inputs) == {:ok, %{"out" => [["s", 0]]}}
      assert lowered_rows(program, inputs) == {:ok, %{"out" => [["s", 0]]}}
    end
  end
end
