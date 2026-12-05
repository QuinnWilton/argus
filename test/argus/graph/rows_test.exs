defmodule Argus.Graph.RowsTest do
  @moduledoc """
  What a caller outside the graph reads a relation as
  (`Argus.Graph.Relations.rows/3`): rows that hold values, never ids,
  the same rows an extraction's facts decode to; and the facts' own
  rows, ids and all, only by the name that says so (`raw_rows/3`).
  """

  use ExUnit.Case, async: true

  alias Argus.Graph.Relations
  alias Argus.Test.Graph
  alias Roux.Runtime

  setup_all do
    paths =
      Map.new(
        [
          Argus.Test.Fixtures.PidFlow.Hub,
          Argus.Test.Fixtures.PidFlow.Listener,
          Argus.Test.Fixtures.Shutdown.Leaks
        ],
        &{&1, &1 |> :code.which() |> List.to_string()}
      )

    %{paths: paths}
  end

  defp given?(relation), do: relation |> Atom.to_string() |> String.ends_with?("__given")

  # A reader's rows with each number an integer: a fact file holds one
  # as its digits, and `Argus.Values.decode/2` leaves it so.
  defp numbered(relation, rows, declared) do
    {:ok, fields} =
      with :error <- Argus.Values.columns(declared, relation),
           :error <- Argus.Schema.columns(relation),
           do: Argus.Staged.columns(relation)

    for row <- rows do
      Enum.zip_with(row, fields, fn
        column, {_name, kind} when kind in [:number, :int64, :label] -> String.to_integer(column)
        column, _field -> column
      end)
    end
  end

  test "every relation's rows are the facts' with each id read back as its value and each " <>
         "number as an integer",
       %{paths: paths} do
    db = Graph.new_db(paths)
    declared = Argus.Values.declared()
    relations = db |> Runtime.query(:program_relations, :test) |> Map.keys() |> Enum.sort()
    raw = Map.new(relations, &{&1, Relations.raw_rows(db, :test, &1)})

    # As a reader of a facts directory reads them (`Argus.Values.decode/2`).
    decoded = Argus.Values.decode(raw, declared)

    valued =
      for relation <- relations, not given?(relation) do
        rows = Relations.rows(db, :test, relation)

        assert rows == numbered(relation, Map.fetch!(decoded, relation), declared),
               "#{relation} differs"

        case Argus.Values.columns(declared, relation) do
          {:ok, _fields} when rows != [] -> relation
          _text_or_empty -> nil
        end
      end

    # Something was read back, a function among it.
    assert :remote_call in valued
    assert Relations.rows(db, :test, :remote_call) != raw.remote_call

    for [_id, caller | _rest] <- Relations.rows(db, :test, :remote_call) do
      assert {:ok, _function} = Argus.InstrId.parse_func(caller)
    end

    Roux.Database.shutdown(db)
  end

  test "a given relation's row is the value and its fields", %{paths: paths} do
    db = Graph.new_db(paths)

    raw = Relations.raw_rows(db, :test, :func_id__mfa__given)
    rows = Relations.rows(db, :test, :func_id__mfa__given)

    assert length(rows) == length(raw)

    for {[function, mod, name, arity], [id, mod, name, arity]} <- Enum.zip(rows, raw) do
      assert id =~ ~r/^\d+$/
      assert function == Argus.Values.function_id({:mfa, mod, name, String.to_integer(arity)})
    end

    Roux.Database.shutdown(db)
  end

  test "a relation that holds no value is its text, and an empty one no rows", %{paths: paths} do
    db = Graph.new_db(paths)

    assert Relations.rows(db, :test, :atom_name) == Relations.raw_rows(db, :test, :atom_name)
    assert Relations.rows(db, :test, :prior_sensitive) == []

    Roux.Database.shutdown(db)
  end
end
