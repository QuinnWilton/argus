defmodule Herbrand.Test.GenerateWidths do
  @moduledoc """
  A generator of small programs over integers of several types, with
  their inputs: what a rule says where two integer types meet
  (`docs/herbrand/semantics.md`, `integer.widening`) and where one is
  converted to another (`convert.to-integer`).

  Three inputs each hold a key and a number, `a(k, x)`, `b(k, y)` and
  `c(k, z)`, of three integer types drawn at random. A program is those
  and some outputs, each of one rule drawn from the forms below, so a
  failing program shrinks toward one rule.

  ## What it covers

    * arithmetic, `min` and `max` and a bit operator over values of two
      and three types, constants among them, into a head's column of
      the type they meet at or a wider one;
    * a comparison of two such values;
    * `as` of a value to a wider type, ahead of the arithmetic;
    * a conversion to a type that does not hold every value
      (`to_int8` to `to_uint64`), and the conversion a `uint64` needs
      beside a signed integer;
    * a variable an equality gives a value, read beside another type;
    * a `sum`, a `min` and a `max` over values of two types, and a
      count compared with a column, each into a wider column;
    * a `min` lattice column wider than what is derived into it;
    * an inline test of two columns of two types, read as it is and
      negated, and an inline relation that computes a column from the
      three it is given, into a column of the value's type or a wider
      one. Each is read at its columns' own types, which is all an
      atom of an inline relation takes (`H0401`): `retyped/2` declares
      one column of one another type, for a reader at another width;
    * a range of a few numbers from a column, or from a constant, that
      gives a variable its numbers into a wider column, and one that
      tests a value of another type, on either side of the `=`.

  The inputs' numbers are the ends of each type and the numbers beside
  them, so arithmetic leaves its type and a conversion has no value in
  most programs.

  ## The same program at one width

  `program/1` with `small: true` draws numbers from 0 to 5 and leaves
  out what could leave a type or have no value (a subtraction, a
  conversion that narrows, `uint64`), and answers the program twice:
  as drawn, and with every column an `int64` (`wide`). Nothing is
  lost in either, so the two derive the same rows.
  """

  alias Herbrand.Check.Types
  alias Herbrand.IR
  alias Herbrand.Reference.Value

  @integers ~w[int8 int16 int32 int64 uint8 uint16 uint32 uint64]a

  @type generated :: %{
          program: IR.Program.t(),
          wide: IR.Program.t(),
          inputs: Herbrand.Reference.rows()
        }

  @doc "The integer types, from the narrowest."
  @spec integers() :: [IR.primitive(), ...]
  def integers, do: @integers

  @doc """
  A generator of programs with their inputs. `small: true` draws the
  programs whose rows no width changes (the moduledoc).
  """
  @spec program(small: boolean()) :: StreamData.t(generated())
  def program(opts \\ []) do
    small? = Keyword.get(opts, :small, false)
    types = if small?, do: @integers -- [:uint64], else: @integers

    StreamData.bind(StreamData.list_of(StreamData.member_of(types), length: 3), fn types ->
      StreamData.fixed_map(%{
        rules: StreamData.list_of(rule(small?), min_length: 1, max_length: 4),
        rows: StreamData.list_of(row(types, small?), max_length: 6)
      })
      |> StreamData.map(fn %{rules: rules, rows: rows} ->
        %{
          program: build(rules, types),
          wide: build(rules, [:int64, :int64, :int64]),
          inputs: inputs(rows)
        }
      end)
    end)
  end

  # A row of one of the inputs: which, a key of a few, and a number of
  # its column's type.
  defp row(types, small?) do
    StreamData.bind(StreamData.member_of(0..2), fn index ->
      type = Enum.at(types, index)

      StreamData.tuple(
        {StreamData.constant(index), StreamData.member_of(~w[p q r]), number(type, small?)}
      )
    end)
  end

  defp number(_type, true), do: StreamData.member_of(0..5)

  defp number(type, false) do
    {low, high} = Value.range(type)

    StreamData.one_of([
      StreamData.member_of(
        Enum.uniq([low, low + 1, high, high - 1, 0, 1, max(low, -1), min(high, 200)])
      ),
      StreamData.map(StreamData.integer(-300..300), &(&1 |> max(low) |> min(high)))
    ])
  end

  defp inputs(rows) do
    for {name, index} <- [{"a", 0}, {"b", 1}, {"c", 2}], into: %{} do
      {name, for({^index, key, number} <- rows, uniq: true, do: [key, number])}
    end
  end

  # ---------------------------------------------------------------------------
  # Shapes
  # ---------------------------------------------------------------------------

  # A rule's shape says nothing of types: a head's column is the type
  # its value has, or one so many steps wider.
  defp rule(small?) do
    steps = StreamData.member_of(0..3)
    compare = StreamData.member_of([:lt, :le, :eq, :ne, :gt, :ge])

    forms = [
      StreamData.tuple({StreamData.constant(:value), value(small?), steps}),
      StreamData.tuple({StreamData.constant(:test), compare, value(small?), value(small?)}),
      StreamData.tuple({StreamData.constant(:assign), value(small?), steps}),
      StreamData.tuple(
        {StreamData.constant(:aggregate), StreamData.member_of([:sum, :min, :max]), steps}
      ),
      StreamData.tuple({StreamData.constant(:count), compare, steps}),
      StreamData.tuple({StreamData.constant(:lattice), value(small?), steps}),
      StreamData.tuple({StreamData.constant(:negated), compare}),
      StreamData.tuple({StreamData.constant(:holds), compare}),
      StreamData.tuple({StreamData.constant(:computed), value(small?), steps}),
      StreamData.tuple({StreamData.constant(:ranged), ends(small?), steps}),
      StreamData.tuple(
        {StreamData.constant(:ranged_test), value(small?), ends(small?), StreamData.boolean()}
      )
    ]

    narrow =
      StreamData.tuple(
        {StreamData.constant(:narrow), StreamData.member_of(@integers), value(small?)}
      )

    StreamData.one_of(if small?, do: forms, else: [narrow | forms])
  end

  # The ends of a range of a few numbers: from a column, as it is or
  # named a wider type, so many numbers on, or from one constant to
  # another. A range down from a column may leave an unsigned type, so
  # the small programs have none.
  defp ends(small?) do
    leaf = StreamData.member_of([{:var, "x"}, {:var, "y"}, {:var, "z"}])
    widened = StreamData.tuple({StreamData.constant(:as), leaf, StreamData.member_of(1..3)})
    far = StreamData.member_of(1..4)
    toward = if small?, do: StreamData.constant(:add), else: StreamData.member_of([:add, :sub])

    StreamData.one_of([
      StreamData.tuple({StreamData.one_of([leaf, widened]), toward, far}),
      StreamData.tuple(
        {StreamData.map(StreamData.member_of(0..5), &{:constant, &1}),
         StreamData.member_of([:add, :sub]), far}
      )
    ])
  end

  # A value of one operator or two, with a variable first: an operator
  # of constants alone is of no type of its own.
  defp value(small?) do
    leaf = StreamData.member_of([{:var, "x"}, {:var, "y"}, {:var, "z"}])
    constant = StreamData.map(StreamData.member_of(0..5), &{:constant, &1})

    widened =
      StreamData.tuple({StreamData.constant(:as), leaf, StreamData.member_of(1..3)})

    operand = StreamData.one_of([leaf, leaf, widened, constant])

    operator =
      StreamData.member_of(
        if small?, do: ~w[add mul min max band]a, else: ~w[add sub mul min max band]a
      )

    one = StreamData.tuple({operator, StreamData.one_of([leaf, widened]), operand})

    StreamData.one_of([
      leaf,
      one,
      StreamData.tuple({operator, one, operand})
    ])
  end

  # ---------------------------------------------------------------------------
  # Programs
  # ---------------------------------------------------------------------------

  @doc false
  @spec build([tuple()], [IR.primitive()]) :: IR.Program.t()
  def build(rules, [a, b, c] = types) do
    env = %{"x" => a, "y" => b, "z" => c}

    inputs =
      for {name, field, type} <- [{"a", "x", a}, {"b", "y", b}, {"c", "z", c}] do
        [
          %IR.Relation{
            name: name,
            fields: [field("k", :symbol), field(field, type)],
            mode: :mutable
          },
          %IR.Input{relation: name}
        ]
      end

    outputs =
      for {rule, index} <- Enum.with_index(rules), do: output("o#{index}", rule, env, types)

    %IR.Program{statements: List.flatten(inputs ++ outputs)}
  end

  defp field(name, type), do: %IR.Field{name: name, type: type}
  defp var(name), do: %IR.Var{name: name}
  defp atom(relation, args), do: %IR.Atom{relation: relation, args: args}
  defp test(op, left, right), do: %IR.Compare{op: op, left: left, right: right}

  @all [
    %IR.Atom{relation: "a", args: [%IR.Var{name: "k"}, %IR.Var{name: "x"}]},
    %IR.Atom{relation: "b", args: [%IR.Var{name: "k"}, %IR.Var{name: "y"}]},
    %IR.Atom{relation: "c", args: [%IR.Var{name: "k"}, %IR.Var{name: "z"}]}
  ]

  defp declared(name, columns, rule) do
    [
      %IR.Relation{name: name, fields: for({field, type} <- columns, do: field(field, type))},
      %IR.Output{relation: name},
      rule
    ]
  end

  defp keyed(name, type, value, body) do
    declared(name, [{"k", :symbol}, {"v", type}], %IR.Rule{
      heads: [atom(name, [var("k"), value])],
      body: body
    })
  end

  defp output(name, {:value, shape, steps}, env, _types) do
    {value, type} = typed(shape, env)
    keyed(name, wider(type, steps), value, @all)
  end

  defp output(name, {:test, op, left, right}, env, _types) do
    {left, right} = met(typed(left, env), typed(right, env))

    declared(name, [{"k", :symbol}], %IR.Rule{
      heads: [atom(name, [var("k")])],
      body: @all ++ [test(op, left, right)]
    })
  end

  defp output(name, {:narrow, target, shape}, env, _types) do
    {value, _type} = typed(shape, env)
    keyed(name, target, %IR.Call{name: "to_#{target}", args: [value]}, @all)
  end

  # A variable an equality gives a value is of that value's type, and
  # is read beside `z`.
  defp output(name, {:assign, shape, steps}, env, _types) do
    {value, type} = typed(shape, env)
    {sum, type} = typed({:add, {:var, "t"}, {:var, "z"}}, Map.put(env, "t", type))
    keyed(name, wider(type, steps), sum, @all ++ [test(:eq, var("t"), value)])
  end

  defp output(name, {:aggregate, op, steps}, env, _types) do
    {target, type} = typed({:add, {:var, "x"}, {:var, "y"}}, env)

    aggregate = %IR.Aggregate{
      op: op,
      target: target,
      body: [atom("a", [var("k"), var("x")]), atom("b", [var("k"), var("y")])]
    }

    keyed(name, wider(type, steps), var("s"), [
      atom("c", [var("k"), %IR.Wildcard{}]),
      test(:eq, var("s"), aggregate)
    ])
  end

  # A count is of its head's column's type, and is compared with `x`.
  defp output(name, {:count, op, steps}, env, _types) do
    count = %IR.Aggregate{op: :count, body: [atom("b", [var("k"), %IR.Wildcard{}])]}
    {left, right} = met({var("n"), wider(env["x"], steps)}, {var("x"), env["x"]})

    keyed(name, wider(env["x"], steps), var("n"), [
      atom("a", [var("k"), var("x")]),
      test(:eq, var("n"), count),
      test(op, left, right)
    ])
  end

  defp output(name, {:lattice, shape, steps}, env, _types) do
    {value, type} = typed(shape, env)

    [
      %IR.Relation{
        name: name,
        fields: [field("k", :symbol), field("v", {:min, wider(type, steps)})]
      },
      %IR.Output{relation: name},
      %IR.Rule{heads: [atom(name, [var("k"), value])], body: @all}
    ]
  end

  # A test of two columns of two types, written in negated. Two types
  # no type holds both of are compared after a conversion, which is no
  # test to negate: the rule then reads the test itself.
  defp output(name, {:negated, op}, env, types),
    do: tested(name, op, env, types, &%IR.Not{literal: &1})

  # The same test read as it is.
  defp output(name, {:holds, op}, env, types), do: tested(name, op, env, types, & &1)

  # An inline relation that computes its last column from the three it
  # is given, read at its columns' types: the value is of its own type,
  # and the column of that type or a wider one. A value that is one of
  # the three as it stands is named the column's type: an equality of
  # two of the head's variables gives either the other's value.
  defp output(name, {:computed, shape, steps}, env, [a, b, c]) do
    {value, type} = typed(shape, env)
    column = wider(type, steps)

    value =
      if is_struct(value, IR.Var) and column != type,
        do: %IR.Cast{expr: value, type: column},
        else: value

    inline = name <> "_of"
    given = [var("x"), var("y"), var("z")]

    [
      %IR.Relation{
        name: inline,
        fields: [field("x", a), field("y", b), field("z", c), field("v", column)],
        inline: true
      },
      %IR.Rule{
        heads: [atom(inline, given ++ [var("v")])],
        body: [test(:eq, var("v"), value)]
      }
      | keyed(name, column, var("v"), @all ++ [atom(inline, given ++ [var("v")])])
    ]
  end

  # A range gives `v` its numbers, of its ends' type, into a column of
  # that type or a wider one.
  defp output(name, {:ranged, {from, toward, far}, steps}, env, _types) do
    {from, type} = typed(from, env)
    column = if type, do: wider(type, steps), else: Enum.at(@integers -- [:uint64], steps)
    keyed(name, column, var("v"), @all ++ [test(:eq, var("v"), range(from, toward, far))])
  end

  # A range tests a value, which is of its own type. Where no type
  # holds both, the `uint64` is converted first, as in a comparison.
  defp output(name, {:ranged_test, shape, {from, toward, far}, flipped?}, env, _types) do
    {{value, _type}, {from, _same}} = both(typed(shape, env), typed(from, env))
    range = range(from, toward, far)

    declared(name, [{"k", :symbol}], %IR.Rule{
      heads: [atom(name, [var("k")])],
      body: @all ++ [if(flipped?, do: test(:eq, range, value), else: test(:eq, value, range))]
    })
  end

  # An inline test of `x` and `y`, read through `read`. An equality of
  # two head variables of two types would give either the other's value
  # where a reader left one (`H0414`), so it names the narrower the
  # type the two meet at, and only compares.
  defp tested(name, op, env, [a, b, _c], read) do
    case Types.holding(a, b) do
      nil ->
        output(name, {:test, op, {:var, "x"}, {:var, "y"}}, env, nil)

      wide ->
        inline = name <> "_test"

        named = fn var, type ->
          if type == wide, do: var, else: %IR.Cast{expr: var, type: wide}
        end

        compared =
          if op == :eq,
            do: test(:eq, named.(var("u"), a), named.(var("v"), b)),
            else: test(op, var("u"), var("v"))

        [
          %IR.Relation{name: inline, fields: [field("u", a), field("v", b)], inline: true},
          %IR.Rule{heads: [atom(inline, [var("u"), var("v")])], body: [compared]}
          | declared(name, [{"k", :symbol}], %IR.Rule{
              heads: [atom(name, [var("k")])],
              body: [
                atom("a", [var("k"), var("x")]),
                atom("b", [var("k"), var("y")]),
                read.(atom(inline, [var("x"), var("y")]))
              ]
            })
        ]
    end
  end

  @doc """
  The program with one integer column of one of its inline relations
  declared another integer type, so that its reader gives the column a
  value of another width, and what was changed; `:none` for a program
  of no inline relation. `pick` chooses the relation, the column and
  the type.
  """
  @spec retyped(IR.Program.t(), non_neg_integer()) :: {:ok, String.t(), IR.Program.t()} | :none
  def retyped(%IR.Program{statements: statements} = program, pick) do
    sites =
      for {%IR.Relation{inline: true, fields: fields}, at} <- Enum.with_index(statements),
          {%IR.Field{type: type}, column} <- Enum.with_index(fields),
          type in @integers,
          do: {at, column}

    case sites do
      [] ->
        :none

      sites ->
        {at, column} = Enum.at(sites, :erlang.phash2({pick, :site}, length(sites)))
        %IR.Relation{name: name, fields: fields} = relation = Enum.at(statements, at)
        %IR.Field{name: field, type: was} = Enum.at(fields, column)
        others = @integers -- [was]
        type = Enum.at(others, :erlang.phash2({pick, :type}, length(others)))
        fields = List.update_at(fields, column, &%{&1 | type: type})

        {:ok, "`#{name}.#{field}` is declared #{type}, not #{was}",
         %{program | statements: List.replace_at(statements, at, %{relation | fields: fields})}}
    end
  end

  # A range of so many numbers from `from`, up or down. One from a
  # constant runs between two numbers no type lacks.
  defp range(%IR.Int{value: from}, toward, far) do
    ends = if toward == :add, do: [from, from + far], else: [from + far, from]
    %IR.Call{name: "range", args: Enum.map(ends, &%IR.Int{value: &1})}
  end

  defp range(from, toward, far) do
    to = %IR.BinOp{op: toward, left: from, right: %IR.Int{value: far}}
    %IR.Call{name: "range", args: [from, to]}
  end

  # A shape's value and its type: `nil` for a constant, which takes the
  # type of what it meets.
  defp typed({:var, name}, env), do: {var(name), Map.fetch!(env, name)}
  defp typed({:constant, value}, _env), do: {%IR.Int{value: value}, nil}

  defp typed({:as, {:var, name}, steps}, env) do
    type = Map.fetch!(env, name)

    case wider(type, steps) do
      ^type -> {var(name), type}
      wide -> {%IR.Cast{expr: var(name), type: wide}, wide}
    end
  end

  defp typed({op, left, right}, env) do
    {{left, type}, {right, _type}} = both(typed(left, env), typed(right, env))

    value =
      if op in [:min, :max],
        do: %IR.Call{name: Atom.to_string(op), args: [left, right]},
        else: %IR.BinOp{op: op, left: left, right: right}

    {value, type}
  end

  defp met(left, right) do
    {{left, _type}, {right, _same}} = both(left, right)
    {left, right}
  end

  # Two values as one operation takes them, each with the type they
  # meet at. Where no type holds both, the `uint64` is converted to an
  # `int64`, as a rule's author must.
  defp both({left, l}, {right, r}) do
    cond do
      l == nil or r == nil or Types.holding(l, r) != nil ->
        type = if l && r, do: Types.holding(l, r), else: l || r
        {{left, type}, {right, type}}

      l == :uint64 ->
        both({%IR.Call{name: "to_int64", args: [left]}, :int64}, {right, r})

      r == :uint64 ->
        both({left, l}, {%IR.Call{name: "to_int64", args: [right]}, :int64})
    end
  end

  # The type so many steps wider than `type` among those that hold its
  # every value, or the widest of them.
  defp wider(type, steps) do
    holding = Enum.filter(@integers, &(Types.holding(type, &1) == &1))
    Enum.at(holding, steps) || List.last(holding)
  end
end
