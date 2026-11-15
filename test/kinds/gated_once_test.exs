defmodule Argus.Kinds.GatedOnceTest do
  @moduledoc """
  A subscription made by a closure in a clause that a state gate lets
  through once is not a repeated one; the same clause with no gate, or
  with a gate it does not close, subscribes again at every message and
  is reported.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.GatedOnce, as: Fixture

  @closure {:"-handle_info/2-fun-0-", 1}

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "behind a gate the clause closes", %{found: found} do
    refute_reports(found, Fixture.SubscribesBehindGate)
  end

  test "with no gate", %{found: found} do
    assert_reports(found, Fixture.SubscribesEachTime, @closure, "repeated_subscription")
  end

  test "behind a gate the clause leaves open", %{found: found} do
    assert_reports(found, Fixture.LeavesGateOpen, @closure, "repeated_subscription")
  end
end
