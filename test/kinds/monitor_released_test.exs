defmodule Argus.Kinds.MonitorReleasedTest do
  @moduledoc """
  A server that stops a process it monitors is reported where nothing
  near the stop releases the monitor, and not where the release is in
  the caller of the function that stops, in a function it calls, or in
  another function its caller calls.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.MonitorReleased, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :shutdown)}
  end

  test "a stop in a helper, the monitor kept", %{found: found} do
    assert_reports(found, Fixture.KeepsMonitor, {:stop, 1}, "kills_monitored_child")
  end

  test "the helper's caller releases the monitor", %{found: found} do
    refute_reports(found, Fixture.CallerReleases)
  end

  test "the stopping function calls one that releases the monitor", %{found: found} do
    refute_reports(found, Fixture.CalleeReleases)
  end

  test "the clause calls one helper that stops and another that releases", %{found: found} do
    refute_reports(found, Fixture.SiblingReleases)
  end
end
