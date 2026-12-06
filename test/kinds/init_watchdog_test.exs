defmodule Argus.Kinds.InitWatchdogTest do
  @moduledoc """
  A watchdog `init/1` cancels without a flush is reported where a
  `handle_info/2` clause takes its message, a tuple by its first element
  as an atom by itself; not where only a catch-all would see it, nor
  where `init/1` flushes it.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.InitWatchdog, as: Fixture

  @kind "timer_cancel_without_flush"

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a clause for the tuple's tag takes the leftover", %{found: found} do
    assert_reports(found, Fixture.TupleTaken, {:init, 1}, @kind)
  end

  test "as a clause for an atom message does", %{found: found} do
    assert_reports(found, Fixture.AtomTaken, {:init, 1}, @kind)
  end

  test "a clause for another tuple, beside a catch-all, does not", %{found: found} do
    refute_reports(found, Fixture.TupleDropped, @kind)
  end

  test "nor is a tuple init/1 flushes left behind", %{found: found} do
    refute_reports(found, Fixture.TupleFlushed, @kind)
  end
end
