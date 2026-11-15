defmodule Argus.Kinds.TrapInClosureTest do
  @moduledoc """
  A server traps exits when the flag is set in a closure that runs on
  `init/1`'s stack, and does not when the closure is handed to a spawn:
  only the first is reported for having no clause that takes an exit.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.TrapInClosure, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :shutdown)}
  end

  test "a flag set in a closure init/1 runs", %{found: found} do
    assert_reports(
      found,
      Fixture.SetsInClosure,
      {:configure, 1},
      "unhandled_exit_signal/no_exit_clause"
    )
  end

  test "the same closure handed to a spawn", %{found: found} do
    refute_reports(found, Fixture.SetsInSpawn)
  end
end
