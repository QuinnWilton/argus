defmodule Argus.Kinds.MonitorWaitTest do
  @moduledoc """
  A wait for a process's end that can return with its monitor still in
  place is reported, and not where the wait releases the monitor on
  its way out.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.MonitorWait, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "the wait times out with the monitor in place", %{found: found} do
    assert_reports(found, Fixture.LeavesMonitor, {:wait, 1}, "monitor_leak/wait")
  end

  test "the wait releases the monitor when it times out", %{found: found} do
    refute_reports(found, Fixture.ReleasesOnTimeout)
  end

  test "the monitor is a helper's, and its caller's wait times out", %{found: found} do
    assert_reports(found, Fixture.LeavesMonitorByHelper, {:watch, 1}, "monitor_leak/wait")
  end

  test "the monitor is a helper's, and its caller releases it", %{found: found} do
    refute_reports(found, Fixture.ReleasesByHelperOnTimeout)
  end
end
