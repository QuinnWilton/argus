defmodule Argus.Kinds.CompiledMapCallsTest do
  @moduledoc """
  A call on a map that the compiler writes as an instruction or a BIF
  is read as the call: an option put into a map, a timer fetched from
  the state, a cookie fetched from the conn.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.CompiledMapCalls, as: Fixture

  test "an option put into a map is read where it turns verification off" do
    found = found(nested(Fixture), :exposure)

    assert_reports(found, Fixture.PutsNoVerification, {:opts, 2}, "disables_verification")
    refute_reports(found, Fixture.PutsVerification)
  end

  test "a timer fetched from the state and cancelled is the loop's" do
    found = found(nested(Fixture), :mailbox)

    assert_reports(found, Fixture.ResetStoresOver, {:handle_cast, 2}, "timer_loop_rearmed")
    refute_reports(found, Fixture.ResetCancelsFetched, "timer_loop_rearmed")
  end

  test "a verified cookie fetched from the conn is not the request's bytes" do
    found = found(nested(Fixture), :unsafe_input)
    fed = "sink_reachable/deserialization/fed"

    assert_reports(found, Fixture.FetchedCookies, {:unsigned, 2}, fed <> "/controller")
    assert of_kind(found, Fixture.FetchedCookies, {:signed, 2}, fed <> "/controller") == []
  end
end
