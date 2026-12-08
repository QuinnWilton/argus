defmodule Herbrand.ValuesRowsTest.Typed do
  @moduledoc false
  use Herbrand.Rules

  type level :: subtype(number)
  type restart :: one_of("permanent", "transient")
  type span :: record(low: int8, high: int8)
  type shape :: circle(r: uint8) | named(restart: restart) | spanned(span: span) | square()
  type sizes :: list(int16)

  input yield_value(obj: symbol, milli: number)
  input wide(obj: symbol, total: int64, big: uint64)
  input priced(obj: symbol, price: f64, ratio: f32)
  input ranked(obj: symbol, level: level, restart: restart)
  input shaped(obj: symbol, shape: shape, sizes: sizes)
  input unread(obj: symbol, n: uint8)

  relation out(obj: symbol)
  output out

  rule out(o) do
    yield_value(o, _)
    wide(o, _, _)
    priced(o, _, _)
    ranked(o, _, _)
    shaped(o, _, _)
  end
end

defmodule Herbrand.ValuesRowsTest do
  @moduledoc """
  The rows an input is given, held to its columns (`Herbrand.Values.Rows`):
  what `Herbrand.solve/3` and `Herbrand.FlowLog.inputs/2` refuse, and
  what they say.

  A row is generated good, and one fault is put into it: a row that is
  no list or of another width, or a value that is none of its column's
  type, in a column or inside a column's value. The two entries refuse
  it with one message, which names the input, the column by its place
  and its name, and the value at fault as it was given.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.FlowLog
  alias Herbrand.Reference
  alias Herbrand.Reference.Value
  alias Herbrand.Test.Property
  alias Herbrand.ValuesRowsTest.Typed

  @integers [:int8, :int16, :int32, :int64, :uint8, :uint16, :uint32, :uint64]

  # Each input's columns: a name and what the column holds.
  @inputs %{
    "yield_value" => [obj: :symbol, milli: :int32],
    "wide" => [obj: :symbol, total: :int64, big: :uint64],
    "priced" => [obj: :symbol, price: :f64, ratio: :f32],
    "ranked" => [obj: :symbol, level: :int32, restart: :restart],
    "shaped" => [obj: :symbol, shape: :shape, sizes: :sizes]
  }

  # ---------------------------------------------------------------------------
  # Values and what is none
  # ---------------------------------------------------------------------------

  defp within(type) do
    {low, high} = Value.range(type)

    one_of([integer(low..high), constant(low), constant(high), integer(-3..3)])
    |> filter(&Value.fits?(&1, type))
  end

  defp outside(type) do
    {low, high} = Value.range(type)

    one_of([
      constant(low - 1),
      constant(high + 1),
      map(positive_integer(), &(high + &1 * 1_000)),
      map(positive_integer(), &(low - &1 * 1_000))
    ])
  end

  defp good(:symbol), do: member_of(["a", "", "ünï", "ArtisanRecipe/x"])
  defp good(:restart), do: member_of(["permanent", "transient"])
  defp good(:sizes), do: list_of(within(:int16), max_length: 3)
  defp good(:span), do: tuple({within(:int8), within(:int8)})

  defp good(:shape) do
    one_of([
      map(within(:uint8), &{:circle, &1}),
      map(good(:restart), &{:named, &1}),
      map(good(:span), &{:spanned, &1}),
      constant({:square})
    ])
  end

  defp good(float) when float in [:f32, :f64],
    do: one_of([float(min: -1.0e6, max: 1.0e6), member_of([:nan, :infinity, :neg_infinity])])

  defp good(integer) when integer in @integers, do: within(integer)

  # A term that is no value of the type, with the term the message
  # opens with: the value at fault, which stands inside a value given
  # for a union, a list or a record.
  defp bad(:symbol), do: map(member_of([1, 1.5, :a, <<0xFF>>, ["a"], nil]), &{&1, &1})
  defp bad(:restart), do: map(member_of(["whatever", "", 1, :permanent]), &{&1, &1})

  defp bad(float) when float in [:f32, :f64],
    do: map(member_of([1, "1.5", :inf, nil, {1.5}]), &{&1, &1})

  defp bad(integer) when integer in @integers do
    one_of([outside(integer), member_of(["7", 1.0, :seven, nil, [1]])]) |> map(&{&1, &1})
  end

  defp bad(:sizes) do
    one_of([
      map(member_of([:none, "ab", {1, 2}, [1 | 2]]), &{&1, &1}),
      map({good(:sizes), outside(:int16), good(:sizes)}, fn {before, stray, rest} ->
        {before ++ [stray | rest], stray}
      end)
    ])
  end

  defp bad(:span) do
    one_of([
      map(member_of([{1}, {1, 2, 3}, [1, 2], "span"]), &{&1, &1}),
      map({within(:int8), outside(:int8)}, fn {low, stray} -> {{low, stray}, stray} end)
    ])
  end

  defp bad(:shape) do
    one_of([
      map(
        member_of([{:oval, 1}, {:circle}, {:square, 1}, "circle", {"circle", 1}, {}]),
        &{&1, &1}
      ),
      map(outside(:uint8), &{{:circle, &1}, &1}),
      map(bad(:span), fn {given, stray} -> {{:spanned, given}, stray} end),
      constant({{:named, "whatever"}, "whatever"})
    ])
  end

  defp rows(columns) do
    list_of(fixed_list(for {_name, type} <- columns, do: good(type)), max_length: 3)
  end

  # Good rows of every input, and one of them with a fault: the inputs,
  # and what the refusal must say.
  defp faulted do
    gen all(
          inputs <- fixed_map(Map.new(@inputs, fn {name, columns} -> {name, rows(columns)} end)),
          {name, columns} <- member_of(Map.to_list(@inputs)),
          row <- fixed_list(for {_name, type} <- columns, do: good(type)),
          at <- integer(0..length(inputs[name])),
          fault <-
            one_of([
              column_fault(columns),
              member_of([:short, :long, :tuple, :improper])
            ])
        ) do
      {row, expect} =
        case fault do
          {position, column, {given, stray}} ->
            {List.replace_at(row, position, given),
             "#{inspect(stray, limit: 12, printable_limit: 120)} is given in column " <>
               "#{position + 1}, `#{column}`, of the input `#{name}`"}

          :short ->
            {tl(row), nil}

          :long ->
            {row ++ ["more"], nil}

          :tuple ->
            {List.to_tuple(row), nil}

          :improper ->
            {row ++ :end, nil}
        end

      # Every row before it is one, so it is the first fault there is.
      rows = List.insert_at(inputs[name], at, row)

      expect =
        expect ||
          "#{inspect(row, limit: 12, printable_limit: 120)} is given as row #{at + 1} of the " <>
            "input `#{name}`"

      %{inputs: Map.put(inputs, name, rows), name: name, row: at + 1, opens: expect}
    end
  end

  defp column_fault(columns) do
    gen all(
          {{column, type}, position} <- member_of(Enum.with_index(columns)),
          stray <- bad(type)
        ) do
      {position, column, stray}
    end
  end

  # Only the faulted input's rows may be at fault, and the inputs before
  # it by name hold good rows: the message is of the fault put in.
  defp given(inputs) do
    checked = Herbrand.check!(Typed)
    {:ok, prepared} = FlowLog.prepare(checked)
    {Herbrand.solve(checked, inputs), FlowLog.inputs(prepared, inputs)}
  end

  # ---------------------------------------------------------------------------
  # Properties
  # ---------------------------------------------------------------------------

  property "a row that is none is refused by both with one message, of its column and value" do
    check all(faulted <- faulted(), max_runs: Property.runs(200)) do
      assert {{:error, %Reference.Error{kind: :bad_input, message: message}},
              {:error, {:bad_input, at_engine}}} = given(faulted.inputs),
             inspect(faulted)

      assert message == at_engine
      assert String.starts_with?(message, faulted.opens), message <> "\n" <> inspect(faulted)
      assert message =~ "row #{faulted.row}", message
    end
  end

  property "rows that are rows are taken by both" do
    check all(
            inputs <-
              fixed_map(Map.new(@inputs, fn {name, columns} -> {name, rows(columns)} end)),
            max_runs: Property.runs(60)
          ) do
      assert {{:ok, _rows}, {:ok, _files}} = given(inputs)
    end
  end

  # ---------------------------------------------------------------------------
  # What is said
  # ---------------------------------------------------------------------------

  defp said(inputs) do
    empty = Map.new(@inputs, fn {name, _columns} -> {name, []} end)

    assert {{:error, %Reference.Error{kind: :bad_input, message: message}},
            {:error, {:bad_input, message}}} = given(Map.merge(empty, inputs))

    message
  end

  test "a whole number outside its type: the column, the bounds and what to declare" do
    assert said(%{"yield_value" => [["a", 1], ["ArtisanRecipe/x", 7_917_245_000]]}) ==
             "7917245000 is given in column 2, `milli`, of the input `yield_value` (row 2: " <>
               ~s|["ArtisanRecipe/x", 7917245000]), and is outside the type: a `number` is a | <>
               "whole number from -2147483648 to 2147483647. Declare the column `int64` to " <>
               "hold it, or `f64` where it need not be exact"

    # Past `int64`, the unsigned type holds it; past that, none does.
    assert said(%{"wide" => [["a", 9_223_372_036_854_775_808, 0]]}) =~
             "an `int64` is a whole number from -9223372036854775808 to " <>
               "9223372036854775807. Declare the column `uint64` to hold it"

    assert said(%{"wide" => [["a", 0, 18_446_744_073_709_551_616]]}) =~
             "a `uint64` is a whole number from 0 to 18446744073709551615. No integer type " <>
               "holds it: declare the column `f64` where it need not be exact, or `symbol` " <>
               "for its digits"

    assert said(%{"wide" => [["a", 0, -1]]}) =~ "Declare the column `int64` to hold it"

    # A subtype is named, with what it is held as.
    assert said(%{"ranked" => [["a", 3_000_000_000, "permanent"]]}) =~
             "is outside the type: a `level` (`number`) is a whole number from -2147483648"
  end

  test "a row of another width, and one that is no list" do
    assert said(%{"yield_value" => [["a"]]}) ==
             ~s|["a"] is given as row 1 of the input `yield_value`, and holds 1 value where | <>
               "the relation has 2 columns (`obj`, `milli`)"

    assert said(%{"yield_value" => [["a", 1], {"b", 2}]}) ==
             ~s|{"b", 2} is given as row 2 of the input `yield_value`, and is no list: a row | <>
               "is a list of a value for each of the relation's 2 columns (`obj`, `milli`)"

    assert said(%{"yield_value" => %{"a" => 1}}) ==
             ~s|the rows given for `yield_value` are no list: %{"a" => 1}|
  end

  test "a value of another kind: what the column holds, and how a host writes one" do
    assert said(%{"yield_value" => [["a", "7"]]}) =~
             ~s|"7" is given in column 2, `milli`, of the input `yield_value` | <>
               ~s|(row 1: ["a", "7"]), and is no `number`: the column holds a whole number | <>
               "from -2147483648 to 2147483647"

    assert said(%{"yield_value" => [[:a, 7]]}) =~
             ~s|:a is given in column 1, `obj`, of the input `yield_value` (row 1: [:a, 7]), | <>
               ~s|and is no `symbol`: the column holds a string (`"a"`, not `:a`)|

    assert said(%{"yield_value" => [[<<0xFF>>, 7]]}) =~
             "is no `symbol`: a string is UTF-8 text, which these bytes are not"

    assert said(%{"priced" => [["a", 7, 1.0]]}) =~
             "7 is given in column 2, `price`, of the input `priced` (row 1: " <>
               ~s|["a", 7, 1.0]), and is no `f64`: the column holds a float (`1.5`), | <>
               "or `:infinity`, `:neg_infinity` or `:nan` for one that is not finite " <>
               "(`7.0`, not `7`)"

    assert said(%{"priced" => [["a", 1.0, :inf]]}) =~
             ":inf is given in column 3, `ratio`, of the input `priced`"
  end

  test "a string that is no member of a closed type" do
    assert said(%{"ranked" => [["a", 1, "whatever"]]}) ==
             ~s|"whatever" is given in column 3, `restart`, of the input `ranked` (row 1: | <>
               ~s|["a", 1, "whatever"]), and is no member of the closed type `restart`, | <>
               ~s|which the column holds (it is one of "permanent", "transient")|
  end

  test "a value inside a value: where it stands" do
    assert said(%{"shaped" => [["a", {:circle, 300}, []]]}) =~
             "300 is given in column 2, `shape`, of the input `shaped`, as the `r` of a " <>
               "`circle` (row 1: "

    assert said(%{"shaped" => [["a", {:circle, 300}, []]]}) =~
             "a `uint8` is a whole number from 0 to 255. Declare the field `int64` to hold it"

    assert said(%{"shaped" => [["a", {:named, "whatever"}, []]]}) =~
             "as the `restart` of a `named` (row 1: "

    assert said(%{"shaped" => [["a", {:oval, 1}, []]]}) =~
             "{:oval, 1} is given in column 2, `shape`, of the input `shaped` (row 1: " <>
               ~s|["a", {:oval, 1}, []]), and is no value of the type `shape`: its values | <>
               "are `{:circle, r}`, `{:named, restart}`, `{:spanned, span}`, `{:square}`"

    assert said(%{"shaped" => [["a", {:square}, [1, 40_000]]]}) =~
             "40000 is given in column 3, `sizes`, of the input `shaped`, as an element " <>
               "(row 1: "

    assert said(%{"shaped" => [["a", {:square}, :none]]}) =~
             "is no value of the type `sizes`: a list of `int16`"

    assert said(%{"shaped" => [["a", {:spanned, {0, 200}}, []]]}) =~
             "200 is given in column 2, `shape`, of the input `shaped`, as the `high` of a " <>
               "record of the `span` of a `spanned` (row 1: "

    assert said(%{"shaped" => [["a", {:spanned, {0}}, []]]}) =~
             "is no record: the field holds a tuple of 2 values (`low`, `high`)"
  end

  test "the first fault is said: inputs by name, rows as given, columns from the first" do
    message =
      said(%{
        "yield_value" => [["a", 1], [2, "b"]],
        "wide" => [["a", 0, -1]],
        "priced" => [["a", 1, 1]]
      })

    assert message =~ "1 is given in column 2, `price`, of the input `priced`"
  end

  # A boolean is no column of an input an engine hosts (`H1208`), and is
  # one of a program the reference engine solves.
  test "a boolean's column says what it holds" do
    program =
      Herbrand.Dl.Parser.parse_string!("""
      .decl flagged(obj: symbol, ok: bool)
      .input flagged
      .decl out(obj: symbol)
      .output out
      out(o) :- flagged(o, True).
      """).program

    assert {:error, %Reference.Error{kind: :bad_input, message: message}} =
             Herbrand.solve(program, %{"flagged" => [["a", true], ["b", 1]]})

    assert message ==
             ~s|1 is given in column 2, `ok`, of the input `flagged` (row 2: ["b", 1]), and | <>
               "is no `bool`: the column holds `true` or `false`"
  end

  test "rows of an input no output depends on are read by neither" do
    empty = Map.new(@inputs, fn {name, _columns} -> {name, []} end)
    assert {{:ok, _rows}, {:ok, _files}} = given(Map.put(empty, "unread", [["a", 300], [:b]]))
  end
end
