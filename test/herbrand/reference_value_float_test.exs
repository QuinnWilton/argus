defmodule Herbrand.Reference.ValueFloatTest do
  @moduledoc """
  A float's arithmetic, order, text and conversions in
  `Herbrand.Reference.Value`, which computes each from the float's exact
  value. Erlang's own shortest text and its own reading of a decimal are
  a second implementation to hold the `f64` ones to.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Reference.Value
  alias Herbrand.Test.Property

  # A finite `f64` of any magnitude, from its bits.
  defp finite do
    {StreamData.integer(0..1), StreamData.integer(0..2046),
     StreamData.integer(0..0xFFFFFFFFFFFFF)}
    |> StreamData.map(fn {sign, exponent, fraction} ->
      <<value::float-64>> = <<sign::1, exponent::11, fraction::52>>
      value
    end)
  end

  defp narrow do
    {StreamData.integer(0..1), StreamData.integer(0..254), StreamData.integer(0..0x7FFFFF)}
    |> StreamData.map(fn {sign, exponent, fraction} ->
      <<value::float-32>> = <<sign::1, exponent::8, fraction::23>>
      value
    end)
  end

  defp digits(text) do
    text
    |> String.replace([".", "-"], "")
    |> String.trim_leading("0")
    |> String.trim_trailing("0")
  end

  property "an f64's text has the digits of Erlang's shortest, and reads back as the float" do
    check all(value <- finite(), value != 0, max_runs: Property.runs(2000)) do
      text = Value.float_to_text(value, :f64)
      [mantissa | _exponent] = String.split(:erlang.float_to_binary(value, [:short]), "e")
      assert digits(text) == digits(mantissa)
      assert Value.float_of_decimal(text, :f64) == {:ok, value}
      refute text =~ "e"
    end
  end

  property "a decimal reads as the float Erlang printed it from" do
    check all(value <- finite(), max_runs: Property.runs(2000)) do
      # Seventeen digits say any `f64` exactly enough to read back.
      text = :erlang.float_to_binary(value, [{:scientific, 16}])
      assert Value.float_of_decimal(text, :f64) == {:ok, Value.float(value, :f64)}
    end
  end

  property "an f32's text reads back as the float, in nine digits or fewer" do
    check all(value <- narrow(), value != 0, max_runs: Property.runs(2000)) do
      text = Value.float_to_text(value, :f32)
      assert Value.float_of_decimal(text, :f32) == {:ok, value}
      assert byte_size(digits(text)) <= 9
    end
  end

  property "the nearest float to an integer is Erlang's own where that is exact" do
    check all(n <- StreamData.integer(-9_007_199_254_740_992..9_007_199_254_740_992)) do
      assert Value.float_of_integer(n, :f64) == Value.float(n * 1.0, :f64)
    end
  end

  test "a float is written in full, with no exponent, and zero as one text" do
    for {value, text} <- [
          {1.5, "1.5"},
          {100.0, "100"},
          {1.0e21, "1000000000000000000000"},
          {1.0e-7, "0.0000001"},
          {5.0e-324, "0." <> String.duplicate("0", 323) <> "5"},
          {-0.0, "0"},
          {:infinity, "inf"},
          {:neg_infinity, "-inf"},
          {:nan, "NaN"}
        ] do
      assert Value.float_to_text(value, :f64) == text
    end

    {:ok, tenth} = Value.float_of_decimal("0.1", :f32)
    assert tenth == 0.10000000149011612
    assert Value.float_to_text(tenth, :f32) == "0.1"
    assert Value.float_to_text(tenth, :f64) == "0.10000000149011612"
  end

  test "a decimal is read exactly: ties to even, the least float, and past the greatest" do
    assert Value.float_of_integer(9_007_199_254_740_993, :f64) == 9_007_199_254_740_992.0
    assert Value.float_of_integer(9_007_199_254_740_995, :f64) == 9_007_199_254_740_996.0
    assert Value.float_of_decimal("4.9e-324", :f64) == {:ok, 5.0e-324}
    assert Value.float_of_decimal("2.4e-324", :f64) == {:ok, 0.0}
    assert Value.float_of_decimal("1.8e308", :f64) == {:ok, :infinity}
    assert Value.float_of_decimal("-1e999999", :f64) == {:ok, :neg_infinity}
    assert Value.float_of_decimal("1e-999999", :f64) == {:ok, 0.0}
    assert Value.float_of_decimal("16777217", :f32) == {:ok, 16_777_216.0}
    assert Value.float_of_decimal("3.5e38", :f32) == {:ok, :infinity}

    for text <- ["", ".5", "5.", "1e", "inf", "NaN", " 1", "1 ", "0x10", "--1", "1.5.2"] do
      assert Value.float_of_decimal(text, :f64) == :error, text
    end
  end

  test "arithmetic has a value everywhere" do
    for {op, a, b, value} <- [
          {:add, 0.1, 0.2, 0.30000000000000004},
          {:add, 1.0e308, 1.0e308, :infinity},
          {:sub, -1.0e308, 1.0e308, :neg_infinity},
          {:sub, :infinity, :infinity, :nan},
          {:mul, -1.0e200, 1.0e200, :neg_infinity},
          {:mul, :infinity, 0.0, :nan},
          {:mul, -5.0, 0.0, 0.0},
          {:div, 1.0, 0.0, :infinity},
          {:div, -1.0, -0.0, :neg_infinity},
          {:div, 0.0, 0.0, :nan},
          {:div, 1.0, :neg_infinity, 0.0},
          {:div, :infinity, -2.0, :neg_infinity},
          {:div, :infinity, :infinity, :nan},
          {:mod, -3.5, 2.0, -1.5},
          {:mod, 3.5, 0.0, :nan},
          {:mod, 3.5, :infinity, 3.5},
          {:mod, :infinity, 2.0, :nan},
          {:add, :nan, 1.0, :nan}
        ] do
      assert Value.arith(op, :f64, a, b) == value, inspect({op, a, b})
    end

    # An `f32` result is the nearest `f32`, and past the greatest an infinity.
    {:ok, tenth} = Value.float_of_decimal("0.1", :f32)
    assert Value.float_to_text(Value.arith(:add, :f32, tenth, tenth), :f32) == "0.2"
    assert Value.arith(:mul, :f32, 3.0e38, 10.0) == :infinity
  end

  test "floats order with the NaN last, and one zero" do
    ordered = [:neg_infinity, -1.5, 0.0, 1.0e-300, 2.0, :infinity, :nan]

    for {a, i} <- Enum.with_index(ordered), {b, j} <- Enum.with_index(ordered) do
      expected =
        cond do
          i < j -> :lt
          i > j -> :gt
          true -> :eq
        end

      assert Value.compare(a, b) == expected, inspect({a, b})
    end

    assert Value.float(-0.0, :f64) === 0.0
    # A value that rounds to an `f32` zero from below is the one zero too.
    assert Value.float(-1.0e-60, :f32) === 0.0
    assert Value.arith(:mul, :f32, -1.0e-30, 1.0e-30) === 0.0
    assert Value.arith(:mul, :f32, 1.0e-30, 1.0e-30) === 0.0
    assert Value.least([2.0, :nan, :neg_infinity]) == :neg_infinity
    assert Value.greatest([2.0, :nan, :infinity]) == :nan
    assert Value.compare_all([1, :nan], [1, :infinity]) == :gt
  end

  test "conversions and ranges" do
    assert Value.to_float("3.4e38", :symbol) == 3.4e38
    assert Value.to_float("1.8e308", :symbol) == :none
    assert Value.to_float("abc", :symbol) == :none
    assert Value.to_float(-7, :int32) == -7.0
    assert Value.to_float(18_446_744_073_709_551_615, :uint64) == 18_446_744_073_709_551_616.0
    assert Value.truncate(-1.75) == -1
    assert Value.truncate(2_147_483_647.9) == 2_147_483_647
    assert Value.truncate(2_147_483_648.0) == :none
    assert Value.truncate(-2_147_483_648.9) == -2_147_483_648
    assert Value.truncate(:nan) == :none
    assert Value.truncate(:infinity) == :none

    assert Enum.to_list(Value.range(2, 5)) == [2, 3, 4]
    assert Enum.to_list(Value.range(5, 2)) == [5, 4, 3]
    refute Value.range?(3, 3, :int32)
    assert Value.range?(-1, 126, :int8)
    refute Value.range?(-128, 127, :int8)
    assert Value.range?(0, 255, :uint8)
    assert Value.in_range?(3, 5, 2)
    refute Value.in_range?(2, 5, 2)
  end

  # ---------------------------------------------------------------------------
  # A sum, a mean and a power of floats
  # ---------------------------------------------------------------------------

  # The greatest finite float of a type, from its bits.
  defp greatest(:f64) do
    <<value::float-64>> = <<0x7FEF_FFFF_FFFF_FFFF::64>>
    value
  end

  defp greatest(:f32) do
    <<value::float-32>> = <<0x7F7F_FFFF::32>>
    value
  end

  # A finite float as an exact fraction: its numerator and its
  # denominator, a power of two.
  defp fraction(value) do
    <<sign::1, biased::11, mantissa::52>> = <<value::float-64>>
    signed = if sign == 1, do: -1, else: 1

    cond do
      biased == 0 -> {signed * mantissa, 2 ** 1074}
      biased >= 1075 -> {signed * (mantissa + 2 ** 52) * 2 ** (biased - 1075), 1}
      true -> {signed * (mantissa + 2 ** 52), 2 ** (1075 - biased)}
    end
  end

  # The sum of floats as a fraction over the one denominator.
  defp exact(values) do
    Enum.reduce(values, {0, 2 ** 1074}, fn value, {total, over} ->
      {numerator, denominator} = fraction(value)
      {total + numerator * div(over, denominator), over}
    end)
  end

  # The floats of a type next below and next above a finite one, where
  # they are finite.
  defp neighbours(value, :f64) do
    <<bits::signed-64>> = <<value::float-64>>

    for step <- [-1, 1], next = bits + step, <<float::float-64>> <- [<<next::signed-64>>] do
      float
    end ++ if(value == 0, do: [-5.0e-324], else: [])
  end

  defp neighbours(value, :f32) do
    <<bits::signed-32>> = <<value::float-32>>

    for step <- [-1, 1], next = bits + step, <<float::float-32>> <- [<<next::signed-32>>] do
      float
    end ++ if(value == 0, do: [-1.401298464324817e-45], else: [])
  end

  # How far a float is from a fraction, as a fraction over the
  # fraction's denominator times the float's.
  defp distance(float, {numerator, denominator}) do
    {n, d} = fraction(float)
    abs(n * denominator - numerator * d) * div(2 ** 1074, d)
  end

  # Floats whose sums cancel, carry and lose digits: a few magnitudes,
  # and each value's negation as likely as another value.
  defp summed(type) do
    value =
      case type do
        :f64 -> finite()
        :f32 -> narrow()
      end

    StreamData.one_of([
      StreamData.list_of(value, max_length: 8),
      StreamData.bind(StreamData.list_of(value, min_length: 1, max_length: 5), fn values ->
        StreamData.map(
          StreamData.list_of(StreamData.member_of(values), max_length: 5),
          fn again ->
            values ++ Enum.map(again, &(-&1))
          end
        )
      end),
      StreamData.list_of(
        StreamData.member_of([0.1, 0.2, 0.3, 1.0e16, -1.0e16, 1.0, 0.5, 3.0e38, -3.0e38]),
        max_length: 8
      )
    ])
  end

  for type <- [:f64, :f32] do
    property "a sum of #{type} is the float nearest the sum of its values in the real numbers" do
      type = unquote(type)

      check all(values <- summed(type), max_runs: Property.runs(500)) do
        sum = Value.sum(values, type)
        total = exact(values)

        case sum do
          infinite when infinite in [:infinity, :neg_infinity] ->
            # Past the type's greatest by half a step of its last place
            # or more.
            {numerator, denominator} = total
            greatest = greatest(type)
            {limit, 1} = fraction(greatest)
            assert abs(numerator) > limit * denominator
            assert infinite == if(numerator > 0, do: :infinity, else: :neg_infinity)

          sum ->
            assert Value.float(sum, type) === sum

            # No float of the type is nearer, and a float as near is no
            # more even.
            for other <- neighbours(sum, type) do
              assert distance(sum, total) <= distance(other, total),
                     "#{inspect(values)}: #{sum}, and #{other} is nearer"
            end
        end
      end
    end

    property "a sum of #{type} does not depend on the order of its values" do
      type = unquote(type)

      check all(
              values <- summed(type),
              shuffled <- StreamData.constant(values) |> StreamData.map(&Enum.shuffle/1),
              max_runs: Property.runs(300)
            ) do
        assert Value.sum(values, type) === Value.sum(shuffled, type)
        assert Value.sum(values, type) === Value.sum(Enum.reverse(values), type)
      end
    end
  end

  property "a float sum is within its rounding of the sum added one value at a time" do
    check all(
            values <-
              StreamData.list_of(StreamData.float(min: -1.0e9, max: 1.0e9),
                min_length: 1,
                max_length: 12
              )
          ) do
      folded = Enum.reduce(values, 0.0, &(&1 + &2))
      magnitude = values |> Enum.map(&abs/1) |> Enum.sum()

      # Each of the additions rounds by at most half a step of its
      # result's last place, which is no greater than the magnitudes'.
      assert abs(Value.sum(values, :f64) - folded) <= length(values) * magnitude * 2.3e-16
    end
  end

  property "a sum of floats that are whole numbers is the float of their sum" do
    check all(values <- StreamData.list_of(StreamData.integer(-1_000_000..1_000_000))) do
      assert Value.sum(Enum.map(values, &(&1 * 1.0)), :f64) ==
               Value.float(Enum.sum(values) * 1.0, :f64)

      # A mean of whole numbers is their sum over their count, which a
      # float division gives exactly rounded where both are exact.
      if values != [] do
        assert Value.mean(values, :f64) ==
                 Value.float(Enum.sum(values) / length(values), :f64)

        assert Value.mean(Enum.map(values, &(&1 * 1.0)), :f64) == Value.mean(values, :f64)
      end
    end
  end

  test "a sum and a mean of no value, and of values that are not finite" do
    assert Value.sum([], :f64) === 0.0
    assert Value.sum([], :f32) === 0.0
    assert Value.mean([], :f64) == :none
    assert Value.sum([0.1, 0.2, 0.3], :f64) === 0.6
    assert Value.sum([0.3, 0.2, 0.1], :f64) === 0.6
    assert Value.sum([1.0e16, 1.0, -1.0e16], :f64) === 1.0
    assert Value.sum([-0.0, 0.0], :f64) === 0.0
    assert Value.sum([greatest(:f64), greatest(:f64)], :f64) == :infinity

    # A sum that passes the greatest float on the way and comes back has
    # its value, as an integer's does.
    assert Value.sum(
             [greatest(:f64), greatest(:f64), -greatest(:f64)],
             :f64
           ) ===
             greatest(:f64)

    assert Value.sum([3.0e38, 3.0e38], :f32) == :infinity
    assert Value.sum([1.0, :infinity], :f64) == :infinity
    assert Value.sum([:neg_infinity, 1.0], :f64) == :neg_infinity
    assert Value.sum([:infinity, :neg_infinity], :f64) == :nan
    assert Value.sum([1.0, :nan, :infinity], :f64) == :nan
    assert Value.mean([1, 2], :f64) === 1.5
    assert Value.mean([1, 2, 2], :f32) === Value.float(5 / 3, :f32)
    assert Value.mean([0.1, 0.2, 0.3], :f64) === 0.2
    assert Value.mean([1.0, :infinity], :f64) == :infinity
    assert Value.mean([:nan], :f32) == :nan

    # In the integers, whatever the width of what is averaged.
    assert Value.mean([9_223_372_036_854_775_807, 9_223_372_036_854_775_807], :f64) ===
             9_223_372_036_854_775_807.0
  end

  property "a power of finite floats is the platform's, wherever that is a float" do
    check all(
            base <- StreamData.float(min: -50.0, max: 50.0),
            exponent <-
              StreamData.one_of([
                StreamData.float(min: -8.0, max: 8.0),
                StreamData.map(StreamData.integer(-8..8), &(&1 * 1.0))
              ])
          ) do
      power = Value.arith(:pow, :f64, base, exponent)

      cond do
        exponent == 0 -> assert power === 1.0
        base == 0 -> assert power === if(exponent > 0, do: 0.0, else: :infinity)
        base < 0 and exponent != Float.round(exponent) -> assert power == :nan
        true -> assert power === Value.float(:math.pow(base, exponent), :f64)
      end

      assert Value.arith(:pow, :f32, base, exponent) === Value.float(power, :f32)
    end
  end

  test "a power where no finite power is" do
    for {base, exponent, power} <- [
          {:nan, 0.0, 1.0},
          {1.0, :nan, 1.0},
          {:nan, 2.0, :nan},
          {2.0, :nan, :nan},
          {0.0, -1.0, :infinity},
          {-0.0, -3.0, :infinity},
          {0.0, 2.0, 0.0},
          {-1.0, :infinity, 1.0},
          {-1.0, :neg_infinity, 1.0},
          {0.5, :infinity, 0.0},
          {0.5, :neg_infinity, :infinity},
          {2.0, :infinity, :infinity},
          {-2.0, :neg_infinity, 0.0},
          {0.0, :neg_infinity, :infinity},
          {:infinity, :infinity, :infinity},
          {:neg_infinity, :neg_infinity, 0.0},
          {:infinity, 2.0, :infinity},
          {:infinity, -2.0, 0.0},
          {:neg_infinity, 3.0, :neg_infinity},
          {:neg_infinity, 2.0, :infinity},
          {:neg_infinity, 2.5, :infinity},
          {:neg_infinity, -3.0, 0.0},
          {-8.0, 1.5, :nan},
          {10.0, 400.0, :infinity},
          {-10.0, 401.0, :neg_infinity},
          {-10.0, 400.0, :infinity},
          {10.0, -400.0, 0.0},
          {2.0, 10.0, 1024.0},
          {9.0, 0.5, 3.0},
          {-2.0, 3.0, -8.0}
        ] do
      assert Value.arith(:pow, :f64, base, exponent) === power,
             "#{inspect(base)} ** #{inspect(exponent)}"
    end

    # At the type's width: past the greatest `f32` is an infinity.
    assert Value.arith(:pow, :f32, 10.0, 39.0) == :infinity
    assert Value.arith(:pow, :f32, 2.0, 0.5) === Value.float(:math.sqrt(2.0), :f32)
  end
end
