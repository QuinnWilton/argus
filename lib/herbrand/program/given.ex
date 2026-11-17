defmodule Herbrand.Program.Given do
  @moduledoc false

  # Rows a host gives a program's inputs, written into the program as
  # facts (`Herbrand.Program.given/2`): each value read by the type of
  # the column it stands in, and refused where it is no value of it.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.IR
  alias Herbrand.Values.Schema

  @doc false
  @spec given(IR.Program.t(), %{optional(atom() | String.t()) => [[term()]]}) :: IR.Program.t()
  def given(%IR.Program{statements: statements} = program, rows) when is_map(rows) do
    rows =
      Enum.reduce(rows, %{}, fn {name, rows}, given ->
        name = to_string(name)

        if not is_list(rows) or List.improper?(rows) do
          raise ArgumentError,
                "the rows given to `#{name}` are a list of rows, not #{inspect(rows)}"
        end

        # Names are matched without regard to case, so two that differ
        # only by it are one relation given twice.
        key = key(name)

        case given do
          %{^key => {other, _rows}} ->
            raise ArgumentError,
                  "rows are given to `#{other}` and to `#{name}`, which are one relation"

          _first ->
            Map.put(given, key, {name, rows})
        end
      end)

    inputs = for %IR.Input{relation: name} <- statements, into: %{}, do: {key(name), true}

    declared =
      for %IR.Relation{name: name} = relation <- statements, into: %{}, do: {key(name), relation}

    schema = Schema.new(program)

    facts =
      for {key, {name, rows}} <- Enum.sort(rows), row <- rows do
        relation = given_relation!(declared, inputs, key, name)
        given_fact(relation, row, schema)
      end

    for {key, {name, _rows}} <- rows, do: given_relation!(declared, inputs, key, name)

    kept =
      Enum.flat_map(statements, fn
        %IR.Input{relation: name} = input ->
          if is_map_key(rows, key(name)), do: [], else: [input]

        # FlowLog takes `mutable` of an input alone.
        %IR.Relation{name: name} = relation ->
          if is_map_key(rows, key(name)), do: [%{relation | mode: nil}], else: [relation]

        other ->
          [other]
      end)

    %{program | statements: kept ++ facts}
  end

  defp given_relation!(declared, inputs, key, name) do
    case declared do
      %{^key => relation} when is_map_key(inputs, key) ->
        relation

      %{^key => _derived} ->
        raise ArgumentError,
              "`#{name}` is no input of the program: rows are given to a relation the " <>
                "program declares and names in an `input`"

      _undeclared ->
        raise ArgumentError, "the program declares no relation `#{name}` to give rows to"
    end
  end

  defp given_fact(%IR.Relation{name: name, fields: fields}, row, schema) do
    if not is_list(row) or length(row) != length(fields) do
      raise ArgumentError,
            "a row of `#{name}` is a list of #{length(fields)} values " <>
              "(#{Enum.map_join(fields, ", ", & &1.name)}), not #{inspect(row)}"
    end

    args =
      for {%IR.Field{name: field, type: type}, value} <- Enum.zip(fields, row) do
        given_value(value, type, schema, "`#{name}.#{field}`")
      end

    %IR.Fact{relation: name, args: args}
  end

  # A value as the constant a fact holds, by the type of its place. It
  # is held to what the checker holds a constant written there to (the
  # width of a number, the members of a closed type, the bound of a
  # list): the program was checked before the rows were known, and
  # nothing reads the facts they become again.
  defp given_value(value, type, schema, place) do
    kind = Schema.kind(schema, type)

    with {:list, name, _element} <- kind,
         true <- is_list(value) and not List.improper?(value),
         max when is_integer(max) <- Schema.max(schema, name),
         true <- length(value) > max do
      raise ArgumentError,
            "#{inspect(value)} is a list of #{length(value)}, and `#{name}`, which #{place} " <>
              "holds, is a list of at most #{max}"
    end

    given_value(kind, value, type, schema, place)
  end

  defp given_value({:scalar, :symbol}, text, type, schema, place) when is_binary(text) do
    case closed_members(schema, type) do
      {closed, members} ->
        if text not in members do
          raise ArgumentError,
                "#{inspect(text)} is no member of the closed type `#{closed}`, which #{place} " <>
                  "holds (it is one of #{Enum.map_join(members, ", ", &inspect/1)})"
        end

      nil ->
        :ok
    end

    %IR.Str{value: text}
  end

  defp given_value({:scalar, :bool}, bool, _type, _schema, _place) when is_boolean(bool),
    do: %IR.Bool{value: bool}

  defp given_value({:scalar, float}, number, _type, _schema, _place)
       when float in [:f32, :f64] and is_float(number),
       do: %IR.Float{text: :erlang.float_to_binary(number, [:short])}

  defp given_value({:scalar, integer}, number, _type, _schema, place)
       when integer not in [:symbol, :bool, :f32, :f64] and is_integer(number) do
    if not Herbrand.Reference.Value.fits?(number, integer) do
      raise ArgumentError,
            "#{number} is outside the width of the type `#{integer}`, which #{place} holds"
    end

    %IR.Int{value: number}
  end

  defp given_value({:union, union, constructors}, term, _type, schema, place)
       when is_tuple(term) and tuple_size(term) > 0 do
    [tag | values] = Tuple.to_list(term)

    case Enum.find(constructors, &(is_atom(tag) and &1.name == Atom.to_string(tag))) do
      %{fields: fields} when length(fields) == length(values) ->
        args =
          for {{field, type}, value} <- Enum.zip(fields, values),
              do: given_value(value, type, schema, place <> "'s `#{field}`")

        %IR.Construct{constructor: Atom.to_string(tag), args: args, type: union}

      _other ->
        no_value!(term, "the type `#{union}`", place)
    end
  end

  defp given_value({:list, _list, _element}, [], _type, _schema, _place), do: %IR.Nil{}

  defp given_value({:list, _list, element}, [head | tail], type, schema, place) do
    %IR.Cons{
      head: given_value(head, element, schema, place),
      tail: given_value(tail, type, schema, place)
    }
  end

  defp given_value({:tuple, fields}, term, _type, schema, place)
       when is_tuple(term) and tuple_size(term) == length(fields) do
    elements =
      for {{field, type}, value} <- Enum.zip(fields, Tuple.to_list(term)),
          do: given_value(value, type, schema, place <> "'s `#{field}`")

    %IR.Tuple{elements: elements}
  end

  defp given_value({:scalar, primitive}, value, _type, _schema, place),
    do: no_value!(value, "the type `#{primitive}`", place)

  defp given_value({kind, name, _of}, value, _type, _schema, place) when kind in [:union, :list],
    do: no_value!(value, "the type `#{name}`", place)

  defp given_value(_kind, value, _type, _schema, place), do: no_value!(value, "its type", place)

  # The closed type a column's type is or descends from, with its
  # members, or `nil` for a type that lists none.
  defp closed_members(schema, {lattice, type}) when lattice in [:min, :max, :witness],
    do: closed_members(schema, type)

  defp closed_members(schema, {:named, name}), do: closed_members(schema, name, [])
  defp closed_members(_schema, _unnamed), do: nil

  defp closed_members(%Schema{types: types} = schema, name, seen) do
    key = key(name)

    case types do
      %{^key => %IR.TypeDecl{name: declared, members: [_ | _] = members}} ->
        {declared, members}

      %{^key => %IR.TypeDecl{type: {:named, parent}}} ->
        if key in seen, do: nil, else: closed_members(schema, parent, [key | seen])

      _open_or_undeclared ->
        nil
    end
  end

  defp no_value!(value, type, place) do
    raise ArgumentError, "#{inspect(value)} is no value of #{type}, which #{place} holds"
  end
end
