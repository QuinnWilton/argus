defmodule Herbrand.Souffle do
  @moduledoc """
  A value as Soufflé prints it: what a port from Soufflé holds a
  program's rows to, beside the rows Soufflé answered
  (`docs/herbrand/porting-from-souffle.md`).

  Herbrand lowers for FlowLog and writes FlowLog's text
  (`Herbrand.FlowLog`). It writes no program for Soufflé and runs none
  on it: this is the one thing here that is Soufflé's, and it is a
  spelling.

  Documented, not promised, as `Herbrand.Values` is.
  """

  alias Herbrand.IR
  alias Herbrand.Values
  alias Herbrand.Values.Schema

  @doc ~S"""
  A value as Soufflé prints it in an output: `$Called(s, $Canonical(f))`
  for a union value, the constructor named in camel case; `nil` for the
  empty list and `[head, tail]` for a cell, a record element's fields
  laid in the cell (`[size, name, tail]`); `[a, b]` for a record; a
  string bare and a number in decimal.
  """
  @spec print(Values.value()) :: String.t()
  def print([]), do: "nil"

  def print([head | tail]) when is_tuple(head) and not is_atom(elem(head, 0)),
    do: "[" <> Enum.map_join(Tuple.to_list(head) ++ [tail], ", ", &print/1) <> "]"

  def print([head | tail]), do: "[" <> print(head) <> ", " <> print(tail) <> "]"
  def print(value) when is_binary(value), do: value
  def print(value) when is_integer(value), do: Integer.to_string(value)
  def print(value) when is_boolean(value), do: Atom.to_string(value)

  def print(value) when is_tuple(value) do
    case Tuple.to_list(value) do
      [tag] when is_atom(tag) and not is_boolean(tag) ->
        "$" <> Macro.camelize(Atom.to_string(tag))

      [tag | fields] when is_atom(tag) and not is_boolean(tag) ->
        "$" <>
          Macro.camelize(Atom.to_string(tag)) <>
          "(" <> Enum.map_join(fields, ", ", &print/1) <> ")"

      fields ->
        "[" <> Enum.map_join(fields, ", ", &print/1) <> "]"
    end
  end

  @doc ~S"""
  A value of `type` as Soufflé prints it, read by the program's own
  declarations. `print/1` reads a value alone, and a value alone does
  not say two things Soufflé's text does:

    * whether a list's cell holds its element's fields or the element.
      A list whose element is a record written in the list's
      declaration, `list(record(size: size, name: symbol))`, is
      Soufflé's `[size: Size, name: symbol, rest: Axes]`, and prints a
      cell as `[size, name, rest]`. A list of a record type that has a
      name, `list(tensor)`, is Soufflé's `[tensor: Tensor, rest:
      Tensors]`, and prints a cell as `[[vectorized, axes], rest]`.
      `print/1` prints both the first way;
    * what Soufflé calls a constructor that a rule module had to name
      otherwise (`:plain_number` for `$Number`, since no constructor
      takes a primitive type's name). `names` gives those, by the
      constructor's name here; any other is its name in camel case.
  """
  @spec print(Values.value(), IR.type(), Schema.t(), %{optional(String.t()) => String.t()}) ::
          String.t()
  def print(value, type, %Schema{} = schema, names \\ %{}) do
    case Schema.kind(schema, type) do
      {:union, _name, constructors} ->
        [tag | fields] = Tuple.to_list(value)
        tag = Atom.to_string(tag)
        %{fields: declared} = Enum.find(constructors, &(Herbrand.Name.key(&1.name) == tag))
        spelled = "$" <> Map.get_lazy(names, tag, fn -> Macro.camelize(tag) end)

        case fields do
          [] -> spelled
          fields -> spelled <> "(" <> fields(fields, declared, schema, names) <> ")"
        end

      {:list, _name, _element} when value == [] ->
        "nil"

      {:list, _name, element} ->
        [head | tail] = value

        cell =
          case element do
            {:tuple, declared} -> fields(Tuple.to_list(head), declared, schema, names)
            named -> print(head, named, schema, names)
          end

        "[" <> cell <> ", " <> print(tail, type, schema, names) <> "]"

      {:tuple, declared} ->
        "[" <> fields(Tuple.to_list(value), declared, schema, names) <> "]"

      {:scalar, _primitive} ->
        print(value)
    end
  end

  defp fields(values, declared, schema, names) do
    values
    |> Enum.zip(declared)
    |> Enum.map_join(", ", fn {value, {_field, type}} -> print(value, type, schema, names) end)
  end
end
