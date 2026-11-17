defmodule Argus.Kinds.RpcAnswerShapeTest do
  @moduledoc """
  An rpc's answer matched by shape is reported where the call can
  answer `{:badrpc, _}` and the match has no clause for it, and not
  where a multicall's pair is taken apart.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.RpcAnswerShape, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :failure)}
  end

  test "a call's answer matched with no clause for a failure", %{found: found} do
    assert_reports(found, Fixture.MatchesACall, {:ping, 1}, "unhandled_failure/rpc_case")
  end

  test "a multicall's pair taken apart", %{found: found} do
    refute_reports(found, Fixture.TakesAMulticallApart)
  end
end
