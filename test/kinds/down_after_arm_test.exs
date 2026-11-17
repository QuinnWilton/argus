defmodule Argus.Kinds.DownAfterArmTest do
  @moduledoc """
  A `:DOWN` clause laid out after another arm of the handler's select
  is read as the handler's: the manager that starts a supervised child
  again from it is reported, and the one that does so on another
  message is not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.DownAfterArm, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :coupling)}
  end

  test "the clause after a wider tuple's clause", %{found: found} do
    assert_reports(found, Fixture.WiderClauseFirst, {:connect, 1}, "dual_restart_authority")
    refute_reports(found, Fixture.RetryAfterWiderClause)
  end

  test "a state machine's info arm after its cast arm", %{found: found} do
    assert_reports(found, Fixture.InfoArmAfterCast, {:connect, 1}, "dual_restart_authority")
  end
end
