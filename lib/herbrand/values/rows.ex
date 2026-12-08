defmodule Herbrand.Values.Rows do
  @moduledoc false

  # The rows an input is given, held to its columns: what is a row of an
  # input, and what is said of one that is none.
  #
  # A row is a list of a value for each column, and a value is of its
  # column's type (`docs/herbrand/semantics.md`, "Values"): a string
  # that is UTF-8 text, an integer inside its type's width, a float, a
  # boolean, an id, a member of a closed type, and a record, a union's
  # value or a list of such values at any depth. The checker holds
  # every rule to the types, so the rows an input is given are the one
  # way a value of no type could come in, and they are refused where
  # they are given: by `Herbrand.Reference.solve/3` and by
  # `Herbrand.FlowLog.inputs/2`, which read the rows through this
  # module alone and so say the same of the same rows.
  #
  # The first fault is the one said: of the inputs in the order of
  # their names, of an input's rows in the order given, and of a row's
  # columns from the first, a value's parts before what follows it.
  #
  # A list longer than its type's `max:` is a value of the type that no
  # solve holds, and is the solve's to answer (`{:bound, type}`), not a
  # fault here.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.IR
  alias Herbrand.Reference.Value
  alias Herbrand.Values.Closed
  alias Herbrand.Values.Schema

  @typedoc """
  A column: its name, its type as declared, what the type is held as,
  and the closed type it is with its members, if it is one.
  """
  @type column :: %{
          name: String.t(),
          type: IR.type(),
          kind: term(),
          members: {String.t(), [String.t(), ...]} | nil
        }

  @typedoc "Each input's columns by the relation's key, with the program's schema."
  @type t :: %{
          schema: Schema.t(),
          inputs: %{String.t() => %{name: String.t(), columns: [column()]}}
        }

  @doc """
  What the rows of `inputs` are held to, each an input relation's name
  as declared with its fields, by the types `schema` declares.
  """
  @spec new(Schema.t(), [{String.t(), [IR.Field.t()]}]) :: t()
  def new(%Schema{} = schema, inputs) do
    %{
      schema: schema,
      inputs:
        Map.new(inputs, fn {name, fields} ->
          columns =
            for %IR.Field{name: column, type: type} <- fields do
              type = plain(type)

              %{
                name: column,
                type: type,
                kind: Schema.kind(schema, type),
                members: Closed.members(schema, type)
              }
            end

          {key(name), %{name: name, columns: columns}}
        end)
    }
  end

  defp plain({lattice, type}) when lattice in [:min, :max, :witness], do: type
  defp plain(type), do: type

  @doc """
  What is wrong with the first row of `given` that is no row of its
  input, or `nil` where every row is one. `given` holds the rows by the
  input's key; an input that is none of the program's is passed over.
  """
  @spec fault(t(), [{String.t(), term()}]) :: String.t() | nil
  def fault(%{inputs: inputs, schema: schema}, given) when is_list(given) do
    given
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.find_value(fn {key, rows} ->
      case inputs do
        %{^key => input} -> input_fault(rows, input, schema)
        _no_input -> nil
      end
    end)
  end

  defp input_fault(rows, %{name: name} = input, schema) do
    if is_list(rows) and not List.improper?(rows),
      do: rows_fault(rows, 1, input, schema),
      else: "the rows given for `#{name}` are no list: #{inspect(rows)}"
  end

  defp rows_fault([], _index, _input, _schema), do: nil

  defp rows_fault([row | rows], index, input, schema) do
    if row?(row, input.columns, schema),
      do: rows_fault(rows, index + 1, input, schema),
      else: said(row, index, input, schema)
  end

  # Whether a row is one: every row is asked, and only one that is none
  # is asked why.
  defp row?([value | values], [column | columns], schema),
    do: column_fault(value, column, schema) == nil and row?(values, columns, schema)

  defp row?([], [], _schema), do: true
  defp row?(_no_row, _columns, _schema), do: false

  # ---------------------------------------------------------------------------
  # What is said
  # ---------------------------------------------------------------------------

  defp said(row, index, %{name: name, columns: columns}, schema) do
    width = length(columns)
    names = Enum.map_join(columns, ", ", &"`#{&1.name}`")
    whole = "#{shown(row)} is given as row #{index} of the input `#{name}`"

    cond do
      not is_list(row) or List.improper?(row) ->
        "#{whole}, and is no list: a row is a list of a value for each of the relation's " <>
          "#{count(width, "column")} (#{names})"

      length(row) != width ->
        "#{whole}, and holds #{count(length(row), "value")} where the relation has " <>
          "#{count(width, "column")} (#{names})"

      true ->
        [row, columns, 1..width]
        |> Enum.zip()
        |> Enum.find_value(fn {value, column, position} ->
          with {steps, value, why} <- column_fault(value, column, schema) do
            "#{shown(value)} is given in column #{position}, `#{column.name}`, of the input " <>
              "`#{name}`#{inside(steps)} (row #{index}: #{shown(row)}), and #{why}"
          end
        end)
    end
  end

  defp count(1, noun), do: "1 #{noun}"
  defp count(n, noun), do: "#{n} #{noun}s"

  # A row or a value as it was given, short enough to read in a message.
  defp shown(term), do: inspect(term, limit: 12, printable_limit: 120)

  # Where in a column's value the value at fault stands, from the
  # outside in.
  defp inside([]), do: ""
  defp inside(steps), do: ", as " <> Enum.join(Enum.reverse(steps), " of ")

  # ---------------------------------------------------------------------------
  # A value against its type
  # ---------------------------------------------------------------------------

  # A column's value: `nil` for a value of the column's type, or the
  # value at fault, where it stands in the column's value, and why it
  # is none. The column's own type is read once, for every row.
  defp column_fault(value, %{type: type, kind: kind, members: members}, schema),
    do: fault(value, type, kind, members, "the column", schema)

  defp value_fault(value, type, holder, schema) do
    fault(value, type, Schema.kind(schema, type), Closed.members(schema, type), holder, schema)
  end

  defp fault(text, _type, {:scalar, :symbol}, members, holder, _schema) when is_binary(text) do
    cond do
      not String.valid?(text) ->
        {[], text, "is no `symbol`: a string is UTF-8 text, which these bytes are not"}

      members == nil ->
        nil

      true ->
        {closed, members} = members

        if text not in members do
          {[], text,
           "is no member of the closed type `#{closed}`, which #{holder} holds (it is one " <>
             "of #{Enum.map_join(members, ", ", &inspect/1)})"}
        end
    end
  end

  defp fault(flag, _type, {:scalar, :bool}, _members, _holder, _schema) when is_boolean(flag),
    do: nil

  defp fault(value, type, {:scalar, float}, _members, holder, _schema)
       when float in [:f32, :f64] do
    if not Value.float?(value) do
      {[], value,
       "is no #{named(type, float)}: #{holder} holds a float (`1.5`), or `:infinity`, " <>
         "`:neg_infinity` or `:nan` for one that is not finite" <> float_hint(value)}
    end
  end

  defp fault(value, type, {:scalar, :id128}, _members, holder, _schema) do
    if not Herbrand.Values.id?(value) do
      {[], value,
       "is no #{named(type, :id128)}: #{holder} holds an id, a whole number from 0 to " <>
         "2^128 - 1"}
    end
  end

  defp fault(value, type, {:scalar, integer}, _members, holder, _schema)
       when integer not in [:symbol, :bool] do
    {low, high} = Value.range(integer)

    cond do
      not is_integer(value) ->
        {[], value,
         "is no #{named(type, integer)}: #{holder} holds a whole number from #{low} to #{high}"}

      value < low or value > high ->
        {[], value,
         "is outside the type: #{article(named(type, integer))} is a whole number from " <>
           "#{low} to #{high}. " <> wider(value, integer, holder)}

      true ->
        nil
    end
  end

  defp fault(value, type, {:scalar, primitive}, _members, holder, _schema) do
    {[], value,
     "is no #{named(type, primitive)}: #{holder} holds #{held(primitive)}" <> text_hint(value)}
  end

  defp fault(value, _type, {:tuple, fields}, _members, _holder, schema)
       when is_tuple(value) and tuple_size(value) == length(fields) do
    fields
    |> Enum.zip(Tuple.to_list(value))
    |> Enum.find_value(fn {{field, type}, part} ->
      with {steps, part, why} <- value_fault(part, type, "the field", schema),
           do: {["the `#{field}` of a record" | steps], part, why}
    end)
  end

  defp fault(value, _type, {:tuple, fields}, _members, holder, _schema) do
    {[], value,
     "is no record: #{holder} holds a tuple of #{count(length(fields), "value")} " <>
       "(#{Enum.map_join(fields, ", ", &"`#{elem(&1, 0)}`")})"}
  end

  defp fault(value, _type, {:union, union, constructors}, _members, _holder, schema) do
    with true <- is_tuple(value) and tuple_size(value) > 0,
         [tag | parts] = Tuple.to_list(value),
         %{fields: fields} when length(fields) == length(parts) <-
           Enum.find(constructors, &(is_atom(tag) and &1.name == Atom.to_string(tag))) do
      fields
      |> Enum.zip(parts)
      |> Enum.find_value(fn {{field, type}, part} ->
        with {steps, part, why} <- value_fault(part, type, "the field", schema),
             do: {["the `#{field}` of #{article("`#{tag}`")}" | steps], part, why}
      end)
    else
      _no_constructor ->
        {[], value,
         "is no value of the type `#{union}`: its values are " <>
           Enum.map_join(constructors, ", ", &"`#{term(&1)}`")}
    end
  end

  defp fault(value, _type, {:list, list, element}, _members, _holder, schema) do
    if is_list(value) and not List.improper?(value) do
      Enum.find_value(value, fn part ->
        with {steps, part, why} <- value_fault(part, element, "each element", schema),
             do: {["an element" | steps], part, why}
      end)
    else
      {[], value, "is no value of the type `#{list}`: a list of #{element_name(element)}"}
    end
  end

  # A type the program does not declare is the checker's to refuse.
  defp fault(_value, _type, _unknown, _members, _holder, _schema), do: nil

  # A type as a message names it: the primitive by the word a column is
  # declared with, and a subtype by its name and what it is held as.
  defp named({:named, name}, primitive), do: "`#{name}` (#{word(primitive)})"
  defp named(_primitive, primitive), do: word(primitive)

  # An `int32` is declared `number`, and is named so wherever a type is.
  defp word(:int32), do: "`number`"
  defp word(primitive), do: "`#{primitive}`"

  defp element_name({:named, name}), do: "`#{name}`"
  defp element_name(primitive) when is_atom(primitive), do: word(primitive)
  defp element_name(_record), do: "records"

  # `an int64`, `an f64`, `a uint8`, `a number`: by how the name is said.
  defp article("`f" <> _ = name), do: "an #{name}"
  defp article("`" <> <<letter, _::binary>> = name) when letter in ~c"aeio", do: "an #{name}"
  defp article(name), do: "a #{name}"

  defp held(:symbol), do: "a string"
  defp held(:bool), do: "`true` or `false`"

  # A name is often an atom to its host, and a string to a rule.
  defp text_hint(value) when is_atom(value) and value not in [nil, true, false],
    do: " (`#{inspect(Atom.to_string(value))}`, not `#{inspect(value)}`)"

  defp text_hint(_value), do: ""

  # Elixir writes a float with its point, and `7` is an integer.
  defp float_hint(value) when is_integer(value), do: " (`#{value}.0`, not `#{value}`)"
  defp float_hint(_value), do: ""

  # What to declare for a whole number its type does not hold: the
  # integer type that holds it, where one does, and the float that holds
  # a number of any size without its last digits.
  defp wider(value, integer, holder) do
    place = String.replace_prefix(holder, "each ", "the ")

    case Enum.find([:int64, :uint64] -- [integer], &Value.fits?(value, &1)) do
      nil ->
        "No integer type holds it: declare #{place} `f64` where it need not be exact, or " <>
          "`symbol` for its digits"

      type ->
        "Declare #{place} `#{type}` to hold it, or `f64` where it need not be exact"
    end
  end

  # A constructor as the term a host gives a value of it.
  defp term(%{name: name, fields: []}), do: "{:#{name}}"

  defp term(%{name: name, fields: fields}),
    do: "{:#{name}, #{Enum.map_join(fields, ", ", &elem(&1, 0))}}"
end
