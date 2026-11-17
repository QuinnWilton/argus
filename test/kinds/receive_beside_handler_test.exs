defmodule Argus.Kinds.ReceiveBesideHandlerTest do
  @moduledoc """
  A receive in a server's own code answers for a message the handler
  has no clause for only where one of its clauses could take that
  message: its tag, or any tuple. A wait for another message does not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ReceiveBesideHandler, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a wait for another message does not take this one", %{found: found} do
    assert_reports(found, Fixture.WaitsForAnother, {:init, 1}, "unhandled_info/sent/crash")
  end

  test "a wait for the message, or for any tuple, may take it", %{found: found} do
    refute_reports(found, Fixture.WaitsForIt)
    refute_reports(found, Fixture.WaitsForAnyPair)
  end
end
