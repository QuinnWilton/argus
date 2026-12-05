defmodule Argus.Values.Renaming do
  @moduledoc false

  # How union values are spelled where rows are compared: for each type,
  # a function from a value to the text that stands in its column's
  # place, one column or several.
  #
  # A change that makes a column a value's changes every row that holds
  # it: where a relation held `("param", "3")` in two columns it holds
  # one id, and where it held `""` for "no site" it holds `nowhere()`.
  # Such a change is meant to move no row *but for the spelling*, and a
  # renaming states the spelling, so that the rows before and the rows
  # after can be held equal as sets (`Argus.Facts.Diff`,
  # `Argus.FlowLog.Bench`):
  #
  #     %{
  #       "where" => fn
  #         {:at, site} -> site
  #         {:nowhere} -> ""
  #       end,
  #       "source" => fn
  #         {:param, pos} -> ["param", Integer.to_string(pos)]
  #         {:result, call} -> ["result", call]
  #       end
  #     }
  #
  # A function is given the whole value, the values inside it too, and
  # answers the column or the columns that stand where the value stood. A
  # type without a function is spelled as one column, by
  # `Argus.Values.spell/1`.
  #
  # On a command line a renaming is a file of Elixir that evaluates to
  # such a map (`read!/1`), its keys the types' names as strings or atoms.

  @typedoc "A renaming: each type's name with how a value of it is spelled."
  @type t :: %{optional(String.t()) => (term() -> String.t() | [String.t()])}

  @doc """
  The renaming a file of Elixir evaluates to. Raises `ArgumentError`
  when the file's value is not a map of types to functions of one
  argument.
  """
  @spec read!(Path.t()) :: t()
  def read!(path) do
    {value, _bindings} = Code.eval_file(path)
    new!(value, path)
  end

  @doc "A renaming from a map whose keys are strings or atoms."
  @spec new!(map(), String.t()) :: t()
  def new!(map, from \\ "the renaming") do
    unless is_map(map) and Enum.all?(map, &entry?/1) do
      raise ArgumentError,
            "#{from} is not a renaming: a map from a type's name to a function of a value " <>
              "(`%{\"where\" => fn {:at, site} -> site; {:nowhere} -> \"\" end}`)"
    end

    Map.new(map, fn {type, spell} -> {to_string(type), spell} end)
  end

  defp entry?({type, spell}), do: (is_binary(type) or is_atom(type)) and is_function(spell, 1)

  @doc """
  The columns that stand for a value of the type named: the renaming's,
  or the value as `Argus.Values.spell/1` writes it. Raises
  `ArgumentError` when the type's function answers anything but a
  string or a list of strings.
  """
  @spec spell(term(), String.t() | atom(), t()) :: [String.t()]
  def spell(value, type, renaming) do
    case Map.get(renaming, to_string(type)) do
      # A value host code holds as text (a function's ID) is that text.
      nil when is_binary(value) -> [value]
      nil -> [Argus.Values.spell(value)]
      spell -> columns!(spell.(value), type, value)
    end
  end

  defp columns!(column, _type, _value) when is_binary(column), do: [column]

  defp columns!(columns, type, value) do
    if is_list(columns) and Enum.all?(columns, &is_binary/1) do
      columns
    else
      raise ArgumentError,
            "the renaming of `#{type}` spells #{inspect(value)} as #{inspect(columns)}, " <>
              "which is neither a string nor a list of strings"
    end
  end

  @doc """
  A row with each value spelled in its column's place: `kinds` says,
  for each column, the type of the value it holds, or `nil` for a
  column of text, which stays as it is.
  """
  @spec row([term()], [String.t() | atom() | nil], t()) :: [String.t()]
  def row(row, kinds, renaming) do
    row
    |> Enum.zip(kinds)
    |> Enum.flat_map(fn
      {column, nil} -> [column]
      {value, type} -> spell(value, type, renaming)
    end)
  end
end
