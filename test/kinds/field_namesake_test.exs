defmodule Argus.Kinds.FieldNamesakeTest.Rules do
  @moduledoc "The table each ETS operation touches, as the races compare tables."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Races

  output race_table
end

defmodule Argus.Kinds.FieldNamesakeTest do
  @moduledoc """
  A table known only by the field it is read from is the table a
  per-element site keeps under that field where its module makes the
  site's tables, or reads one from that field. A module that only has
  a field of the same name is not given another module's table, and a
  claim on its field is not reported as a claim on that table.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.FieldNamesake, as: Fixture

  @kind "ets_check_then_act/write"

  setup_all do
    modules = nested(Fixture)
    %{found: found(modules, :races), rows: rows(modules, __MODULE__.Rules)}
  end

  # The fields of the per-element site's tables the operations of
  # `module`'s `claim/2` touch.
  defp slices(rows, module) do
    claim = func(module, :claim, 2) <> "#"

    Enum.uniq(
      for [op, {:slice, _site, field}] <- rows_of(rows, "race_table", module),
          String.starts_with?(op, claim),
          do: field
    )
  end

  test "in the module that makes the tables, the field is its table, not the sibling",
       %{rows: rows} do
    assert slices(rows, Fixture.Keeps) == [":claims"]
  end

  test "the claim there is reported", %{found: found} do
    assert_reports(found, Fixture.Keeps, {:claim, 2}, @kind)
  end

  test "in a module that reads the kept table from the field, the same", %{
    rows: rows,
    found: found
  } do
    assert slices(rows, Fixture.Front) == [":claims"]
    assert_reports(found, Fixture.Front, {:claim, 2}, @kind)
  end

  test "a module with a field of the same name is given no table of another's", %{rows: rows} do
    assert slices(rows, Fixture.Namesake) == []
  end

  test "and its claim on a table nothing in view makes is not reported", %{found: found} do
    refute_reports(found, Fixture.Namesake)
  end
end
