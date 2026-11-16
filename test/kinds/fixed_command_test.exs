defmodule Argus.Kinds.FixedCommandTest do
  @moduledoc """
  A subprocess on a request's path is not reported where the request
  and nothing else chooses what runs: a configured program is fixed,
  the answer of a configured function is not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.FixedCommand, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  test "a configured program is fixed", %{found: found} do
    refute_reports(found, Fixture.Configured)
  end

  test "a program a configured function answers is not", %{found: found} do
    assert_reports(
      found,
      Fixture.Answered,
      {:version, 0},
      "sink_reachable/command/adjacent/live_view"
    )
  end
end
