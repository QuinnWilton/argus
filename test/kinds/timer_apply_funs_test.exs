defmodule Argus.Kinds.TimerApplyFunsTest do
  @moduledoc """
  A fun a timer runs (`:timer.apply_after/2,3`, `:timer.apply_interval/2,3`,
  `:timer.apply_repeatedly/2,3`) runs in a process of its own: its write
  to a table races with the arming server's read and write, the flag it
  sets is not the server's, and its receive holds up no callback. The
  same fun handed to `:timer.tc/1` runs in the caller.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.TimerApplyFuns, as: Fixture

  setup_all do
    modules = nested(Fixture)

    %{
      races: found(modules, :races),
      shutdown: found(modules, :shutdown),
      blocking: found(modules, :blocking)
    }
  end

  for module <- [
        Fixture.After,
        Fixture.AfterWithArguments,
        Fixture.Interval,
        Fixture.IntervalWithArguments,
        Fixture.Repeatedly,
        Fixture.RepeatedlyWithArguments
      ] do
    test "#{inspect(module)}'s timer writes the row its server read", %{races: found} do
      assert_reports(found, unquote(module), {:handle_call, 3}, "ets_check_then_act/write")
    end
  end

  test "a fun :timer.tc/1 runs writes in the server's own process", %{races: found} do
    refute_reports(found, Fixture.Timed)
  end

  test "a flag a timer's fun sets is not the server's", %{shutdown: found} do
    refute_reports(found, Fixture.TrapsInTimer)
  end

  test "a flag set by a fun run on init/1's stack is", %{shutdown: found} do
    assert_reports(
      found,
      Fixture.TrapsInCaller,
      {:configure, 1},
      "unhandled_exit_signal/no_exit_clause"
    )
  end

  test "a receive in a timer's fun holds up no callback", %{blocking: found} do
    refute_reports(found, Fixture.WaitsInTimer)
  end

  test "the same receive run in the callback does", %{blocking: found} do
    assert_reports(
      found,
      Fixture.WaitsInCaller,
      {:"-handle_cast/2-fun-0-", 0},
      "receive_in_callback/untimed"
    )
  end
end
