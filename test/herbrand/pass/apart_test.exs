defmodule Herbrand.Pass.ApartTest do
  @moduledoc """
  A value held apart from a constructor's term with `_` in it
  (`s != {:circle, _}`): the reference engine reads it from its
  definition (the value is none the term spells), the constructor pass
  rewrites it to the matches that say so (a variable is of another
  constructor where its id says so), and both are held
  here to each other and to the definition worked out in Elixir, on
  generated values and terms. The value held apart is a variable a row
  gives, or a term the rule builds around it, written where it is
  compared or given to a variable by an equality: a field read out of
  such a value is a term too, a list or a constructor two unions name
  among them, which says no type of its own. Then what the lowering
  leaves, and what the checker still refuses.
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
           | row(of: shapes)
           | dot()

    type shapes :: list(shape)

    type only :: one(n: number)

    # Named as two of `shape`'s constructors are: a term of either name
    # says its union only by where it stands.
    type mark :: circle(name: symbol) | dot()

    input given(tag: number, shape: shape)
    input key(k: number)
    input single(only: only)
    input marked(mark: mark)

    relation out(tag: number, k: number)
    output out
  end

  defmodule Recursive do
    @moduledoc false
    use Herbrand.Rules

    type step :: stop() | go(to: symbol) | back(to: symbol, by: number)

    input edge(from: symbol, step: step)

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

    input edge(from: symbol, step: step)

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
      body:
        [
          %IR.Atom{relation: "given", args: [var("t"), var("s")]},
          %IR.Atom{relation: "key", args: [var("k")]}
        ] ++ List.wrap(compare)
    }

    %{base | statements: statements ++ [rule]}
  end

  # A value held apart from a pattern: where it is written (`:written`),
  # or through the variable an equality gives it to (`:assigned`).
  defp held_apart(value, pattern, how, flipped?) do
    differ = fn value ->
      if flipped?,
        do: %IR.Compare{op: :ne, left: pattern, right: value},
        else: %IR.Compare{op: :ne, left: value, right: pattern}
    end

    case how do
      :written -> [differ.(value)]
      :assigned -> [%IR.Compare{op: :eq, left: var("v"), right: value}, differ.(var("v"))]
    end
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
      StreamData.map({number(), number(), inner}, fn {x, y, of} -> {:put, {x, y}, of} end),
      StreamData.map(StreamData.list_of(inner, max_length: 2), &{:row, &1})
    ])
  end

  # What a rule holds apart: the given value (`:s`), or a term built
  # around it. A built term is of a constructor `shape` alone names, so
  # the term says its type wherever it is written.
  defp subject do
    StreamData.frequency([{1, StreamData.constant(:s)}, {3, built(2)}])
  end

  defp built(depth) do
    inner =
      if depth == 0,
        do: StreamData.frequency([{2, StreamData.constant(:s)}, {1, shape(0)}]),
        else: StreamData.frequency([{1, StreamData.constant(:s)}, {2, built(depth - 1)}])

    StreamData.one_of([
      StreamData.map({name(), inner}, fn {name, of} -> {:named, name, of} end),
      StreamData.map({number(), number(), inner}, fn {x, y, of} -> {:put, {x, y}, of} end),
      StreamData.map(StreamData.list_of(inner, max_length: 2), &{:row, &1})
    ])
  end

  # The value a subject is of a given shape.
  defp value_of(:s, shape), do: shape
  defp value_of(parts, shape) when is_list(parts), do: Enum.map(parts, &value_of(&1, shape))

  defp value_of(term, shape) when is_tuple(term) and is_atom(elem(term, 0)) do
    [tag | fields] = Tuple.to_list(term)
    List.to_tuple([tag | Enum.map(fields, &value_of(&1, shape))])
  end

  defp value_of(constant, _shape), do: constant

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
      StreamData.map({place_part(), inner}, fn {place, of} -> {:put, place, of} end),
      StreamData.map(list_part(depth - 1), &{:row, &1})
    ])
  end

  # A list in a term: `_`, or a list written whole. `_` stands as a
  # constructor's field or a record's and nowhere inside a list
  # (`H0604`), so a written list's elements are values.
  defp list_part(depth) do
    StreamData.frequency([
      {1, StreamData.constant(:any)},
      {3, StreamData.list_of(shape(depth), max_length: 2)}
    ])
  end

  # The term a generated pattern or subject spells.
  defp spelled(:any), do: wild()
  defp spelled(:k), do: var("k")
  defp spelled(:s), do: var("s")
  defp spelled(n) when is_integer(n), do: int(n)
  defp spelled(s) when is_binary(s), do: %IR.Str{value: s}
  defp spelled({:record, x, y}), do: %IR.Tuple{elements: [spelled(x), spelled(y)]}
  defp spelled({x, y}) when is_integer(x), do: %IR.Tuple{elements: [int(x), int(y)]}

  defp spelled(parts) when is_list(parts) do
    List.foldr(parts, %IR.Nil{}, fn part, tail -> %IR.Cons{head: spelled(part), tail: tail} end)
  end

  defp spelled(pattern) when is_tuple(pattern) do
    [tag | fields] = Tuple.to_list(pattern)
    term(Atom.to_string(tag), Enum.map(fields, &spelled/1))
  end

  # The definition: whether the pattern spells the value, given `k`.
  defp spells?(:any, _value, _k), do: true
  defp spells?(:k, value, k), do: value == k
  defp spells?({:record, x, y}, {vx, vy}, k), do: spells?(x, vx, k) and spells?(y, vy, k)

  defp spells?(parts, value, k) when is_list(parts) and is_list(value) do
    length(parts) == length(value) and
      parts |> Enum.zip(value) |> Enum.all?(fn {part, held} -> spells?(part, held, k) end)
  end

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

  # Whether a field the rewriting reads out of the subject is a list the
  # rule spells: the pattern and the subject write one constructor at
  # one place, down to a list on both sides. Such a field is compared
  # as a term and names no type.
  defp meets_list?({:row, pattern}, {:row, subject}) when pattern != :any and subject != :s,
    do: true

  defp meets_list?(pattern, subject)
       when is_tuple(pattern) and is_tuple(subject) and tuple_size(pattern) == tuple_size(subject) and
              elem(pattern, 0) == elem(subject, 0) and elem(pattern, 0) in [:named, :put] do
    meets_list?(elem(pattern, 2), elem(subject, 2))
  end

  defp meets_list?(_pattern, _subject), do: false

  # A pattern that writes the subject's constructors down to some part
  # of it, so that the two are compared field by field: a pattern drawn
  # apart from the subject seldom names its constructor twice running.
  defp along(:s), do: StreamData.frequency([{1, StreamData.constant(:any)}, {2, pattern(1)}])

  defp along({:named, name, of}) do
    StreamData.map({StreamData.member_of([:any, name, "b"]), along(of)}, fn {name, of} ->
      {:named, name, of}
    end)
  end

  defp along({:put, {x, y}, of}) do
    place = StreamData.member_of([:any, {:record, x, :any}, {:record, :k, y}])
    StreamData.map({place, along(of)}, fn {place, of} -> {:put, place, of} end)
  end

  defp along({:row, _parts}), do: StreamData.map(list_part(1), &{:row, &1})
  defp along(constant), do: StreamData.member_of([:any, constant])

  defp case_of do
    StreamData.bind(subject(), fn subject ->
      pattern =
        if subject == :s,
          do: pattern(2),
          else: StreamData.frequency([{1, pattern(2)}, {1, along(subject)}])

      StreamData.fixed_map(%{
        pattern: pattern,
        subject: StreamData.constant(subject),
        how: StreamData.member_of([:written, :assigned]),
        flipped?: StreamData.boolean()
      })
    end)
  end

  property "a value is apart from a term exactly where the term does not spell it" do
    check all(
            %{pattern: pattern, subject: subject, how: how, flipped?: flipped?} <- case_of(),
            shapes <- StreamData.list_of(shape(2), max_length: 8),
            keys <- StreamData.map(StreamData.list_of(number(), max_length: 3), &Enum.uniq/1),
            max_runs: Property.runs(300)
          ) do
      program = program(held_apart(spelled(subject), spelled(pattern), how, flipped?))
      given = shapes |> Enum.uniq() |> Enum.with_index(fn shape, tag -> [tag, shape] end)
      inputs = %{"given" => given, "key" => Enum.map(keys, &[&1]), "single" => []}

      expected =
        for [tag, shape] <- given,
            k <- keys,
            not spells?(pattern, value_of(subject, shape), k),
            do: [tag, k]

      assert errors(program) == []

      assert {:ok, %{"out" => rows}} = Answers.reference(program, inputs, check: false)
      assert Enum.sort(rows) == Enum.sort(expected)

      assert {:ok, %{"out" => lowered}} = lowered_answer(program, inputs)
      assert Enum.sort(lowered) == Enum.sort(expected)
    end
  end

  test "the generated terms hold `_` in most runs, at every depth, and meet each sort of subject" do
    cases = Property.draw(case_of(), 600)
    patterns = Enum.map(cases, & &1.pattern)

    assert Enum.count(patterns, &open?/1) > 300
    assert Enum.count(patterns, &match?({:named, _, of} when of != :any, &1)) > 40
    assert Enum.count(patterns, &match?({:put, {:record, _, _}, _}, &1)) > 40
    assert Enum.count(patterns, &match?({:row, written} when is_list(written), &1)) > 20

    assert Enum.count(cases, &(&1.subject == :s)) > 60
    assert Enum.count(cases, &(&1.subject != :s and &1.how == :assigned)) > 100
    assert Enum.count(cases, &(&1.subject != :s and &1.how == :written)) > 100
    assert Enum.count(cases, &meets_list?(&1.pattern, &1.subject)) > 40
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

      # The rule of every other constructor reads no relation: it tests
      # the value's own id, once. How an id says its constructor is
      # `Herbrand.Values`' to say, and the rows hold it (above).
      [other] = Enum.filter(rules, &(read.(&1) == []))
      assert [%IR.Compare{op: :ne} = test] = Enum.filter(other, &is_struct(&1, IR.Compare))
      assert "s" in Herbrand.Check.Normal.vars(test.left)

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

      assert [%IR.Compare{op: :ne}, %IR.Compare{op: :ne}, %IR.Compare{op: :ne}] =
               tests = Enum.filter(body, &is_struct(&1, IR.Compare))

      # Each asks of another constructor.
      assert tests |> Enum.map(& &1.right) |> Enum.uniq() |> length() == 3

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

      # One test of the id, and the same one at both levels.
      tests = fn head ->
        for %IR.Rule{heads: [%IR.Atom{relation: ^head} | _], body: body} <- lowered.statements,
            %IR.Compare{op: :ne, left: left, right: right} <- body,
            do: {left, right}
      end

      assert [test] = tests.("low")
      assert tests.("high") == [test]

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

      assert [%Diagnostic{code: "H0604", notes: notes}] = errors(program(compare))
      assert Enum.any?(notes, &(&1 =~ "none the term spells"))
    end

    test "refuses a term of another type than the value's" do
      assert [%Diagnostic{code: "H1109", message: message}] =
               errors(program(apart(term("one", [wild()]))))

      assert message =~ "`:one` makes a `only`"
    end

    test "refuses a field that is not the constructor's" do
      assert codes(program(apart(term("circle", [%IR.Str{value: "a"}, wild()])))) == ["H1108"]
      assert codes(program(apart(term("rect", [%IR.Str{value: "a"}, wild()])))) == ["H1109"]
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
