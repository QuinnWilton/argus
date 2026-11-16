defmodule Argus.Kinds.TaskHandleGoesTest do
  @moduledoc """
  A linked task nothing awaits is reported where every use of its
  handle is in view, and not where the handle goes somewhere value
  flow does not follow.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.TaskHandleGoes, as: Fixture

  @kind "task_result_defect/never_awaited"

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "handed to a helper that drops it; not to a function the program does not define",
       %{found: found} do
    assert_reports(found, Fixture.HandedToOwnHelper, {:run, 1}, @kind)
    refute_reports(found, Fixture.HandedOutOfTheProgram, @kind)
  end

  test "read back by its key and dropped; not read by a key the code does not show",
       %{found: found} do
    assert_reports(found, Fixture.ReadByItsKey, {:build, 1}, @kind)
    refute_reports(found, Fixture.ReadByAnyKey, @kind)
  end

  test "kept in a server's state; not answered in its reply", %{found: found} do
    assert_reports(found, Fixture.KeptInState, {:handle_call, 3}, @kind)
    refute_reports(found, Fixture.AnsweredInReply, @kind)
  end
end
