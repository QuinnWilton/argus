defmodule Herbrand.Values.Closed do
  @moduledoc false

  # The rows an input is given, held to the members of the closed types
  # their columns hold.
  #
  # A closed type's values are its members
  # (`docs/herbrand/semantics.md`, `value.closed`). The checker holds
  # every rule to that, and a rule reads a value of the type only from a
  # column of it, so the one way left for a string that is no member to
  # stand where the type is held is a row an input is given. It is
  # refused where the rows are given: by `Herbrand.Reference.solve/3`,
  # by `Herbrand.FlowLog.inputs/2`, and by `Herbrand.Program.given/2`,
  # which writes rows into the program.
  #
  # The type is held in a column of it, and at any depth of what a
  # column holds: a record's field, a union value's, a list's element.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.IR
  alias Herbrand.Values.Schema

  @typedoc """
  The columns of a program's inputs that may hold a value of a closed
  type, by the relation's key: the relation as declared, and each such
  column's place, name and type. An input with no such column is left
  out, and so costs a solve nothing for each row.
  """
  @type t :: %{
          schema: Schema.t(),
          inputs: %{String.t() => {String.t(), [{non_neg_integer(), String.t(), IR.type()}]}}
        }

  @typedoc """
  A string given where a closed type is held that is no member of it:
  the input and its column, the string, and the type with its members.
  """
  @type stray :: %{
          relation: String.t(),
          column: String.t(),
          value: String.t(),
          type: String.t(),
          members: [String.t(), ...]
        }

  @doc """
  What holds a closed type among `inputs`, each an input relation's
  name as declared with its fields, by the types `schema` declares.
  """
  @spec new(Schema.t(), [{String.t(), [IR.Field.t()]}]) :: t()
  def new(%Schema{} = schema, inputs) do
    held =
      for {name, fields} <- inputs,
          columns =
            for(
              {%IR.Field{name: column, type: type}, index} <- Enum.with_index(fields),
              type = plain(type),
              reaches?(schema, type, []),
              do: {index, column, type}
            ),
          columns != [],
          into: %{},
          do: {key(name), {name, columns}}

    %{schema: schema, inputs: held}
  end

  @doc """
  The first string in `rows`, the rows given to the input whose key is
  `relation`, that stands where a closed type is held and is no member
  of it, or `nil`. A row or a value that is not of its column's shape
  is passed over: it is whoever reads the rows' to refuse.
  """
  @spec stray(t(), String.t(), term()) :: stray() | nil
  def stray(%{inputs: inputs, schema: schema}, relation, rows) do
    case inputs do
      %{^relation => {name, columns}} when is_list(rows) ->
        if List.improper?(rows),
          do: nil,
          else: Enum.find_value(rows, &row(&1, name, columns, schema))

      _holds_none_or_no_rows ->
        nil
    end
  end

  defp row(row, name, columns, schema) when is_list(row) do
    Enum.find_value(columns, fn {index, column, type} ->
      with false <- List.improper?(row),
           {:ok, value} <- Enum.fetch(row, index),
           {text, closed, members} <- value(schema, type, value) do
        %{relation: name, column: column, value: text, type: closed, members: members}
      else
        _member -> nil
      end
    end)
  end

  defp row(_no_row, _name, _columns, _schema), do: nil

  @doc "What is said of a string that is no member, where the rows are refused."
  @spec message(stray()) :: String.t()
  def message(%{relation: relation, column: column, value: value, type: type, members: members}) do
    "#{inspect(value)} is given in the column `#{column}` of the input `#{relation}`, and is " <>
      "no member of the closed type `#{type}`, which the column holds (it is one of " <>
      "#{Enum.map_join(members, ", ", &inspect/1)})"
  end

  @doc """
  The closed type that `type` is or descends from, as declared, with
  its members, or `nil` for a type that lists none.
  """
  @spec members(Schema.t(), IR.column_type()) :: {String.t(), [String.t(), ...]} | nil
  def members(%Schema{} = schema, type) do
    case plain(type) do
      {:named, name} -> members(schema, name, [])
      _unnamed -> nil
    end
  end

  defp members(%Schema{types: types} = schema, name, seen) do
    key = key(name)

    case types do
      %{^key => %IR.TypeDecl{name: declared, members: [_ | _] = members}} ->
        {declared, members}

      %{^key => %IR.TypeDecl{type: {:named, parent}}} ->
        if key in seen, do: nil, else: members(schema, parent, [key | seen])

      _open_or_undeclared ->
        nil
    end
  end

  defp plain({lattice, type}) when lattice in [:min, :max, :witness], do: type
  defp plain(type), do: type

  # Whether a value of `type` may hold a value of a closed type. A
  # union or a list may hold itself: one met again adds nothing.
  defp reaches?(schema, type, seen) do
    if members(schema, type) != nil do
      true
    else
      case Schema.kind(schema, type) do
        {:tuple, fields} ->
          Enum.any?(fields, fn {_field, type} -> reaches?(schema, type, seen) end)

        {:union, name, constructors} ->
          key(name) not in seen and
            Enum.any?(constructors, fn %{fields: fields} ->
              Enum.any?(fields, fn {_field, type} ->
                reaches?(schema, type, [key(name) | seen])
              end)
            end)

        {:list, name, element} ->
          key(name) not in seen and reaches?(schema, element, [key(name) | seen])

        _scalar_or_undeclared ->
          false
      end
    end
  end

  # The first string of `value` that stands where a closed type is held
  # and is no member: the string, the type and its members.
  defp value(schema, type, value) do
    case members(schema, type) do
      {closed, members} ->
        if is_binary(value) and value not in members, do: {value, closed, members}

      nil ->
        inside(Schema.kind(schema, type), type, value, schema)
    end
  end

  defp inside({:tuple, fields}, _type, value, schema)
       when is_tuple(value) and tuple_size(value) == length(fields) do
    fields
    |> Enum.zip(Tuple.to_list(value))
    |> Enum.find_value(fn {{_field, type}, value} -> value(schema, type, value) end)
  end

  defp inside({:union, _name, constructors}, _type, value, schema)
       when is_tuple(value) and tuple_size(value) > 0 do
    [tag | values] = Tuple.to_list(value)

    case Enum.find(constructors, &(is_atom(tag) and &1.name == Atom.to_string(tag))) do
      %{fields: fields} when length(fields) == length(values) ->
        fields
        |> Enum.zip(values)
        |> Enum.find_value(fn {{_field, type}, value} -> value(schema, type, value) end)

      _no_constructor ->
        nil
    end
  end

  defp inside({:list, _name, element}, _type, value, schema) when is_list(value) do
    if List.improper?(value),
      do: nil,
      else: Enum.find_value(value, &value(schema, element, &1))
  end

  defp inside(_kind, _type, _value, _schema), do: nil
end
