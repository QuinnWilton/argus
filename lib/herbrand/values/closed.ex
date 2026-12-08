defmodule Herbrand.Values.Closed do
  @moduledoc false

  # The members of a closed type.
  #
  # A closed type's values are its members
  # (`docs/herbrand/semantics.md`, `value.closed`). The checker holds
  # every rule to that, and a rule reads a value of the type only from a
  # column of it, so the one way left for a string that is no member to
  # stand where the type is held is a row an input is given. It is
  # refused where the rows are given: by `Herbrand.Reference.solve/3`
  # and `Herbrand.FlowLog.inputs/2` (`Herbrand.Values.Rows`), and by
  # `Herbrand.Program.given/2`, which writes rows into the program.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.IR
  alias Herbrand.Values.Schema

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
end
