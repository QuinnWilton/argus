defmodule Argus.Kinds.WaitsThroughApplyTest.Rules do
  @moduledoc "Where a continuation's wait on another server is made."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Blocking

  output continue_wait
end

defmodule Argus.Kinds.WaitsThroughApplyTest do
  @moduledoc """
  A continuation's wait on another server is known whether it calls
  its way there or applies a function by name: the first has the call
  as its site, the second none.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.WaitsThroughApply, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  # Whom `module`'s continuation waits on, and where.
  defp waits(rows, module) do
    for [mod, to, site] <- Map.fetch!(rows, "continue_wait"),
        mod == inspect(module),
        do: {to, site}
  end

  test "a call to a helper that reaches the peer is the wait's site", %{rows: rows} do
    assert [{peer, {:at, site}}] = waits(rows, Fixture.CallsHelper)
    assert peer == inspect(Fixture.Peer)
    assert String.starts_with?(site, func(Fixture.CallsHelper, :handle_continue, 2) <> "#")
  end

  test "a helper applied by name is the same wait, with no site", %{rows: rows} do
    assert waits(rows, Fixture.AppliesHelper) == [{inspect(Fixture.Peer), {:nowhere}}]
  end

  test "the peer's client function applied by name is too", %{rows: rows} do
    assert waits(rows, Fixture.AppliesClient) == [{inspect(Fixture.Peer), {:nowhere}}]
  end
end
