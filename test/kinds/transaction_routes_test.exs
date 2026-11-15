defmodule Argus.Kinds.TransactionRoutesTest do
  @moduledoc """
  A shared-table write is reported inside a transaction opened on a
  Postgrex connection, and inside the one step of a multi a repo runs;
  not after the connection's transaction is over, and not where the
  function builds two steps and nothing says which the write is in.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.TransactionRoutes, as: Fixture

  @kind "effect_in_context/ets"

  setup_all do
    %{found: found(nested(Fixture), :effects)}
  end

  test "Postgrex's own transaction", %{found: found} do
    assert_reports(found, Fixture.OnAConnection, {:save, 2}, @kind)
    refute_reports(found, Fixture.AfterTheConnection)
  end

  test "a multi's one step", %{found: found} do
    assert_reports(found, Fixture.ThroughAMulti, {:save, 1}, @kind)
  end

  test "two steps, neither handed to the transaction", %{found: found} do
    refute_reports(found, Fixture.ThroughTwoSteps)
  end
end
