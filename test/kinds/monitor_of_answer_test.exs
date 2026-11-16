defmodule Argus.Kinds.MonitorOfAnswerTest do
  @moduledoc """
  A monitor taken each time a message arrives, its reference thrown
  away, is reported unless every answer the monitored pid may be is a
  start's: followed through the module's wrappers, one payload down
  and no further.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.MonitorOfAnswer, as: Fixture

  @kind "monitor_leak/dropped"

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a wrapper that hands back a start's answer starts its target", %{found: found} do
    refute_reports(found, Fixture.ThroughWrapper, @kind)
  end

  test "a wrapper that hands back what the module computed does not", %{found: found} do
    assert_reports(found, Fixture.WrapperOfLookup, {:handle_cast, 2}, @kind)
  end

  test "nor does a wrapper of that wrapper", %{found: found} do
    assert_reports(found, Fixture.TwoWrappersOfLookup, {:handle_cast, 2}, @kind)
  end

  test "a wrapper that hands back the payload of a start's answer starts its target",
       %{found: found} do
    refute_reports(found, Fixture.WrapperTakesPayload, @kind)
  end

  test "the payload of what such a wrapper hands back is not the started process",
       %{found: found} do
    assert_reports(found, Fixture.PayloadOfPayload, {:handle_cast, 2}, @kind)
  end

  test "nor is what two wrappers hand back, each a payload down", %{found: found} do
    assert_reports(found, Fixture.WrappersTakeTwoPayloads, {:handle_cast, 2}, @kind)
  end
end
