defmodule Herbrand.CheckNumbersTest do
  @moduledoc """
  Two number types that meet in arithmetic or in a comparison: which
  meet with nothing written, and, for those that do not (`H0407`,
  `H0404`), what the checker says to write, held to being what makes
  the rule check.

  Two integer types meet at the narrowest type that holds every value
  of both, and a rule over them checks as it is. Nothing else is
  converted without being asked, so the help is a conversion to write,
  by the rule's own variables: `to_float` or `trunc` for an integer and
  a float, and `to_int64` or `to_uint64` for the two integer types no
  type holds both of. A rule is generated over two columns of any two
  number types, and the help it is refused with is followed to the
  letter: the rule then checks.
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

  property "the type two integer types meet at holds every value of both, and is the narrowest" do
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

  # The rule with what the help says written in.
  defp followed(a, b, literal, help) do
    cond do
      # Two integer types no type holds both of: either conversion the
      # help names, of the side it names it of.
      help =~ "no integer type holds every" ->
        [[_all, to_unsigned, signed]] =
          Regex.scan(~r/`(to_uint64)\(x\)` of the `(\w+)`/, help)

        [[_all, to_signed]] = Regex.scan(~r/`(to_int64)\(x\)` of the `uint64`/, help)
        assert signed in [a, b] or signed == "number"
        {signed_var, unsigned_var} = if a == "uint64", do: {"y", "x"}, else: {"x", "y"}

        [
          program(a, b, converted(literal, [signed_var], to_unsigned)),
          program(a, b, converted(literal, [unsigned_var], to_signed))
        ]

      help =~ "convert both sides" ->
        [program(a, b, converted(literal, ~w[x y], "to_float"))]

      true ->
        [[_all, var]] = Regex.scan(~r/`to_float\((\w+)\)` is an `f64`/, help)
        [program(a, b, converted(literal, [var], "to_float"))]
    end
  end

  defp converted(literal, vars, function) do
    Enum.reduce(vars, literal, &String.replace(&2, ~r/\b#{&1}\b/, "#{function}(#{&1})"))
  end

  property "two number types meet, or are refused with what to write, which then checks" do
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
      # Two integer types meet where a type holds both, and nothing
      # else of two types does.
      meet? = a == b or (a in @integers and b in @integers and Types.holding(a, b) != nil)

      case errors(program(a, b, literal)) do
        [] ->
          assert meet?

        [diagnostic] ->
          refute meet?
          assert diagnostic.code == code
          assert is_binary(diagnostic.help)

          for source <- followed(Atom.to_string(a), Atom.to_string(b), literal, diagnostic.help) do
            assert errors(source) == [], diagnostic.help <> "\n" <> source
          end
      end
    end
  end

  property "an integer fills a head's column, and is cast, exactly where the type holds its own" do
    check all(from <- member_of(@integers), to <- member_of(@integers)) do
      source = fn value ->
        """
        input left(k: symbol, x: #{from})
        relation out(k: symbol, v: #{to})
        output out

        rule out(k, #{value}) do
          left(k, x)
        end
        """
      end

      case errors(source.("x")) do
        [] ->
          assert Types.holding(from, to) == to
          assert errors(source.("as(x, #{to})")) == []

        [diagnostic] ->
          assert Types.holding(from, to) != to
          assert diagnostic.code == "H0414"
          # The help's conversion, written in, checks; a cast converts
          # nothing, and is refused with the same help.
          assert diagnostic.help =~ "`to_#{to}(x)`"
          assert errors(source.("to_#{to}(x)")) == []
          assert [%{code: "H0504", help: help}] = errors(source.("as(x, #{to})"))
          assert help == diagnostic.help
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

  test "two integer types meet with nothing written, the reported rule among them" do
    assert errors(program("number", "int64", "1000 * x * y > 0")) == []
    assert errors(program("int64", "number", "x < y")) == []
    assert errors(program("number", "uint32", "x + y > 0")) == []
    assert errors(program("int8", "uint8", "min(x, y) = max(y, x)")) == []
    assert errors(program("int64", "number", "x + strlen(k) > 0")) == []
  end

  test "two integer types no type holds both of: the conversion of either" do
    assert help("int64", "uint64", "x + y > 0") ==
             "no integer type holds every `int64` and every `uint64`, so say which the " <>
               "values are: `to_uint64(x)` of the `int64`, which has no value for a " <>
               "negative number, or `to_int64(x)` of the `uint64`, which has none past an " <>
               "`int64`"

    assert help("uint64", "int8", "x < y") =~ "`to_uint64(x)` of the `int8`"
  end

  test "an integer where a narrower type is held: the conversion that may have no value" do
    narrowed = fn value ->
      """
      input left(k: symbol, x: int64)
      relation out(k: symbol, v: number)
      output out

      rule out(k, #{value}) do
        left(k, x)
      end
      """
    end

    assert [%{code: "H0414", help: help}] = errors(narrowed.("x"))

    assert help ==
             "a `number` does not hold every `int64`: `to_int32(x)` is the same number as " <>
               "a `number`, and has no value where a `number` does not hold it"

    assert errors(narrowed.("to_int32(x)")) == []

    assert [%{code: "H0504", help: ^help}] = errors(narrowed.("as(x, number)"))
    assert [%{code: "H0403"}] = errors(narrowed.("to_int32(x) + 3_000_000_000"))
  end

  test "an atom's column takes no other integer type, and the help says how two meet" do
    source = """
    input left(k: symbol, x: number)
    input right(k: symbol, y: int64)
    relation out(k: symbol)
    output out

    rule out(k) do
      left(k, n)
      right(k, n)
    end
    """

    assert [%{code: "H0401", help: help}] = errors(source)

    assert help ==
             "name the two columns by two variables and compare them (`a == b`), which is " <>
               "of the two at the type that holds both; or, where `n` is written as a " <>
               "value, name it the wider type: `as(n, int64)`"
  end

  test "`range` is of one type as written, and a function takes the types it names" do
    ranged = """
    input left(k: symbol, x: number)
    input right(k: symbol, y: int64)
    relation out(k: symbol, v: int64)
    output out

    rule out(k, v) do
      left(k, x)
      right(k, y)
      v = range(x, y)
    end
    """

    assert [%{code: "H0411"}] = errors(ranged)
    assert errors(String.replace(ranged, "range(x, y)", "range(as(x, int64), y)")) == []

    assert [%{code: "H0411"}] = errors(program("int64", "number", ~s|substr(k, 0, x) = "a"|))
    assert errors(program("int64", "number", ~s|substr(k, 0, to_int32(x)) = "a"|)) == []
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
             "compare values of one type, converting one side (`to_string(n)`, " <>
               "`to_float(n)`, `to_int64(u)`)"
  end
end
