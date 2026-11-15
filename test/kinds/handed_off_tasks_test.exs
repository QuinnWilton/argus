defmodule Argus.Kinds.HandedOffTasksTest do
  @moduledoc """
  A LiveView's task under a pool that a supervisor nested in the
  application's own tree names is handed off, and not reported; the
  same task under the pool of a tree no application roots is.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.HandedOffTasks, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :shutdown)}
  end

  test "a pool the application's tree names, one supervisor down", %{found: found} do
    refute_reports(found, Fixture.SavesUnderOwnPool)
  end

  test "a pool of a tree no application roots", %{found: found} do
    assert_reports(
      found,
      Fixture.SavesUnderLibraryPool,
      {:handle_event, 3},
      "foreign_dynamic_children"
    )
  end
end
