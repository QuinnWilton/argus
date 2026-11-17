defmodule Argus.Kinds.AwaitedBudgetTest do
  @moduledoc """
  A caller's timeout is held against what its callee waits for through
  a task it awaits with no bound, and not through one it awaits with a
  bound of its own.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.AwaitedBudget, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :blocking)}
  end

  test "the callee awaits its task with no bound", %{found: found} do
    assert_reports(found, Fixture.FrontOfUnbounded, {:handle_call, 3}, "call_chain/budget")
  end

  test "the callee awaits its task with a bound of its own", %{found: found} do
    refute_reports(found, Fixture.FrontOfBounded, "call_chain/budget")
  end
end
