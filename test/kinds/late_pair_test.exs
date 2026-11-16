defmodule Argus.Kinds.LatePairTest do
  @moduledoc """
  A message a timed receive waited for, arriving after it gave up, is
  left for the server's own callback. Where the receive waited for a
  pair of any tag, a clause for any pair takes it, in a GenServer's
  `handle_info/2` and in a state machine's state alike.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.LatePair, as: Fixture

  @kind "unhandled_info/late"

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a handle_info/2 clause for any pair takes it", %{found: found} do
    refute_reports(found, Fixture.TakesAnyPair, @kind)
  end

  test "a handle_info/2 with a clause for another message alone does not", %{found: found} do
    assert_reports(found, Fixture.TakesTicksAlone, {:handle_call, 3}, @kind)
  end

  test "a state's :info clause for any pair takes it", %{found: found} do
    refute_reports(found, Fixture.MachineTakesAnyPair, @kind)
  end

  test "a state with an :info clause for another message alone does not", %{found: found} do
    assert_reports(found, Fixture.MachineTakesTicksAlone, {:idle, 3}, @kind)
  end
end
