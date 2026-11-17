defmodule Argus.Kinds.RetryAfterConnectTest do
  @moduledoc """
  A connect in `init/1` is reported where nothing the module defers
  connects again, and not where a timer's handler does.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.RetryAfterConnect, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :startup)}
  end

  test "a timer that never connects is no retry", %{found: found} do
    assert_reports(
      found,
      Fixture.TimerOnlyReports,
      {:init, 1},
      "unbounded_effect_in_init/connect"
    )
  end

  test "a timer whose handler connects again is one", %{found: found} do
    refute_reports(found, Fixture.TimerReconnects)
  end
end
