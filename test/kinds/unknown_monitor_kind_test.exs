defmodule Argus.Kinds.UnknownMonitorKindTest do
  @moduledoc """
  A monitor of a kind the code does not show is read as a process's:
  its `:DOWN` is taken by a clause for a process's, not by one for a
  port's.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.UnknownMonitorKind, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a clause for a process's :DOWN takes it", %{found: found} do
    refute_reports(found, Fixture.TakesProcessDowns, "unhandled_info")
  end

  test "a clause for a port's :DOWN does not", %{found: found} do
    assert_reports(found, Fixture.TakesPortDowns, {:handle_call, 3}, "unhandled_info/sent/crash")
  end
end
