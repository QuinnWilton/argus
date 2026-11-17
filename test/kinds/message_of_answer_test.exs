defmodule Argus.Kinds.MessageOfAnswerTest do
  @moduledoc """
  A message a server sends itself and has no clause for is reported
  where the message is spelled, and not where it is an element of
  another call's answer, which is a message nobody here can read.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.MessageOfAnswer, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a timer's message", %{found: found} do
    assert_reports(found, Fixture.TimerOfLiteral, {:init, 1}, "unhandled_info/sent/crash")
    refute_reports(found, Fixture.TimerOfAnswer)
  end

  test "a sent message", %{found: found} do
    assert_reports(found, Fixture.SendOfLiteral, {:init, 1}, "unhandled_info/sent/crash")
    refute_reports(found, Fixture.SendOfAnswer)
  end
end
