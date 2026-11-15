defmodule Argus.Kinds.TableHandedToHelperTest.Rules do
  @moduledoc "The table each ETS operation touches, as the races compare tables."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Races

  output race_table
end

defmodule Argus.Kinds.TableHandedToHelperTest do
  @moduledoc """
  A helper handed a table touches the table its caller read from a
  field: of two tables one site makes, the one under that field. The
  claim it completes should be reported as the inline one is; today it
  is not, and those tests are skipped with the reason.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.TableHandedToHelper, as: Fixture

  @kind "ets_check_then_act/write"

  setup_all do
    modules = nested(Fixture)
    %{found: found(modules, :races), rows: rows(modules, __MODULE__.Rules)}
  end

  # The field of the per-element site's table the helper's insert touches.
  defp helper_slice(rows, module) do
    put = func(module, :put, 2) <> "#"

    for [op, {:slice, _site, field}] <- rows_of(rows, "race_table", module),
        String.starts_with?(op, put),
        do: field
  end

  test "an insert beside its lookup is a claim", %{found: found} do
    assert_reports(found, Fixture.Inline, {:claim, 2}, @kind)
  end

  test "a helper's table is the one under the field its caller read", %{rows: rows} do
    assert helper_slice(rows, Fixture.SameOfTwo) == [":claims"]
    assert helper_slice(rows, Fixture.OtherOfTwo) == [":owners"]
  end

  test "a helper handed the sibling table completes no claim", %{found: found} do
    refute_reports(found, Fixture.OtherOfTwo)
  end

  # The helper's table is its parameter, which its caller's `state.table`
  # renames to a field of the caller's (`CheckThenAct`'s `lift`), and the
  # lookup beside the call names the table itself: the two never meet.
  @tag skip: "a table read from a field and handed to a helper is not the lookup's table"
  test "an insert by a helper handed the lookup's table is the same claim", %{found: found} do
    assert kinds(found, Fixture.ThroughHelper) == [@kind]
  end

  @tag skip: "a table read from a field and handed to a helper is not the lookup's table"
  test "of two tables, an insert by a helper handed the one the lookup read", %{found: found} do
    assert kinds(found, Fixture.SameOfTwo) == [@kind]
  end
end
