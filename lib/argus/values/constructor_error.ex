defmodule Argus.Values.ConstructorError do
  @moduledoc false

  # A producer wrote a value with a constructor its type does not
  # declare: a name the type has no constructor of, or one with another
  # number of fields.
  #
  # A constructor is spelled in the producer's code, so no module being
  # read can cause this: it is the code and the declared type that
  # disagree (a constructor renamed in the schema and not in an
  # extractor, a field added to one and not the other). The pipeline
  # therefore does not record it as an extraction error of each module
  # the producer runs over, where it would be a notice a module and no
  # rows: it lets it out of the run (`Argus.Pipeline`), and this names
  # the relation, the column and the value.
  #
  # What a module's content can make of a column (a term that is no
  # tuple at all, a field of the wrong kind inside a value) stays an
  # `ArgumentError` of `Argus.Values.encode/2`, which the pipeline
  # records as the producer's failure on that module.

  defexception [:type, :value, :declared, :relation, :column, :row]

  # The type and the value that is none of its constructors', the
  # type's constructors as `{name, arity}`, and, once the row the value
  # was written in is known, its relation, its column and the row.
  @type t :: %__MODULE__{
          type: atom(),
          value: tuple(),
          declared: [{atom(), non_neg_integer()}],
          relation: atom() | nil,
          column: atom() | nil,
          row: list() | nil
        }

  @impl true
  def message(%__MODULE__{type: type, value: value, declared: declared} = error) do
    constructors = Enum.map_join(declared, ", ", fn {name, arity} -> "#{name}/#{arity}" end)

    "#{inspect(value, limit: :infinity)} is no value of the type #{type}" <>
      where(error) <>
      ": the type has no constructor #{elem(value, 0)}/#{tuple_size(value) - 1} " <>
      "(it declares #{constructors}). The code that wrote the value and the declared type " <>
      "disagree, whatever module was being read: spell the constructor as the type " <>
      "declares it, or declare it"
  end

  defp where(%__MODULE__{relation: nil}), do: ""

  defp where(%__MODULE__{relation: relation, column: column, row: row}) do
    ", which the column #{column} of the relation #{relation} holds " <>
      "(the row is #{inspect(row, limit: :infinity)})"
  end
end
