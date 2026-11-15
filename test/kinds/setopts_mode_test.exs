defmodule Argus.Kinds.SetoptsModeTest do
  @moduledoc """
  A server that makes its socket active with `setopts` and has no clause
  for the close is reported; one whose `setopts` leaves `active` out of
  its options is not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.SetoptsMode, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a setopts that turns the mode on leaves the close unhandled", %{found: found} do
    assert_reports(found, Fixture.TurnsActive, {:handle_info, 2}, "unhandled_info/socket/crash")
  end

  test "a setopts that says nothing of the mode does not", %{found: found} do
    refute_reports(found, Fixture.SetsOtherOption)
  end
end
