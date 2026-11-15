defmodule Argus.Kinds.TaskReportsBackTest do
  @moduledoc """
  A message a task's helper sends to the pid its closure captured is the
  server's when the captured pid is `self()`: the server is reported for
  having no clause for it. The same helper handed a pid a cast named is
  not known to send to the server.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.TaskReportsBack, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "the closure captured the server's own pid", %{found: found} do
    assert_reports(found, Fixture.SendsToOwner, {:report, 2}, "unhandled_info/sent/crash")
  end

  test "the closure captured a pid the request named", %{found: found} do
    refute_reports(found, Fixture.SendsToCaller)
  end
end
