defmodule Argus.Kinds.CancelTwoDownTest do
  @moduledoc """
  A request that arms a kept periodic timer again is no second loop
  where it cancels the kept one first, in a helper under the helper it
  calls, and is one where that helper reaches the cancel on one branch
  alone.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.CancelTwoDown, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a cancel two helpers under the callback is the callback's", %{found: found} do
    refute_reports(found, Fixture.CancelsTwoDown)
  end

  test "a cancel the helper in between reaches on one branch is not", %{found: found} do
    assert_reports(found, Fixture.CancelsOnABranch, {:handle_cast, 2}, "timer_loop_rearmed")
  end
end
