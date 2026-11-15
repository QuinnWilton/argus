defmodule Argus.Kinds.UncaughtExitTest do
  @moduledoc """
  A call whose exit its other sites catch is reported where every way in
  passes a try that takes another class, and not where the caller's try
  takes the exit.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.UncaughtExit, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :failure)}
  end

  test "the helper under a caller that rescues is the deviant", %{found: found} do
    kind = "inconsistent_handling/exception_guarded/callers/exit"
    assert_reports(found, Fixture.CallersRescue, {:fetch, 1}, kind)
    assert kinds(found, Fixture.CallersRescue) == [kind]
  end

  test "the helper under a caller that catches the exit is not", %{found: found} do
    refute_reports(found, Fixture.CallersCatch)
  end
end
