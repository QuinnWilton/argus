defmodule Herbrand.Reference.Value do
  @moduledoc """
  Values and the functions over them, as `docs/herbrand/semantics.md`
  defines them.

  A value is an integer (of any integer type), a string (a symbol), a
  boolean, a tuple of values, a union value (a tuple of its
  constructor's name, an atom, and its fields' values) or a list of
  values (`Herbrand.Values`). Every function here is total over
  well-typed values: where the semantics give a function no value
  (a division by zero, an integer that leaves its type's width, a
  `to_number` of text that is no number), it answers `:none`, and the
  rule being evaluated derives no row from that binding.
  """

  import Bitwise

  @typedoc "A value of a column or an expression."
  @type t :: integer() | String.t() | boolean() | tuple() | [t()]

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

  @doc """
  `a op b` at `type`. Division and remainder truncate toward zero and
  have no value for a zero divisor. A result outside the type's width
  has no value.
  """
  @spec arith(Herbrand.IR.arith_op(), int_type(), integer(), integer()) :: integer() | :none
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
  # bases whose every power is 1 or -1.
  defp power(type, base, exponent) do
    {_bits, signed} = Map.fetch!(@bits, type)

    cond do
      signed and base == 1 -> 1
      signed and base == -1 -> if rem(exponent, 2) == 0, do: 1, else: -1
      exponent < 0 -> 0
      true -> power_within(base, exponent, type)
    end
  end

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
  The sum of `values` at `type`: taken in the integers, then held to the
  type's width as any arithmetic is.
  """
  @spec sum([integer()], int_type()) :: integer() | :none
  def sum(values, type), do: settle(Enum.sum(values), type)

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

  @doc "A value as text: an integer in decimal, a boolean as `true` or `false`, a string as it is."
  @spec to_string(integer() | boolean() | String.t()) :: String.t()
  def to_string(value) when is_integer(value), do: Integer.to_string(value)
  def to_string(value) when is_boolean(value), do: Atom.to_string(value)
  def to_string(value) when is_binary(value), do: value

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
    # `\\z`, not `$`, which would also match before a final newline.
    case :re.compile(["\\A(?:", source, ")\\z"], [:unicode, :ucp]) do
      {:ok, compiled} -> {:ok, compiled}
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
end
