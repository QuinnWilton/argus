defmodule Argus.Kinds.YieldOnUnknownStartTest do
  @moduledoc """
  A yield expected to report a linked task's crash is reported unless
  the task's body is in view and cannot fail. A start whose body is not
  read is one that can.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.YieldOnUnknownStart, as: Fixture

  @kind "task_result_defect/yield_linked"

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a task that only sends and receives cannot crash its caller", %{found: found} do
    refute_reports(found, Fixture.BodyCannotFail, @kind)
  end

  test "a start whose body is not read may", %{found: found} do
    assert_reports(found, Fixture.BodyNotRead, {:stop, 2}, @kind)
  end

  @tag skip: "spawn_api has no row for Task.Supervisor's starts that take options after an MFA"
  test "a five-argument start's function is read as the four-argument one's is",
       %{found: found} do
    refute_reports(found, Fixture.BodyNotRead, @kind)
  end
end
