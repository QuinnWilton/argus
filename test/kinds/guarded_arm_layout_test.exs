defmodule Argus.Kinds.GuardedArmLayoutTest do
  @moduledoc """
  A call a `try` guards is the try's wherever the compiler lays its
  arm out: one in an arm that raises, after the `try_end` in the
  listing, is reported for the stop its handler does not take.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.GuardedArmLayout, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :blocking)}
  end

  test "the call in an arm that raises", %{found: found} do
    assert_reports(found, Fixture.RaisingArm, {:ask, 2}, "partial_noproc_catch")
    refute_reports(found, Fixture.RaisingArmTakesStop)
  end
end
