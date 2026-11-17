defmodule Herbrand.FlowLog.Names do
  @moduledoc false

  # The names FlowLog cannot take, and why: knowledge of the engine, kept
  # on the engine's side.
  #
  # The language has no reserved name. A program whose output relation is
  # named `loop` means what any other does, and the reference engine
  # solves it. FlowLog refuses it, in two places, and `Herbrand.Check`
  # asks here when a program is to be hosted by an engine
  # (`interface: true`):
  #
  #   * **Its text.** FlowLog's grammar reserves some words in every
  #     naming position (a relation, a column, a type, a component, an
  #     instance, a variable), and reads a name as a letter, or one `_`
  #     and a letter, followed by letters, digits and `_`
  #     (`flowlog-parser/src/grammar.pest`). A variable may also be
  #     written with a leading `?`, which makes any such word a name.
  #     Two more words are no keywords and are read specially where an
  #     atom stands: `match(a, b)` and `contains(a, b)` in a rule's body
  #     are FlowLog's string tests, whatever relation the program
  #     declares under the name. FlowLog accepts such a program wherever
  #     the test has a meaning of its own, and solves another program
  #     than the one written (`string_test/2`).
  #   * **Its generated engine.** FlowLog makes a Rust interface for
  #     every program before it plans it
  #     (`flowlog-build/src/bindings.rs`), for the relations it keeps (an
  #     output something feeds, and every relation an output depends on).
  #     Each output relation becomes a field named as the relation,
  #     lower-cased, so an output named with a Rust keyword is refused.
  #     Each input, each relation with facts and each output, if it has a
  #     column, becomes a type named as the relation in Pascal case: one
  #     that comes to `Self` is refused, and so are two that come to one
  #     name (`call_edge` and `call__edge`, `x1` and `x_1`).
  #
  # An instance's relation is named with its instance (`walk.reach`), and
  # FlowLog writes the dot as `·`, which no keyword holds: `walk.loop` is
  # a name it takes.

  # `flowlog-parser/src/grammar.pest`, `keyword`.
  @keywords Map.from_keys(
              ~w[as fn overridable static append mutable True False count sum min max mean],
              true
            )

  # What `syn` does not read as an identifier (`syn::Ident`'s parser),
  # which is how FlowLog decides. A relation's field is its name in
  # lower case, so `Self` is not among them.
  @rust Map.from_keys(
          ~w[abstract as async await become box break const continue crate do dyn else enum
             extern false final fn for if impl in let loop macro match mod move mut override
             priv pub ref return self static struct super trait true try type typeof unsafe
             unsized use virtual where while yield],
          true
        )

  # `flowlog-parser/src/grammar.pest`, `string_constraint_op`: tried
  # before an atom in a body, a negation and a group, and only with two
  # arguments. The functions (`cat`, `strlen`, `substr`, `ord`,
  # `to_string`, `to_number`, `hash`) are read as relations there.
  @string_tests ~w[match contains]

  @doc """
  The string test FlowLog reads an atom of this relation as, or `nil`:
  `match` or `contains`, for a relation of two columns so named. A
  relation of an instance is named in its component by its last part
  alone, which is what is asked. Relations are named without regard to
  case, so a rule may spell `Match` as `match`: either is refused.
  """
  @spec string_test(String.t(), non_neg_integer()) :: String.t() | nil
  def string_test(relation, 2) when is_binary(relation) do
    local = relation |> String.split(".") |> List.last() |> Herbrand.Name.key()
    if local in @string_tests, do: local
  end

  def string_test(relation, arity) when is_binary(relation) and is_integer(arity), do: nil

  @doc """
  Every word FlowLog's grammar reserves, sorted: what a test holds to
  FlowLog's own parser, so that the two cannot come apart unseen.
  """
  @spec keywords() :: [String.t()]
  def keywords, do: @keywords |> Map.keys() |> Enum.sort()

  @doc "Whether FlowLog's grammar reserves the word."
  @spec keyword?(String.t()) :: boolean()
  def keyword?(name) when is_binary(name), do: is_map_key(@keywords, name)

  @doc """
  Whether FlowLog's text can spell the name of a relation, a column, a
  type, a component or an instance: an identifier that is no keyword.
  A relation of an instance is spelled when each of its parts is.
  """
  @spec spellable?(String.t()) :: boolean()
  def spellable?(name) when is_binary(name) do
    case :binary.match(name, ".") do
      :nomatch -> word?(name)
      _dotted -> name |> String.split(".") |> Enum.all?(&word?/1)
    end
  end

  defp word?(name), do: identifier?(name) and not is_map_key(@keywords, name)

  @doc "Whether FlowLog's text can spell the variable: a name, or `?` and an identifier."
  @spec variable?(String.t()) :: boolean()
  def variable?("?" <> name), do: identifier?(name)
  def variable?(name) when is_binary(name), do: identifier?(name) and not keyword?(name)

  # `"_"? ~ ASCII_ALPHA+ ~ (ASCII_ALPHANUMERIC | "_")*`. The checker asks
  # this of every name of a program on every compile, so it is a walk of
  # the bytes and no regular expression.
  defguardp is_letter(c) when c in ?a..?z or c in ?A..?Z

  defp identifier?(<<c, rest::binary>>) when is_letter(c), do: continues?(rest)
  defp identifier?(<<?_, c, rest::binary>>) when is_letter(c), do: continues?(rest)
  defp identifier?(_other), do: false

  defp continues?(<<>>), do: true

  defp continues?(<<c, rest::binary>>) when is_letter(c) or c in ?0..?9 or c == ?_,
    do: continues?(rest)

  defp continues?(_other), do: false

  @doc """
  The Rust keyword an output relation of this name would be a field
  named with, or `nil`: FlowLog refuses such an output.
  """
  @spec output_keyword(String.t()) :: String.t() | nil
  def output_keyword(relation) when is_binary(relation) do
    field = Herbrand.Name.key(relation)
    if is_map_key(@rust, field), do: field
  end

  @doc """
  The Rust type FlowLog names for an input, a relation with facts or an
  output: the relation's name in lower case, each `_` and `-` dropped
  and the letter after it (and the first) in upper case. A relation
  whose type is `Self`, and two relations of one type, are refused.
  """
  @spec type_alias(String.t()) :: String.t()
  def type_alias(relation) when is_binary(relation) do
    relation
    |> Herbrand.Name.key()
    |> String.replace(".", "·")
    |> String.split(["_", "-"])
    |> Enum.map_join(fn
      "" -> ""
      <<first::utf8, rest::binary>> -> String.upcase(<<first::utf8>>) <> rest
    end)
  end
end
