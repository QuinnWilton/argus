defmodule Argus.Tsv do
  @moduledoc """
  The tab-separated text of `.facts` files and of an engine's outputs.

  A field is the bytes between two tabs, and a row the bytes up to a
  newline, with no quoting: a value holding either character would move
  every column after it (unescaped, `def unquote(:"a\\tb")()` writes a
  six-column `function_def` row into a five-column relation, and the
  engine refuses the whole program's facts over it). So every field is
  escaped on the way out and unescaped on the way back in:

  | character                     | written as |
  | ----------------------------- | ---------- |
  | `\\`                          | `\\\\`     |
  | tab                           | `\\t`      |
  | newline                       | `\\n`      |
  | carriage return               | `\\r`      |
  | a byte that is not UTF-8 text | `\\xHH`    |

  An engine reads every field the same way (`native/flowlog/engine`,
  `host.rs`), and writes every symbol of its outputs so: a rule sees the
  value itself, so a string literal in a program, and what `cat`,
  `substr` or `to_string` compute, is the text it says, and is written
  out escaped.

  A field is any binary (a literal's bytes, an atom's name), but an
  engine's symbols are UTF-8 text. A byte that no valid UTF-8 sequence
  holds is written as its two upper-case hex digits, and an engine holds
  it as a character of its own, U+10FF00 plus the byte, which it writes
  back as the same escape. So that no character is held as two different
  values, a character of that range (U+10FF80 to U+10FFFF, the end of
  the last private use plane) is written as its bytes' escapes too, and
  an engine refuses one written raw.

  A field that holds none of these characters and only ASCII (nearly
  every field) is written and read as it is.
  """

  @doc """
  The lines of a `.facts` file holding `rows`, as iodata: each row's
  escaped fields joined by tabs and ended by a newline.
  """
  @spec encode([[String.t()]]) :: iodata()
  def encode(rows), do: Enum.map(rows, &encode_row/1)

  @doc "One row's line, newline included."
  @spec encode_row([String.t()]) :: iodata()
  def encode_row(row), do: [row |> Enum.map(&escape/1) |> Enum.intersperse("\t"), "\n"]

  @doc """
  The rows of a `.facts` or engine output file's `content`, each field
  unescaped.

  Only the newline that ends the last row is dropped: an empty line in
  the middle is a row whose single field is the empty string, not
  padding.
  """
  @spec decode(binary()) :: [[String.t()]]
  def decode(""), do: []

  def decode(content) when is_binary(content) do
    # `:binary.split/3` rather than `String.split/2`, which reads its
    # options on every call: a program's line_info is hundreds of
    # thousands of lines.
    lines = :binary.split(content, "\n", [:global])
    lines = if List.last(lines) == "", do: Enum.drop(lines, -1), else: lines

    # Nearly every file holds no backslash at all, and then there is
    # nothing to undo in any of its fields.
    if :binary.match(content, "\\") == :nomatch do
      Enum.map(lines, &:binary.split(&1, "\t", [:global]))
    else
      Enum.map(lines, fn line ->
        line |> :binary.split("\t", [:global]) |> Enum.map(&unescape/1)
      end)
    end
  end

  @doc "A field as it is written, with its special characters escaped."
  @spec escape(binary()) :: String.t()
  def escape(field) when is_binary(field) do
    if special?(field), do: escape_all(field, []), else: field
  end

  # A byte scan rather than `:binary.match/2` over the characters: a list
  # pattern is compiled on every call, and every field of every fact row
  # comes through here — on 650k rows the compiles were five sixths of
  # encoding them. A compiled pattern cannot be a module literal, and the
  # fields are short enough that scanning them is as fast as matching one.
  defp special?(<<byte, _::binary>>) when byte in [?\\, ?\t, ?\n, ?\r] or byte >= 0x80,
    do: true

  defp special?(<<_, rest::binary>>), do: special?(rest)
  defp special?(<<>>), do: false

  defp escape_all(<<>>, acc), do: acc |> Enum.reverse() |> IO.iodata_to_binary()
  defp escape_all(<<"\\", rest::binary>>, acc), do: escape_all(rest, ["\\\\" | acc])
  defp escape_all(<<"\t", rest::binary>>, acc), do: escape_all(rest, ["\\t" | acc])
  defp escape_all(<<"\n", rest::binary>>, acc), do: escape_all(rest, ["\\n" | acc])
  defp escape_all(<<"\r", rest::binary>>, acc), do: escape_all(rest, ["\\r" | acc])

  defp escape_all(<<byte, rest::binary>>, acc) when byte < 0x80,
    do: escape_all(rest, [byte | acc])

  # The characters an engine holds a byte that is not text as: written
  # as their bytes, as such a byte is.
  defp escape_all(<<char::utf8, rest::binary>>, acc) when char >= 0x10FF80 do
    escaped = <<char::utf8>> |> :binary.bin_to_list() |> Enum.map(&escape_byte/1)
    escape_all(rest, [escaped | acc])
  end

  # A whole UTF-8 sequence (never a surrogate or an overlong form, which
  # the match refuses as an engine's reader does) is text as it stands.
  defp escape_all(<<char::utf8, rest::binary>>, acc), do: escape_all(rest, [<<char::utf8>> | acc])

  defp escape_all(<<byte, rest::binary>>, acc), do: escape_all(rest, [escape_byte(byte) | acc])

  defp escape_byte(byte), do: ["\\x", hex(div(byte, 16)), hex(rem(byte, 16))]

  @doc """
  The text an engine holds a field as: the field itself where it is
  UTF-8 text, with each byte that is not (and each byte of a character
  of the range kept for them) as the character the engine holds it as,
  U+10FF00 plus the byte.

  What an engine computes from a symbol it computes from this text: its
  `hash` of a field is the hash of these bytes, which is what a value's
  id is computed from on both sides (`Argus.Values.hash128/1`).

      iex> Argus.Tsv.held("text")
      "text"

      iex> Argus.Tsv.held(<<?a, 0xFF>>) == <<?a, 0x10FFFF::utf8>>
      true
  """
  @spec held(binary()) :: String.t()
  def held(field) when is_binary(field) do
    if high?(field), do: held_all(field, []), else: field
  end

  defp high?(<<byte, _::binary>>) when byte >= 0x80, do: true
  defp high?(<<_, rest::binary>>), do: high?(rest)
  defp high?(<<>>), do: false

  # The same reading as `escape_all/2`'s: what is written as a byte's
  # escape is held as that byte's character.
  defp held_all(<<>>, acc), do: acc |> Enum.reverse() |> IO.iodata_to_binary()

  defp held_all(<<char::utf8, rest::binary>>, acc) when char >= 0x10FF80 do
    held = <<char::utf8>> |> :binary.bin_to_list() |> Enum.map(&held_byte/1)
    held_all(rest, [held | acc])
  end

  defp held_all(<<char::utf8, rest::binary>>, acc), do: held_all(rest, [<<char::utf8>> | acc])
  defp held_all(<<byte, rest::binary>>, acc), do: held_all(rest, [held_byte(byte) | acc])

  defp held_byte(byte), do: <<0x10FF00 + byte::utf8>>

  defp hex(digit) when digit < 10, do: ?0 + digit
  defp hex(digit), do: ?A + digit - 10

  @doc """
  The value a written field stands for. A backslash before anything
  other than what this module escapes cannot have been written by
  `escape/1`, and is kept as it stands.
  """
  @spec unescape(String.t()) :: binary()
  def unescape(field) when is_binary(field) do
    case :binary.match(field, "\\") do
      :nomatch -> field
      _ -> unescape_all(field, [])
    end
  end

  defp unescape_all(<<>>, acc), do: acc |> Enum.reverse() |> IO.iodata_to_binary()
  defp unescape_all(<<"\\\\", rest::binary>>, acc), do: unescape_all(rest, ["\\" | acc])
  defp unescape_all(<<"\\t", rest::binary>>, acc), do: unescape_all(rest, ["\t" | acc])
  defp unescape_all(<<"\\n", rest::binary>>, acc), do: unescape_all(rest, ["\n" | acc])
  defp unescape_all(<<"\\r", rest::binary>>, acc), do: unescape_all(rest, ["\r" | acc])

  defp unescape_all(<<"\\x", high, low, rest::binary>>, acc)
       when (high in ?0..?9 or high in ?A..?F) and (low in ?0..?9 or low in ?A..?F),
       do: unescape_all(rest, [unhex(high) * 16 + unhex(low) | acc])

  defp unescape_all(<<byte, rest::binary>>, acc), do: unescape_all(rest, [byte | acc])

  defp unhex(digit) when digit in ?0..?9, do: digit - ?0
  defp unhex(digit), do: digit - ?A + 10
end
