defmodule Argus.Kinds.KeptByHelperTest do
  @moduledoc """
  Children under `:one_for_one` are reported as coupled when one joins
  the other once and the keeper's clause for the request calls a helper
  that monitors the joiner; not when the helper only answers.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.KeptByHelper, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :coupling)}
  end

  test "the clause's helper keeps a monitor", %{found: found} do
    assert_reports(found, Fixture.Sup, {:init, 1}, "sibling_dependency/restart_isolation")
  end

  test "the clause's helper keeps nothing", %{found: found} do
    refute_reports(found, Fixture.ReadingSup)
  end
end
