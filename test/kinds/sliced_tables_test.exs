defmodule Argus.Kinds.SlicedTablesTest.Rules do
  @moduledoc "The table each ETS operation touches, as the races compare tables."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Races

  output race_table
end

defmodule Argus.Kinds.SlicedTablesTest do
  @moduledoc """
  Of the tables one site makes per element, a helper handed a table
  touches the one under the field every caller read it from, and any of
  them once a caller hands it something no field names: a relay that
  callers out of view reach, a table picked where the call is made. A
  function that calls itself is such a site too, and a reader whose
  table is known only by its field touches the table under that field.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.SlicedTables, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  # The fields of the per-element site's tables the one operation in
  # `module`'s function touches.
  defp slices(rows, module, name, arity) do
    function = func(module, name, arity) <> "#"

    Enum.sort(
      for [op, {:slice, _site, field}] <- rows_of(rows, "race_table", module),
          String.starts_with?(op, function),
          do: field
    )
  end

  test "a helper every caller hands one field's table touches that table", %{rows: rows} do
    assert slices(rows, Fixture.ByField, :put, 2) == [":claims"]
  end

  test "a helper a relay with callers out of view also reaches touches either", %{rows: rows} do
    assert slices(rows, Fixture.Relayed, :put, 2) == [":claims", ":owners"]
    assert slices(rows, Fixture.Relayed, :claimed, 2) == [":claims"]
  end

  test "a helper handed a table picked at the call touches either", %{rows: rows} do
    assert slices(rows, Fixture.Picked, :put, 2) == [":claims", ":owners"]
  end

  test "a site in a function that calls itself makes a table for each field", %{rows: rows} do
    assert slices(rows, Fixture.BuiltByRecursion, :run, 1) == [":claims", ":owners"]
  end

  test "a table known only by its field is the table under that field, not its sibling",
       %{rows: rows} do
    assert slices(rows, Fixture.KnownByField, :peek, 2) |> Enum.uniq() == [":claims"]
  end
end
