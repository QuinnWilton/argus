defmodule Argus.Kinds.TimerRefKeptTest do
  @moduledoc """
  A loop armed again while it runs is reported by what became of its
  timer's reference: dropped or stored over, and not where it is kept
  under a computed key or cancelled first.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.TimerRefKept, as: Fixture

  @kind "timer_loop_rearmed"

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a reference kept under a computed key is not a dropped one", %{found: found} do
    assert_reports(found, Fixture.DropsRef, {:handle_cast, 2}, @kind)
    refute_reports(found, Fixture.KeepsUnderComputedKey)
  end

  test "a helper whose last expression is the put stores the reference", %{found: found} do
    assert_reports(found, Fixture.HelperPutsLast, {:handle_cast, 2}, @kind)
    refute_reports(found, Fixture.HelperPutsLastCancelled, @kind)
  end

  test "an arming function whose last expression is the put stores it", %{found: found} do
    assert_reports(found, Fixture.PutIsLast, {:handle_cast, 2}, @kind)
    refute_reports(found, Fixture.PutIsLastCancelled, @kind)
  end
end
