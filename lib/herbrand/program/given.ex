defmodule Herbrand.Program.Given do
  @moduledoc false

  # Rows a host gives a program's inputs, written into the program as
  # facts (`Herbrand.Program.given/2`).
  #
  # What is a row of an input is said in one place
  # (`Herbrand.Values.Rows`), which `Herbrand.Reference.solve/3` and
  # `Herbrand.FlowLog.inputs/2` read the rows of a solve through: the
  # rows given here are held to it too, and refused in its words. A row
  # that is one is then the constants a fact holds, each read by the
  # type of the column it stands in.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.IR
  alias Herbrand.Reference.Value
  alias Herbrand.Values.Rows
  alias Herbrand.Values.Schema

  @type rows :: %{optional(atom() | String.t()) => [[term()]]}

  @doc false
  @spec given(IR.Program.t(), rows()) ::
          {:ok, IR.Program.t()} | {:error, {:bad_input, String.t()}}
  def given(%IR.Program{statements: statements} = program, rows) when is_map(rows) do
    schema = Schema.new(program)

    with {:ok, named} <- named(rows),
         {:ok, relations} <- relations(named, statements),
         :ok <- rows(named, relations, schema),
         :ok <- written(named, relations, schema) do
      facts =
        for {key, {_name, rows}} <- Enum.sort(named),
            %IR.Relation{name: name, fields: fields} = Map.fetch!(relations, key),
            row <- rows do
          args =
            for {%IR.Field{type: type}, value} <- Enum.zip(fields, row),
                do: constant(value, type, schema)

          %IR.Fact{relation: name, args: args}
        end

      kept =
        Enum.flat_map(statements, fn
          %IR.Input{relation: name} = input ->
            if is_map_key(named, key(name)), do: [], else: [input]

          # FlowLog takes `mutable` of an input alone.
          %IR.Relation{name: name} = relation ->
            if is_map_key(named, key(name)), do: [%{relation | mode: nil}], else: [relation]

          other ->
            [other]
        end)

      {:ok, %{program | statements: kept ++ facts}}
    else
      {:error, message} -> {:error, {:bad_input, message}}
    end
  end

  # The rows by the key of the relation they are given to, each with
  # the name it was given under. Names are matched without regard to
  # case, so two that differ only by it are one relation given twice.
  defp named(rows) do
    Enum.reduce_while(rows, {:ok, %{}}, fn {name, rows}, {:ok, named} ->
      name = to_string(name)
      key = key(name)

      case named do
        %{^key => {other, _rows}} ->
          {:halt,
           {:error, "rows are given for `#{other}` and for `#{name}`, which are one relation"}}

        _first ->
          {:cont, {:ok, Map.put(named, key, {name, rows})}}
      end
    end)
  end

  # The relation each name is of: an input the program declares.
  defp relations(named, statements) do
    inputs = for %IR.Input{relation: name} <- statements, into: %{}, do: {key(name), true}

    declared =
      for %IR.Relation{name: name} = relation <- statements, into: %{}, do: {key(name), relation}

    named
    |> Enum.sort()
    |> Enum.reduce_while({:ok, %{}}, fn {key, {name, _rows}}, {:ok, relations} ->
      case declared do
        %{^key => relation} when is_map_key(inputs, key) ->
          {:cont, {:ok, Map.put(relations, key, relation)}}

        %{^key => _derived} ->
          {:halt,
           {:error,
            "rows are given for `#{name}`, which is no input of the program: rows are given " <>
              "to a relation the program declares and names in an `input`"}}

        _undeclared ->
          {:halt,
           {:error,
            "rows are given for `#{name}`, and the program declares no relation of that name"}}
      end
    end)
  end

  # Every row is a row of its input, or the first that is none is said
  # as a solve says it.
  defp rows(named, relations, schema) do
    columns =
      Rows.new(
        schema,
        for({_key, %IR.Relation{name: name, fields: fields}} <- relations, do: {name, fields})
      )

    case Rows.fault(columns, for({key, {_name, rows}} <- named, do: {key, rows})) do
      nil -> :ok
      message -> {:error, message}
    end
  end

  # A row of an input that no fact holds: a list longer than its
  # type's `max:`, which a solve answers `{:bound, type}` for and the
  # checker refuses as a constant, and a float that is no number, which
  # no rule writes. Nothing checks the facts the rows become for the
  # host, so such a row is refused here.
  defp written(named, relations, schema) do
    unwritten =
      for {key, {_name, rows}} <- Enum.sort(named),
          %IR.Relation{name: name, fields: fields} = Map.fetch!(relations, key),
          {row, index} <- Enum.with_index(rows, 1),
          {%IR.Field{name: field, type: type}, value} <- Enum.zip(fields, row),
          why = unwritten(value, type, schema) do
        "#{inspect(value, limit: 12, printable_limit: 120)} is given in `#{name}.#{field}` " <>
          "(row #{index}), and #{why}"
      end

    case unwritten do
      [] -> :ok
      [message | _] -> {:error, message}
    end
  end

  # Why a value is none a fact holds, at any depth, or `nil`.
  defp unwritten(value, type, schema) do
    case Schema.kind(schema, type) do
      {:scalar, float} when float in [:f32, :f64] ->
        if not is_float(value) do
          "is written into the program as a fact, which holds a float a rule can write: " <>
            "an infinity and the NaN are given to a solve's inputs"
        end

      {:list, name, element} ->
        max = Schema.max(schema, name)

        if is_integer(max) and length(value) > max do
          "holds a list of #{length(value)}, where `#{name}` is a list of at most #{max}"
        else
          Enum.find_value(value, &unwritten(&1, element, schema))
        end

      {:union, _union, constructors} ->
        [tag | parts] = Tuple.to_list(value)
        %{fields: fields} = Enum.find(constructors, &(&1.name == Atom.to_string(tag)))
        parts(parts, fields, schema)

      {:tuple, fields} ->
        parts(Tuple.to_list(value), fields, schema)

      _scalar ->
        nil
    end
  end

  defp parts(values, fields, schema) do
    values
    |> Enum.zip(fields)
    |> Enum.find_value(fn {value, {_field, type}} -> unwritten(value, type, schema) end)
  end

  # A value of its type as the constant a fact holds.
  defp constant(value, type, schema) do
    case Schema.kind(schema, type) do
      {:scalar, :symbol} ->
        %IR.Str{value: value}

      {:scalar, :bool} ->
        %IR.Bool{value: value}

      # As a rule's own literal is spelled: Erlang's short form writes
      # an exponent for a large or a small float, which is no constant
      # of the text an engine reads.
      {:scalar, float} when float in [:f32, :f64] ->
        %IR.Float{text: Value.float_constant(value)}

      {:scalar, _integer_or_id} ->
        %IR.Int{value: value}

      {:union, union, constructors} ->
        [tag | parts] = Tuple.to_list(value)
        %{fields: fields} = Enum.find(constructors, &(&1.name == Atom.to_string(tag)))

        %IR.Construct{
          constructor: Atom.to_string(tag),
          args: constants(parts, fields, schema),
          type: union
        }

      {:list, _list, element} ->
        List.foldr(value, %IR.Nil{}, fn head, tail ->
          %IR.Cons{head: constant(head, element, schema), tail: tail}
        end)

      {:tuple, fields} ->
        %IR.Tuple{elements: constants(Tuple.to_list(value), fields, schema)}
    end
  end

  defp constants(values, fields, schema) do
    for {value, {_field, type}} <- Enum.zip(values, fields), do: constant(value, type, schema)
  end
end
