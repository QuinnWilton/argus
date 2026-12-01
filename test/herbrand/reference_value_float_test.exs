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
    check all(value <- finite(), value != 0, max_runs: Herbrand.Test.Property.runs(2000)) do
      text = Value.float_to_text(value, :f64)
      [mantissa | _exponent] = String.split(:erlang.float_to_binary(value, [:short]), "e")
      assert digits(text) == digits(mantissa)
      assert Value.float_of_decimal(text, :f64) == {:ok, value}
      refute text =~ "e"
    end
  end

  property "a decimal reads as the float Erlang printed it from" do
    check all(value <- finite(), max_runs: Herbrand.Test.Property.runs(2000)) do
      # Seventeen digits say any `f64` exactly enough to read back.
      text = :erlang.float_to_binary(value, [{:scientific, 16}])
      assert Value.float_of_decimal(text, :f64) == {:ok, Value.float(value, :f64)}
    end
  end

  property "an f32's text reads back as the float, in nine digits or fewer" do
    check all(value <- narrow(), value != 0, max_runs: Herbrand.Test.Property.runs(2000)) do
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
end
