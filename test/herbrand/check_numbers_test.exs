defmodule Herbrand.CheckNumbersTest do
  @moduledoc """
  Two number types that meet in arithmetic or in a comparison (`H0407`,
  `H0404`): what the checker says to write, held to being what makes the
  rule check.

  Nothing converts a value without being asked, and no function
  converts one integer type to another, so the help is of two kinds: a
  conversion to write (`to_float`, `trunc`), by the rule's own
  variables, or the type to declare the columns with. A rule is
  generated over two columns of any two number types, and the help it
  is refused with is followed to the letter: the rule then checks.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check.Types
  alias Herbrand.Reference.Value
  alias Herbrand.Test.Property

  @integers [:int8, :int16, :int32, :int64, :uint8, :uint16, :uint32, :uint64]
  @floats [:f32, :f64]

  defp compile(statements) do
    {[{module, _beam}], _diagnostics} =
      Code.with_diagnostics(fn ->
        Code.compile_string("""
        defmodule Herbrand.CheckNumbersTest.Rules#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          #{statements}
        end
        """)
      end)

    module
  end

  # A rule over a column of each type, `x` of the first and `y` of the
  # second, with `literal` as its last literal.
  defp program(a, b, literal) do
    """
    input left(k: symbol, x: #{a})
    input right(k: symbol, y: #{b})
    relation out(k: symbol)
    output out

    rule out(k) do
      left(k, x)
      right(k, y)
      #{literal}
    end
    """
  end

  defp errors(source) do
    case Herbrand.check(compile(source)) do
      {:ok, _elaborated} -> []
      {:error, diagnostics} -> Enum.filter(diagnostics, &(&1.severity == :error))
    end
  end

  # ---------------------------------------------------------------------------
  # The type two integer types meet in
  # ---------------------------------------------------------------------------

  property "the type two integer types are declared with holds every value of both" do
    check all(
            a <- member_of(@integers),
            b <- member_of(@integers),
            values <-
              list_of(
                one_of([
                  integer(),
                  map(integer(), &(&1 * 1_000_000_007)),
                  map(integer(), &(&1 * 4_611_686_018_427_387_904))
                ]),
                max_length: 20
              )
          ) do
      {low_a, high_a} = Value.range(a)
      {low_b, high_b} = Value.range(b)

      case Types.holding(a, b) do
        nil ->
          # No integer type holds a negative number and one past `int64`.
          assert :uint64 in [a, b] and min(low_a, low_b) < 0

        held ->
          # Lossless: every value of either is a value of it, the ends
          # of both among them.
          for value <- [low_a, high_a, low_b, high_b | values],
              Value.fits?(value, a) or Value.fits?(value, b) do
            assert Value.fits?(value, held), "#{value} of #{a} or #{b} is no #{held}"
          end

          # And no narrower type does.
          {low, high} = Value.range(held)

          for other <- @integers, other != held do
            {other_low, other_high} = Value.range(other)

            if other_low <= min(low_a, low_b) and other_high >= max(high_a, high_b),
              do: assert(other_high - other_low >= high - low)
          end
      end

      assert Types.holding(a, b) == Types.holding(b, a)
      assert Types.holding(a, a) == a
    end
  end

  # ---------------------------------------------------------------------------
  # The help, followed
  # ---------------------------------------------------------------------------

  # The rule with what the help says written in: `nil` where the help
  # says the program cannot be written over these two columns.
  defp followed(a, b, literal, help) do
    declared = Regex.scan(~r/declare (.+?) an? `(\w+)`/, help)

    cond do
      help =~ "no integer type holds every" ->
        nil

      declared != [] ->
        [[_all, columns, type]] = declared
        a = if columns =~ "`left.x`", do: type, else: a
        b = if columns =~ "`right.y`", do: type, else: b
        program(a, b, literal)

      help =~ "convert both sides" ->
        program(a, b, converted(literal, ~w[x y]))

      true ->
        [[_all, var]] = Regex.scan(~r/`to_float\((\w+)\)` is an `f64`/, help)
        program(a, b, converted(literal, [var]))
    end
  end

  defp converted(literal, vars) do
    Enum.reduce(vars, literal, &String.replace(&2, ~r/\b#{&1}\b/, "to_float(#{&1})"))
  end

  property "two number types that meet are refused with what to write, which then checks" do
    check all(
            a <- member_of(@integers ++ @floats),
            b <- member_of(@integers ++ @floats),
            {literal, code} <-
              member_of([
                {"x < y", "H0404"},
                {"x = y", "H0404"},
                {"x + y > y", "H0407"},
                {"y * x != x", "H0407"}
              ]),
            max_runs: Property.runs(120)
          ) do
      case errors(program(a, b, literal)) do
        [] ->
          assert a == b

        [diagnostic] ->
          assert a != b
          assert diagnostic.code == code
          assert is_binary(diagnostic.help)

          case followed(a, b, literal, diagnostic.help) do
            nil ->
              assert Types.holding(a, b) == nil

            source ->
              assert errors(source) == [], diagnostic.help <> "\n" <> source
          end
      end
    end
  end

  # ---------------------------------------------------------------------------
  # What is said
  # ---------------------------------------------------------------------------

  defp help(a, b, literal) do
    assert [diagnostic] = errors(program(a, b, literal))
    diagnostic.help
  end

  test "two integer types: the column to declare, and the type that holds both" do
    assert help("number", "int64", "1000 * x * y > 0") ==
             "no function converts one integer type to another, so both sides are of one " <>
               "type: declare `left.x` (`x`) a `int64`, which holds every `number` (its " <>
               "rows need no change)"

    assert help("int64", "number", "x < y") =~ "declare `right.y` (`y`) a `int64`"

    assert help("number", "uint32", "x + y > 0") =~
             "declare `left.x` (`x`) and `right.y` (`y`) a `int64`, which holds every " <>
               "`number` and every `uint32`"

    assert help("int64", "uint64", "x + y > 0") =~
             "no integer type holds every `int64` and every `uint64`"

    # A function's value is of the type the function answers.
    assert help("int64", "number", "x + strlen(k) > 0") =~
             "`strlen` answers a `number`, so declare `left.x` (`x`) a `number` where its " <>
               "values are ones"
  end

  test "an integer and a float: the conversion, by the rule's own names" do
    assert help("number", "f64", "x * y > 1.0") ==
             "convert the `number`: `to_float(x)` is an `f64`, or drop the float's " <>
               "fraction: `trunc(y)` is a `number`"

    assert help("int64", "f64", "x * y > 1.0") ==
             "convert the `int64`: `to_float(x)` is an `f64`"

    assert help("number", "f32", "x < y") ==
             "`to_float` answers an `f64`, so convert both sides: `to_float(x)` and " <>
               "`to_float(y)`, or drop the float's fraction: `trunc(y)` is a `number`"

    assert help("f32", "f64", "x + y > 1.0") == "convert the `f32`: `to_float(x)` is an `f64`"
  end

  test "a constant of the other kind: how to write it" do
    assert help("f64", "f64", "x * 2 > y") ==
             "write the whole number as a float, with its point: `2.0`"

    assert help("number", "number", "x * 1.5 > y") ==
             "convert the `number`: `to_float(x)` is an `f64`"
  end

  test "a string and a number keep the general help" do
    assert help("number", "number", "k < x") ==
             "compare values of one type, converting one side (`to_string(n)`, `to_float(n)`)"
  end
end
