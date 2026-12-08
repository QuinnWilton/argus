defmodule Herbrand.Reference.Value do
  @moduledoc false

  # Values and the functions over them, as `docs/herbrand/semantics.md`
  # defines them.
  #
  # A value is an integer (of any integer type), a float, a string (a
  # symbol), a boolean, a tuple of values, a union value (a tuple of its
  # constructor's name, an atom, and its fields' values) or a list of
  # values (`Herbrand.Values`). Every function here is total over
  # well-typed values: where the semantics give a function no value
  # (a division by zero, an integer that leaves its type's width, a
  # `to_number` of text that is no number), it answers `:none`, and the
  # rule being evaluated derives no row from that binding.
  #
  # ## Floats
  #
  # A float (`t:float_value/0`) is an Elixir float where it is finite, and
  # `:infinity`, `:neg_infinity` or `:nan` where it is not, which no
  # Elixir float is. Each value has one term: zero is `0.0` whatever sign
  # arithmetic gave it, and every NaN is `:nan`. An `f32` is held as the
  # Elixir float of the same value, so every result of `f32` arithmetic is
  # rounded to the nearest `f32` before it is held.
  #
  # Floats do not order as Erlang's terms do (`:neg_infinity` is an atom,
  # and sorts after every number), so everything that orders values goes
  # through `compare/2`.

  import Bitwise

  @typedoc "A value of a column or an expression."
  @type t :: integer() | float_value() | String.t() | boolean() | tuple() | [t()]

  @typedoc "A float: finite, an infinity, or the one NaN."
  @type float_value :: float() | :infinity | :neg_infinity | :nan

  @typedoc "A float type."
  @type float_type :: :f32 | :f64

  @typedoc "An integer type."
  @type int_type :: :int8 | :int16 | :int32 | :int64 | :uint8 | :uint16 | :uint32 | :uint64

  @bits %{
    int8: {8, true},
    int16: {16, true},
    int32: {32, true},
    int64: {64, true},
    uint8: {8, false},
    uint16: {16, false},
    uint32: {32, false},
    uint64: {64, false}
  }

  @doc "Whether `type` is an integer type."
  @spec integer_type?(term()) :: boolean()
  def integer_type?(type), do: is_map_key(@bits, type)

  @doc "Whether `value` is an integer inside `type`'s width."
  @spec fits?(integer(), int_type()) :: boolean()
  def fits?(value, type) when is_integer(value) do
    {low, high} = range(type)
    value >= low and value <= high
  end

  @doc "The least and greatest integers of `type`."
  @spec range(int_type()) :: {integer(), integer()}
  def range(type) do
    case Map.fetch!(@bits, type) do
      {bits, true} -> {-(1 <<< (bits - 1)), (1 <<< (bits - 1)) - 1}
      {bits, false} -> {0, (1 <<< bits) - 1}
    end
  end

  @doc "Whether `type` is a float type."
  @spec float_type?(term()) :: boolean()
  def float_type?(type), do: type in [:f32, :f64]

  @doc """
  `a op b` at `type`. On integers, division and remainder truncate
  toward zero and have no value for a zero divisor, and a result outside
  the type's width has no value. On floats, `+`, `-`, `*`, `/` and `%`
  are IEEE 754's, rounded to the type, and `**` is C's `pow`, computed
  as an `f64` and rounded to the type: they always have a value.
  """
  @spec arith(Herbrand.IR.arith_op(), int_type(), integer(), integer()) :: integer() | :none
  @spec arith(Herbrand.IR.arith_op(), float_type(), float_value(), float_value()) ::
          float_value()
  def arith(op, type, a, b) when type in [:f32, :f64], do: float_arith(op, type, a, b)
  def arith(:add, type, a, b), do: settle(a + b, type)
  def arith(:sub, type, a, b), do: settle(a - b, type)
  def arith(:mul, type, a, b), do: settle(a * b, type)
  def arith(:div, _type, _a, 0), do: :none
  def arith(:div, type, a, b), do: settle(div(a, b), type)
  def arith(:mod, _type, _a, 0), do: :none
  def arith(:mod, _type, a, b), do: rem(a, b)
  def arith(:band, _type, a, b), do: band(a, b)
  def arith(:bor, _type, a, b), do: bor(a, b)
  def arith(:bxor, _type, a, b), do: bxor(a, b)
  def arith(:pow, type, a, b), do: power(type, a, b)

  # A shift's count is read modulo the type's width.
  def arith(:bshl, type, a, b), do: settle(a <<< count(type, b), type)

  def arith(:bshr, type, a, b), do: a >>> count(type, b)

  # The value's two's complement bits, shifted with zeros coming in, read
  # as the type again: only a count of 0 leaves a signed value's sign bit
  # set.
  def arith(:bshru, type, a, b) do
    {bits, signed} = Map.fetch!(@bits, type)
    shifted = band(a, (1 <<< bits) - 1) >>> count(type, b)
    if signed and shifted >= 1 <<< (bits - 1), do: shifted - (1 <<< bits), else: shifted
  end

  defp count(type, b) do
    {bits, _signed} = Map.fetch!(@bits, type)
    band(b, bits - 1)
  end

  # A power of a signed integer to a negative exponent is 0, but for the
  # bases whose every power is 1 or -1. Those bases never leave the width,
  # so they are answered here whatever the type's sign: multiplying them
  # out would take as many steps as the exponent.
  defp power(_type, 1, _exponent), do: 1
  defp power(_type, -1, exponent), do: if(rem(exponent, 2) == 0, do: 1, else: -1)
  defp power(_type, _base, exponent) when exponent < 0, do: 0
  defp power(type, base, exponent), do: power_within(base, exponent, type)

  # Every base here but 0 grows in magnitude with each multiplication,
  # so the first product outside the width decides.
  defp power_within(_base, 0, _type), do: 1
  defp power_within(0, _exponent, _type), do: 0

  defp power_within(base, exponent, type) do
    Enum.reduce_while(1..exponent, 1, fn _step, acc ->
      product = acc * base
      if fits?(product, type), do: {:cont, product}, else: {:halt, :none}
    end)
  end

  defp settle(value, type), do: if(fits?(value, type), do: value, else: :none)

  @doc """
  The sum of `values` at `type`. Of integers it is taken in the
  integers, then held to the type's width as any arithmetic is. Of
  floats it is taken in the real numbers, then rounded to the nearest
  float of the type, a tie to the even one: the float the order of the
  values has no part in. An infinity among them is the sum, and both
  infinities or the NaN make it the NaN. No value sums to zero.
  """
  @spec sum([integer()], int_type()) :: integer() | :none
  @spec sum([float_value()], float_type()) :: float_value()
  def sum(values, type) when type in [:f32, :f64] do
    case total(values) do
      {numerator, denominator} -> nearest(numerator, denominator, type)
      not_finite -> not_finite
    end
  end

  def sum(values, type), do: settle(Enum.sum(values), type)

  @doc """
  The mean of `values`, integers or floats, as a float of `type`: their
  sum in the real numbers divided by how many they are, rounded once to
  the nearest float of the type. Where the values are floats that are
  not all finite it is what their sum is. No value has no mean.
  """
  @spec mean([integer()] | [float_value()], float_type()) :: float_value() | :none
  def mean([], _type), do: :none

  def mean(values, type) do
    case total(values) do
      {numerator, denominator} -> nearest(numerator, denominator * length(values), type)
      not_finite -> not_finite
    end
  end

  # The sum of numbers of one kind in the real numbers, as a fraction,
  # or what it is where a float among them is not finite.
  defp total(values) do
    cond do
      Enum.all?(values, &is_integer/1) ->
        {Enum.sum(values), 1}

      :nan in values or (:infinity in values and :neg_infinity in values) ->
        :nan

      :infinity in values ->
        :infinity

      :neg_infinity in values ->
        :neg_infinity

      true ->
        # Every finite float is a whole number of the least float's
        # steps, so the sum is one too.
        steps =
          Enum.reduce(values, 0, fn value, steps ->
            {numerator, denominator} = ratio(abs(value))
            scaled = div(numerator <<< 1074, denominator)
            if value < 0, do: steps - scaled, else: steps + scaled
          end)

        {steps, 1 <<< 1074}
    end
  end

  @doc "A string's length: its characters (Unicode scalar values), not its bytes."
  @spec strlen(String.t()) :: non_neg_integer()
  def strlen(text), do: text |> String.codepoints() |> length()

  @doc """
  `len` characters of `text` from character `start`, counted from 0. It
  has a value when `start` is from 0 to the text's length and `len` is
  not negative; a `len` past the end takes the rest.
  """
  @spec substr(String.t(), integer(), integer()) :: String.t() | :none
  def substr(text, start, len) do
    characters = String.codepoints(text)

    if len >= 0 and start >= 0 and start <= length(characters),
      do: characters |> Enum.drop(start) |> Enum.take(len) |> IO.iodata_to_binary(),
      else: :none
  end

  @doc """
  The `int32` a text spells: an optional `+` or `-`, then ASCII digits,
  with nothing around them, inside the type's width.
  """
  @spec to_number(String.t()) :: integer() | :none
  def to_number(text) do
    with true <- Regex.match?(~r/\A[+-]?[0-9]+\z/, text),
         value = String.to_integer(text),
         true <- fits?(value, :int32) do
      value
    else
      false -> :none
    end
  end

  @doc """
  A value as text: an integer in decimal, a boolean as `true` or
  `false`, a string as it is, and a float of `type` as
  `float_to_text/2` writes it.
  """
  @spec to_string(integer() | boolean() | String.t() | float_value(), atom()) :: String.t()
  def to_string(value, type \\ nil)

  def to_string(value, type) when type in [:f32, :f64], do: float_to_text(value, type)
  def to_string(value, _type) when is_integer(value), do: Integer.to_string(value)
  def to_string(value, _type) when is_boolean(value), do: Atom.to_string(value)
  def to_string(value, _type) when is_binary(value), do: value

  @doc "Whether `haystack` holds `needle`; every string holds the empty one."
  @spec contains?(String.t(), String.t()) :: boolean()
  def contains?("", _haystack), do: true
  def contains?(needle, haystack), do: :binary.match(haystack, needle) != :nomatch

  @typedoc "A pattern ready to match with: compiled, or one that does not compile."
  @type pattern :: {:ok, :re.mp()} | :invalid

  @doc """
  A regular expression held to a whole string. One that does not compile
  is `:invalid`, and matches nothing.
  """
  @spec pattern(String.t()) :: pattern()
  def pattern(source) do
    # The source is compiled alone first: one that is no pattern (`a)|(?:b`)
    # can become one inside the group that holds it to the whole string.
    # `\\z`, not `$`, which would also match before a final newline.
    with {:ok, _alone} <- :re.compile(source, [:unicode, :ucp]),
         {:ok, compiled} <- :re.compile(["\\A(?:", source, ")\\z"], [:unicode, :ucp]) do
      {:ok, compiled}
    else
      {:error, _reason} -> :invalid
    end
  end

  @doc "Whether the whole of `text` matches the pattern."
  @spec match?(pattern(), String.t()) :: boolean()
  def match?(:invalid, _text), do: false

  def match?({:ok, compiled}, text) do
    :re.run(text, compiled, capture: :none) == :match
  rescue
    # A string that is not UTF-8 matches nothing.
    ArgumentError -> false
  end

  # ---------------------------------------------------------------------------
  # Ranges
  # ---------------------------------------------------------------------------

  @doc """
  Whether `range(low, high)` has values at `type`: the two differ, and
  the number of whole numbers from one toward the other is one the type
  holds.
  """
  @spec range?(integer(), integer(), int_type()) :: boolean()
  def range?(low, high, type), do: low != high and fits?(abs(high - low), type)

  @doc """
  The values of `range(low, high)`: each whole number from `low` up to
  `high`, or down to it, and not `high` itself.
  """
  @spec range(integer(), integer()) :: Range.t()
  def range(low, high) when low < high, do: low..(high - 1)//1
  def range(low, high), do: low..(high + 1)//-1

  @doc "Whether `value` is one of the values of `range(low, high)`."
  @spec in_range?(integer(), integer(), integer()) :: boolean()
  def in_range?(value, low, high) when low < high, do: value >= low and value < high
  def in_range?(value, low, high), do: value <= low and value > high

  # ---------------------------------------------------------------------------
  # Order
  # ---------------------------------------------------------------------------

  @doc """
  How two values of one type order: integers by value, strings by their
  bytes, floats by value with the one NaN after every other float.
  Values of the other types are only ever held equal or not.
  """
  @spec compare(t(), t()) :: :lt | :eq | :gt
  def compare(same, same), do: :eq

  def compare(a, b) when is_float(a) or a in [:infinity, :neg_infinity, :nan] do
    case {rank(a), rank(b)} do
      {1, 1} when a < b -> :lt
      {1, 1} when a > b -> :gt
      {1, 1} -> :eq
      {ra, rb} when ra < rb -> :lt
      {_ra, _rb} -> :gt
    end
  end

  def compare(a, b) when a < b, do: :lt
  def compare(_a, _b), do: :gt

  defp rank(:neg_infinity), do: 0
  defp rank(:infinity), do: 2
  defp rank(:nan), do: 3
  defp rank(finite) when is_float(finite), do: 1

  @doc "The least of `values`, which are of one type and at least one."
  @spec least([t(), ...]) :: t()
  def least([first | rest]),
    do: Enum.reduce(rest, first, fn v, best -> if compare(v, best) == :lt, do: v, else: best end)

  @doc "The greatest of `values`, which are of one type and at least one."
  @spec greatest([t(), ...]) :: t()
  def greatest([first | rest]),
    do: Enum.reduce(rest, first, fn v, best -> if compare(v, best) == :gt, do: v, else: best end)

  @doc "How two lists of values order: by their first values that differ."
  @spec compare_all([t()], [t()]) :: :lt | :eq | :gt
  def compare_all([], []), do: :eq

  def compare_all([a | as], [b | bs]) do
    case compare(a, b) do
      :eq -> compare_all(as, bs)
      order -> order
    end
  end

  # ---------------------------------------------------------------------------
  # Floats
  # ---------------------------------------------------------------------------

  # The precision, the least exponent of the last place and the greatest
  # exponent of the first place of each float type.
  @formats %{f32: {24, -149, 127}, f64: {53, -1074, 1023}}

  @doc "Whether `value` is a float, of either type."
  @spec float?(term()) :: boolean()
  def float?(value), do: is_float(value) or value in [:infinity, :neg_infinity, :nan]

  @doc """
  A float as it is held: zero as `0.0`, and a finite value rounded to
  the nearest of `type`, to an infinity where it is past the type's
  greatest.
  """
  @spec float(float_value(), float_type()) :: float_value()
  def float(value, _type) when value in [:infinity, :neg_infinity, :nan], do: value
  def float(value, _type) when value == 0, do: 0.0
  def float(value, :f64) when is_float(value), do: value

  def float(value, :f32) when is_float(value) do
    case <<value::float-32>> do
      # A value nearer zero than the least `f32` rounds to a zero, which
      # is the one zero whatever side it came from.
      <<rounded::float-32>> when rounded == 0 -> 0.0
      <<rounded::float-32>> -> rounded
      # Past the greatest `f32`, the bits are an infinity's, which is no
      # Elixir float.
      _infinite -> if value > 0, do: :infinity, else: :neg_infinity
    end
  end

  # IEEE 754 arithmetic, with one zero. Erlang's raises where a result
  # is no finite float, and those results are spelled out here.
  defp float_arith(op, type, a, b) when op in [:add, :sub, :mul, :div, :mod],
    do: float(ieee(op, a, b), type)

  defp float_arith(:pow, type, a, b), do: float(float_power(a, b), type)

  # `pow` as C defines it, with one zero: every case that is no finite
  # power of finite numbers is spelled out, and the rest is the
  # platform's `pow`, whose last bit is its own.
  defp float_power(_a, b) when b == 0, do: 1.0
  defp float_power(a, _b) when a == 1, do: 1.0
  defp float_power(:nan, _b), do: :nan
  defp float_power(_a, :nan), do: :nan

  defp float_power(a, b) when b in [:infinity, :neg_infinity] do
    cond do
      a == -1 -> 1.0
      (is_float(a) and abs(a) < 1) == (b == :infinity) -> 0.0
      true -> :infinity
    end
  end

  defp float_power(:infinity, b), do: if(b > 0, do: :infinity, else: 0.0)

  defp float_power(:neg_infinity, b) do
    cond do
      b < 0 -> 0.0
      odd?(b) -> :neg_infinity
      true -> :infinity
    end
  end

  defp float_power(a, b) when a == 0, do: if(b > 0, do: 0.0, else: :infinity)

  defp float_power(a, b) do
    if a < 0 and not whole?(b) do
      :nan
    else
      try do
        :math.pow(a, b)
      rescue
        # Past the greatest float, toward the sign the power has.
        ArithmeticError -> if(a < 0 and odd?(b), do: :neg_infinity, else: :infinity)
      end
    end
  end

  # Past 2^53 every float is a whole number, and an even one.
  defp whole?(b), do: abs(b) >= 9_007_199_254_740_992.0 or b == Float.round(b)
  defp odd?(b), do: abs(b) < 9_007_199_254_740_992.0 and whole?(b) and rem(trunc(b), 2) != 0

  defp ieee(_op, :nan, _b), do: :nan
  defp ieee(_op, _a, :nan), do: :nan

  defp ieee(:sub, a, b), do: ieee(:add, a, negate(b))

  defp ieee(:add, a, b) when is_float(a) and is_float(b) do
    a + b
  rescue
    ArithmeticError -> infinity(sign(a))
  end

  defp ieee(:add, a, b) when is_float(a), do: b
  defp ieee(:add, a, b) when is_float(b), do: a
  defp ieee(:add, same, same), do: same
  defp ieee(:add, _one, _other), do: :nan

  defp ieee(:mul, a, b) when is_float(a) and is_float(b) do
    a * b
  rescue
    ArithmeticError -> infinity(sign(a) * sign(b))
  end

  # An infinity times zero is no number.
  defp ieee(:mul, a, b) when a == 0 or b == 0, do: :nan
  defp ieee(:mul, a, b), do: infinity(sign(a) * sign(b))

  defp ieee(:div, a, b) when is_float(a) and is_float(b) and b != 0 do
    a / b
  rescue
    ArithmeticError -> infinity(sign(a) * sign(b))
  end

  # Zero has no sign, so a division by it is toward the dividend's.
  defp ieee(:div, a, b) when is_float(a) and is_float(b),
    do: if(a == 0, do: :nan, else: infinity(sign(a)))

  defp ieee(:div, a, _b) when is_float(a), do: 0.0
  defp ieee(:div, a, b) when is_float(b), do: infinity(sign(a) * if(b == 0, do: 1, else: sign(b)))
  defp ieee(:div, _a, _b), do: :nan

  # The remainder has the sign of the dividend, as an integer's does.
  defp ieee(:mod, a, b) when is_float(a) and is_float(b),
    do: if(b == 0, do: :nan, else: :math.fmod(a, b))

  defp ieee(:mod, a, _b) when is_float(a), do: a
  defp ieee(:mod, _a, _b), do: :nan

  defp negate(:infinity), do: :neg_infinity
  defp negate(:neg_infinity), do: :infinity
  defp negate(finite), do: -finite

  defp sign(:infinity), do: 1
  defp sign(:neg_infinity), do: -1
  defp sign(finite), do: if(finite < 0, do: -1, else: 1)

  defp infinity(sign), do: if(sign < 0, do: :neg_infinity, else: :infinity)

  @doc """
  The float of `type` nearest an integer, ties to the even one.
  """
  @spec float_of_integer(integer(), float_type()) :: float_value()
  def float_of_integer(value, type), do: nearest(value, 1, type)

  @doc """
  The float of `type` a decimal spells: an optional `+` or `-`, digits,
  an optional `.` and digits, and an optional exponent (`e` or `E`, an
  optional sign, digits), with nothing around them. It is the float
  nearest the number spelled, ties to the even one, and an infinity
  where that is past the type's greatest. `:error` for any other text.
  """
  @spec float_of_decimal(String.t(), float_type()) :: {:ok, float_value()} | :error
  def float_of_decimal(text, type) do
    case Regex.run(~r/\A([+-]?)([0-9]+)(?:\.([0-9]+))?(?:[eE]([+-]?[0-9]+))?\z/, text) do
      [_, sign | parts] ->
        [whole, fraction, exponent] = parts ++ List.duplicate("", 3 - length(parts))
        digits = String.trim_leading(whole <> fraction, "0")
        scale = if(exponent == "", do: 0, else: String.to_integer(exponent)) - byte_size(fraction)
        sign = if sign == "-", do: -1, else: 1
        magnitude = byte_size(digits) + scale

        cond do
          digits == "" -> {:ok, 0.0}
          # Far past either end of any float: no arithmetic is needed to say so.
          magnitude > 400 -> {:ok, infinity(sign)}
          magnitude < -400 -> {:ok, 0.0}
          scale >= 0 -> {:ok, nearest(sign * String.to_integer(digits) * 10 ** scale, 1, type)}
          true -> {:ok, nearest(sign * String.to_integer(digits), 10 ** -scale, type)}
        end

      nil ->
        :error
    end
  end

  # The float of `type` nearest `numerator / denominator`, ties to even.
  defp nearest(0, _denominator, _type), do: 0.0

  defp nearest(numerator, denominator, type) do
    {precision, least, greatest} = Map.fetch!(@formats, type)
    n = abs(numerator)
    # The exponent of the last place: `n / d` has `precision` bits before it.
    estimate = bit_length(n) - bit_length(denominator) - precision
    exponent = max(settle_exponent(n, denominator, estimate, precision), least)
    quotient = round_half_even(n, denominator, exponent)
    # Rounding up may carry into one more bit.
    {quotient, exponent} =
      if quotient == 1 <<< precision,
        do: {quotient >>> 1, exponent + 1},
        else: {quotient, exponent}

    cond do
      quotient == 0 -> 0.0
      exponent + precision - 1 > greatest -> infinity(numerator)
      true -> assemble(numerator < 0, quotient, exponent, type)
    end
  end

  defp bit_length(n), do: n |> Integer.digits(2) |> length()

  # The exponent `e` with `2^(precision-1) <= n / (d * 2^e) < 2^precision`.
  defp settle_exponent(n, d, e, precision) do
    scaled = shifted_floor(n, d, e)

    cond do
      scaled >= 1 <<< precision -> settle_exponent(n, d, e + 1, precision)
      scaled < 1 <<< (precision - 1) -> settle_exponent(n, d, e - 1, precision)
      true -> e
    end
  end

  defp shifted_floor(n, d, e) when e >= 0, do: div(n, d <<< e)
  defp shifted_floor(n, d, e), do: div(n <<< -e, d)

  defp round_half_even(n, d, e) do
    {n, d} = if e >= 0, do: {n, d <<< e}, else: {n <<< -e, d}
    quotient = div(n, d)
    twice = 2 * rem(n, d)

    cond do
      twice > d -> quotient + 1
      twice < d -> quotient
      rem(quotient, 2) == 1 -> quotient + 1
      true -> quotient
    end
  end

  # The float that is `quotient * 2^exponent`, from its bits.
  defp assemble(negative?, quotient, exponent, type) do
    {precision, least, _greatest} = Map.fetch!(@formats, type)
    sign = if negative?, do: 1, else: 0
    hidden = 1 <<< (precision - 1)

    # A value below the least normal one has no hidden bit and the least
    # exponent.
    {biased, fraction} =
      if quotient >= hidden,
        do: {exponent - least + 1, quotient - hidden},
        else: {0, quotient}

    case type do
      :f64 ->
        <<value::float-64>> = <<sign::1, biased::11, fraction::52>>
        value

      :f32 ->
        <<value::float-32>> = <<sign::1, biased::8, fraction::23>>
        value
    end
  end

  @doc """
  A float as a constant of a program's text: every digit written out
  with no exponent, which FlowLog's text has no word for, the shortest
  that reads back as the same float, and a fraction, which is what
  tells a float from an integer there (`20000000000.0`, `0.0025`).
  """
  @spec float_constant(float()) :: String.t()
  def float_constant(value) when is_float(value) do
    text = float_to_text(value, :f64)
    if String.contains?(text, "."), do: text, else: text <> ".0"
  end

  @doc """
  A float as text: the shortest decimal that reads back as the same
  float of `type`, written out in full with no exponent (`0.1`, `100`,
  `0.0000001`), and `inf`, `-inf` or `NaN` for what is no number. Among
  decimals of that length it is the nearest the float.
  """
  @spec float_to_text(float_value(), float_type()) :: String.t()
  def float_to_text(:infinity, _type), do: "inf"
  def float_to_text(:neg_infinity, _type), do: "-inf"
  def float_to_text(:nan, _type), do: "NaN"
  def float_to_text(value, _type) when value == 0, do: "0"

  def float_to_text(value, type) do
    {numerator, denominator} = ratio(abs(value))
    # The place of the first digit: `10^place <= |value| < 10^(place+1)`.
    place = decimal_place(numerator, denominator)

    {digits, place} =
      Enum.find_value(1..17, fn count ->
        shortest(numerator, denominator, place, count, abs(value), type)
      end)

    if(value < 0, do: "-", else: "") <> positional(digits, place)
  end

  # A finite float as an exact fraction.
  defp ratio(value) do
    <<_sign::1, biased::11, fraction::52>> = <<value::float-64>>

    {mantissa, exponent} =
      if biased == 0, do: {fraction, -1074}, else: {fraction + (1 <<< 52), biased - 1075}

    if exponent >= 0, do: {mantissa <<< exponent, 1}, else: {mantissa, 1 <<< -exponent}
  end

  defp decimal_place(n, d) do
    estimate = div((bit_length(n) - bit_length(d)) * 30_103, 100_000)
    settle_place(n, d, estimate)
  end

  defp settle_place(n, d, place) do
    cond do
      scaled_compare(n, d, place + 1) != :lt -> settle_place(n, d, place + 1)
      scaled_compare(n, d, place) == :lt -> settle_place(n, d, place - 1)
      true -> place
    end
  end

  # How `n / d` orders against `10^place`.
  defp scaled_compare(n, d, place) do
    {left, right} = if place >= 0, do: {n, d * 10 ** place}, else: {n * 10 ** -place, d}

    cond do
      left < right -> :lt
      left > right -> :gt
      true -> :eq
    end
  end

  # The decimal of `count` digits nearest `n / d` that reads back as
  # `value`, as its digits and the place of the first, or `nil`.
  defp shortest(n, d, place, count, value, type) do
    # `n / d` in units of the last of `count` digits.
    shift = count - 1 - place
    {n, d} = if shift >= 0, do: {n * 10 ** shift, d}, else: {n, d * 10 ** -shift}
    below = div(n, d)
    twice = 2 * rem(n, d)

    # The two decimals around the float, the nearer first, the even one
    # first of two as near.
    candidates =
      cond do
        twice == 0 -> [below]
        twice < d -> [below, below + 1]
        twice > d -> [below + 1, below]
        rem(below, 2) == 0 -> [below, below + 1]
        true -> [below + 1, below]
      end

    Enum.find_value(candidates, fn digits ->
      text = Integer.to_string(digits)
      # Rounding up may carry into one more digit.
      place = place + byte_size(text) - count

      if digits > 0 and reads_back?(digits, -shift, value, type),
        do: {String.trim_trailing(text, "0"), place}
    end)
  end

  defp reads_back?(digits, scale, value, type) do
    read =
      if scale >= 0,
        do: nearest(digits * 10 ** scale, 1, type),
        else: nearest(digits, 10 ** -scale, type)

    read == value
  end

  # Digits with the place of the first, written with no exponent.
  defp positional(digits, place) do
    count = byte_size(digits)

    cond do
      place < 0 ->
        "0." <> String.duplicate("0", -place - 1) <> digits

      place + 1 >= count ->
        digits <> String.duplicate("0", place + 1 - count)

      true ->
        String.slice(digits, 0, place + 1) <> "." <> String.slice(digits, (place + 1)..-1//1)
    end
  end

  @doc """
  `to_float` of a value of `from`: the nearest `f64` to an integer, a
  float as it is, and the float a string spells, where it spells one
  that is finite.
  """
  @spec to_float(integer() | float_value() | String.t(), atom()) :: float_value() | :none
  def to_float(value, :symbol) do
    case float_of_decimal(value, :f64) do
      {:ok, float} when is_float(float) -> float
      _not_a_finite_float -> :none
    end
  end

  def to_float(value, from) when from in [:f32, :f64], do: value
  def to_float(value, _integer_type) when is_integer(value), do: float_of_integer(value, :f64)

  @doc """
  `trunc`: a float with its fraction dropped, where the rest is an
  `int32`. An infinity, a NaN and a float past either end have none.
  """
  @spec truncate(float_value()) :: integer() | :none
  def truncate(value) when is_float(value) do
    whole = trunc(value)
    if fits?(whole, :int32), do: whole, else: :none
  end

  def truncate(_not_finite), do: :none

  @doc """
  An integer as one of `type` (`to_int8` to `to_uint64`): the number
  itself where the type holds it, and no value where it does not. No
  conversion wraps or reads a number's bits as another type would.
  """
  @spec to_integer(integer(), int_type()) :: integer() | :none
  def to_integer(value, type) when is_integer(value),
    do: if(fits?(value, type), do: value, else: :none)

  @doc """
  The 64 bits a float is hashed by: those of the `f64` of its value,
  with the one NaN as the quiet NaN of no payload.
  """
  @spec float_bits(float_value()) :: non_neg_integer()
  def float_bits(:nan), do: 0x7FF8_0000_0000_0000
  def float_bits(:infinity), do: 0x7FF0_0000_0000_0000
  def float_bits(:neg_infinity), do: 0xFFF0_0000_0000_0000

  def float_bits(value) when is_float(value) do
    <<bits::unsigned-64>> = <<float(value, :f64)::float-64>>
    bits
  end
end
