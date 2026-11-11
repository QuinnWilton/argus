defmodule Herbrand.Dl.Lexer do
  @moduledoc false

  # Tokens of FlowLog's Datalog dialect.
  #
  # The lexer knows nothing of context: `.` is one token whether it ends a
  # rule, opens a directive or joins the segments of an instance path, and a
  # sign is never part of a number. The parser decides those from what is
  # around the token, which is why every token carries its byte range: two
  # tokens are one word only when nothing separates them.
  #
  # Comments (`//` and `#`, to the end of the line) are not tokens. Those
  # that stand alone on their line are returned by line number, for the
  # parser to attach to the statement that follows them.

  alias Herbrand.Dl.ParseError

  @typedoc """
  Where a token is: its one-based line, the byte offset its line starts
  at, and its own byte range in the source (the end is exclusive).
  """
  @type pos ::
          {line :: pos_integer(), line_start :: non_neg_integer(), start :: non_neg_integer(),
           stop :: non_neg_integer()}

  @typedoc "A punctuation token's kind: its own spelling."
  @type punct ::
          :"("
          | :")"
          | :"{"
          | :"}"
          | :","
          | :";"
          | :":"
          | :.
          | :=
          | :!=
          | :<
          | :<=
          | :>
          | :>=
          | :+
          | :-
          | :*
          | :/
          | :%
          | :^
          | :!
          | :":-"
          | :"<:"
          | :->

  @typedoc """
  A token: an identifier (a `?` prefix included), an unsigned integer, a
  float's spelling, a string's decoded value, `_`, punctuation, or the end
  of the source.
  """
  @type token ::
          {:ident, String.t(), pos()}
          | {:int, non_neg_integer(), pos()}
          | {:float, String.t(), pos()}
          | {:string, String.t(), pos()}
          | {:underscore, nil, pos()}
          | {punct(), nil, pos()}
          | {:eof, nil, pos()}

  @typedoc "The comments that stand alone on a line, by line number, without their marker."
  @type comments :: %{pos_integer() => String.t()}

  # Longest spelling first, so `:-` is not read as `:` then `-`.
  @puncts ~w[:- != <= >= <: -> ( ) { } , ; : . = < > + - * / % ^ !]

  @doc """
  The tokens of `source`, ending in `:eof`, and its stand-alone comments.
  Raises `Herbrand.Dl.ParseError` (with no file) on text that is no token.
  """
  @spec tokenize(String.t()) :: {[token()], comments()}
  def tokenize(source) when is_binary(source) do
    {tokens, comments, _trailing} = scan(source)
    {tokens, comments}
  end

  @doc """
  The tokens and stand-alone comments of `source` (`tokenize/1`), and the
  comments that follow a token on its line, by line number too. A printer
  that keeps every comment needs both.
  """
  @spec scan(String.t()) :: {[token()], comments(), comments()}
  def scan(source) when is_binary(source) do
    {tokens, {own, trailing}} =
      lex(
        source,
        %{source: source, line: 1, line_start: 0, offset: 0, blank: true},
        [],
        {%{}, %{}}
      )

    {tokens, own, trailing}
  end

  @doc "The one-based column, in characters, of a position in `source`."
  @spec column(String.t(), pos()) :: pos_integer()
  def column(source, {_line, line_start, start, _stop}) do
    String.length(binary_part(source, line_start, start - line_start)) + 1
  end

  # `blank` holds while only whitespace has been read on the current line.
  defp lex(<<>>, st, acc, comments) do
    pos = {st.line, st.line_start, st.offset, st.offset}
    {Enum.reverse([{:eof, nil, pos} | acc]), comments}
  end

  defp lex(<<"\n", rest::binary>>, st, acc, comments) do
    st = %{st | line: st.line + 1, line_start: st.offset + 1, offset: st.offset + 1, blank: true}
    lex(rest, st, acc, comments)
  end

  defp lex(<<c, rest::binary>>, st, acc, comments) when c in [?\s, ?\t, ?\r],
    do: lex(rest, %{st | offset: st.offset + 1}, acc, comments)

  defp lex(<<"//", rest::binary>>, st, acc, comments),
    do: comment(rest, 2, st, acc, comments)

  defp lex(<<"#", rest::binary>>, st, acc, comments),
    do: comment(rest, 1, st, acc, comments)

  defp lex(<<"\"", rest::binary>>, st, acc, comments) do
    {value, rest, st2} = quoted(rest, advance(st, 1), [], st)
    emit(:string, value, rest, st, st2, acc, comments)
  end

  defp lex(<<"r", c, _::binary>> = text, st, acc, comments) when c in [?", ?#] do
    case raw_string(text, st) do
      {:ok, value, rest, st2} -> emit(:string, value, rest, st, st2, acc, comments)
      :error -> word(text, st, acc, comments)
    end
  end

  defp lex(<<"0x", c, _::binary>> = text, st, acc, comments)
       when c in ?0..?9 or c in ?a..?f or c in ?A..?F do
    <<"0x", rest::binary>> = text
    {digits, rest} = take(rest, &hex?/1)
    st2 = advance(st, 2 + byte_size(digits))
    emit(:int, String.to_integer(digits, 16), rest, st, st2, acc, comments)
  end

  defp lex(<<c, _::binary>> = text, st, acc, comments) when c in ?0..?9 do
    {digits, rest} = take(text, &digit?/1)

    case rest do
      <<".", d, _::binary>> when d in ?0..?9 ->
        <<".", rest::binary>> = rest
        {fraction, rest} = take(rest, &digit?/1)
        text = digits <> "." <> fraction
        emit(:float, text, rest, st, advance(st, byte_size(text)), acc, comments)

      _ ->
        st2 = advance(st, byte_size(digits))
        emit(:int, String.to_integer(digits), rest, st, st2, acc, comments)
    end
  end

  defp lex(<<"?", c, _::binary>> = text, st, acc, comments)
       when c in ?a..?z or c in ?A..?Z or c == ?_ do
    <<"?", rest::binary>> = text

    case identifier(rest) do
      {name, rest} ->
        emit(:ident, "?" <> name, rest, st, advance(st, 1 + byte_size(name)), acc, comments)

      :error ->
        fail(st, "`?` must be followed by a variable name")
    end
  end

  defp lex(<<c, _::binary>> = text, st, acc, comments)
       when c in ?a..?z or c in ?A..?Z or c == ?_,
       do: word(text, st, acc, comments)

  for punct <- @puncts do
    defp lex(<<unquote(punct), rest::binary>>, st, acc, comments) do
      st2 = advance(st, unquote(byte_size(punct)))
      emit(unquote(String.to_atom(punct)), nil, rest, st, st2, acc, comments)
    end
  end

  defp lex(<<c::utf8, _::binary>>, st, _acc, _comments),
    do: fail(st, "unexpected character #{inspect(<<c::utf8>>)}")

  defp lex(_invalid, st, _acc, _comments), do: fail(st, "the source is not valid UTF-8")

  defp word(text, st, acc, comments) do
    case identifier(text) do
      {name, rest} ->
        emit(:ident, name, rest, st, advance(st, byte_size(name)), acc, comments)

      :error ->
        <<"_", rest::binary>> = text
        emit(:underscore, nil, rest, st, advance(st, 1), acc, comments)
    end
  end

  # An identifier is an optional `_`, a letter, then letters, digits and `_`.
  defp identifier(<<"_", c, _::binary>> = text) when c in ?a..?z or c in ?A..?Z,
    do: take(text, &word_char?/1)

  defp identifier(<<c, _::binary>> = text) when c in ?a..?z or c in ?A..?Z,
    do: take(text, &word_char?/1)

  defp identifier(_text), do: :error

  defp emit(kind, value, rest, st, st2, acc, comments) do
    token = {kind, value, {st.line, st.line_start, st.offset, st2.offset}}
    lex(rest, %{st2 | blank: false}, [token | acc], comments)
  end

  defp comment(rest, marker, st, acc, comments) do
    {text, rest} = take(rest, &(&1 != ?\n))
    {own, trailing} = comments
    said = comment_text(text)

    comments =
      if st.blank,
        do: {Map.put(own, st.line, said), trailing},
        else: {own, Map.put(trailing, st.line, said)}

    lex(rest, advance(st, marker + byte_size(text)), acc, comments)
  end

  # The space that conventionally follows the marker is not the comment's.
  defp comment_text(text) do
    case String.trim_trailing(text) do
      " " <> text -> text
      text -> text
    end
  end

  defp advance(st, bytes), do: %{st | offset: st.offset + bytes}

  defp take(text, pred), do: take(text, pred, 0)

  defp take(text, pred, n) do
    if n < byte_size(text) and pred.(:binary.at(text, n)),
      do: take(text, pred, n + 1),
      else: split(text, n)
  end

  defp split(text, n),
    do: {binary_part(text, 0, n), binary_part(text, n, byte_size(text) - n)}

  defp digit?(c), do: c in ?0..?9
  defp hex?(c), do: c in ?0..?9 or c in ?a..?f or c in ?A..?F
  defp word_char?(c), do: c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c == ?_

  # A quoted string in Rust's syntax. `open` is where it started, for the
  # error when it never ends.
  defp quoted(<<"\"", rest::binary>>, st, acc, _open),
    do: {IO.iodata_to_binary(Enum.reverse(acc)), rest, advance(st, 1)}

  defp quoted(<<"\\", rest::binary>>, st, acc, open), do: escape(rest, st, acc, open)

  defp quoted(<<"\n", rest::binary>>, st, acc, open) do
    st = %{st | line: st.line + 1, line_start: st.offset + 1, offset: st.offset + 1}
    quoted(rest, st, ["\n" | acc], open)
  end

  defp quoted(<<c::utf8, rest::binary>>, st, acc, open) do
    char = <<c::utf8>>
    quoted(rest, advance(st, byte_size(char)), [char | acc], open)
  end

  defp quoted(<<>>, _st, _acc, open), do: fail(open, "this string is never closed")
  defp quoted(_invalid, st, _acc, _open), do: fail(st, "the source is not valid UTF-8")

  @escapes %{?n => "\n", ?r => "\r", ?t => "\t", ?\\ => "\\", ?0 => <<0>>, ?' => "'", ?" => "\""}

  defp escape(<<c, rest::binary>>, st, acc, open) when is_map_key(@escapes, c),
    do: quoted(rest, advance(st, 2), [Map.fetch!(@escapes, c) | acc], open)

  defp escape(<<"x", a, b, rest::binary>>, st, acc, open) when a in ?0..?7 do
    if hex?(b) do
      quoted(rest, advance(st, 4), [<<String.to_integer(<<a, b>>, 16)>> | acc], open)
    else
      fail(st, "`\\x` takes two hexadecimal digits, at most 7F")
    end
  end

  defp escape(<<"u{", rest::binary>>, st, acc, open) do
    with {digits, <<"}", rest::binary>>} when digits != "" <- take(rest, &(hex?(&1) or &1 == ?_)),
         {code, ""} <- Integer.parse(String.replace(digits, "_", ""), 16),
         true <- code <= 0x10FFFF and code not in 0xD800..0xDFFF do
      quoted(rest, advance(st, 4 + byte_size(digits)), [<<code::utf8>> | acc], open)
    else
      _ -> fail(st, "`\\u{...}` takes the hexadecimal number of a Unicode scalar value")
    end
  end

  # A backslash at the end of a line joins the next line, without the
  # whitespace it starts with.
  defp escape(<<"\n", rest::binary>>, st, acc, open) do
    st = %{st | line: st.line + 1, line_start: st.offset + 2, offset: st.offset + 2}
    continuation(rest, st, acc, open)
  end

  defp escape(<<c::utf8, _::binary>>, st, _acc, _open) do
    fail(
      st,
      "unknown escape `\\#{<<c::utf8>>}` in a string; write `\\\\` for a backslash, " <>
        "or a raw string (r\"...\") for a regular expression"
    )
  end

  defp escape(_end, _st, _acc, open), do: fail(open, "this string is never closed")

  defp continuation(<<"\n", rest::binary>>, st, acc, open) do
    st = %{st | line: st.line + 1, line_start: st.offset + 1, offset: st.offset + 1}
    continuation(rest, st, acc, open)
  end

  defp continuation(<<c, rest::binary>>, st, acc, open) when c in [?\s, ?\t, ?\r],
    do: continuation(rest, advance(st, 1), acc, open)

  defp continuation(rest, st, acc, open), do: quoted(rest, st, acc, open)

  # A raw string: `r`, some `#`s, a quote, then anything up to a quote
  # followed by as many `#`s. `:error` when the text is an identifier that
  # merely starts with `r`.
  defp raw_string(<<"r", rest::binary>>, st) do
    {hashes, rest} = take(rest, &(&1 == ?#))

    case rest do
      <<"\"", rest::binary>> ->
        closing = "\"" <> hashes

        case :binary.match(rest, closing) do
          {at, length} ->
            {value, closed} = split(rest, at)
            {_closing, rest} = split(closed, length)
            consumed = 1 + byte_size(hashes) + 1 + at + length
            {:ok, value, rest, raw_lines(value, st, 2 + byte_size(hashes), consumed)}

          :nomatch ->
            fail(st, "this raw string is never closed")
        end

      _ ->
        :error
    end
  end

  # The position after a raw string: its value may span lines.
  defp raw_lines(value, st, opening, consumed) do
    case :binary.matches(value, "\n") do
      [] ->
        advance(st, consumed)

      newlines ->
        {last, 1} = List.last(newlines)

        %{
          st
          | line: st.line + length(newlines),
            line_start: st.offset + opening + last + 1,
            offset: st.offset + consumed
        }
    end
  end

  @spec fail(map(), String.t()) :: no_return()
  defp fail(st, message) do
    raise ParseError,
      line: st.line,
      column: column(st.source, {st.line, st.line_start, st.offset, st.offset}),
      message: message
  end
end
