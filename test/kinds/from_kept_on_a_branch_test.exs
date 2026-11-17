defmodule Argus.Kinds.FromKeptOnABranchTest do
  @moduledoc """
  A deferred reply is reported where one branch after the clause's
  first call returns without `from`, though a sibling branch keeps it;
  not where every branch keeps it, or the clause replies itself.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.FromKeptOnABranch, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a branch that drops from beside one that keeps it", %{found: found} do
    assert_reports(found, Fixture.OneBranchDrops, {:handle_call, 3}, "reply_defect/dropped_from")
  end

  test "branches that each keep from, and a reply sent from the saved copy", %{found: found} do
    refute_reports(found, Fixture.BothBranchesKeep)
    refute_reports(found, Fixture.RepliesFromTheStack)
  end
end
