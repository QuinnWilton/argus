defmodule Argus.Kinds.LookupCaughtTest do
  @moduledoc """
  An unchecked `Process.whereis/1` is reported unless the handler
  around its answer's first use takes what that use raises for `nil`:
  the exit of a call to no process, and both a `badarg` and an exit
  where the answer leaves the code in view.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.LookupCaught, as: Fixture

  @kind "unchecked_result/whereis"

  setup_all do
    %{found: found(nested(Fixture), :failure)}
  end

  test "a call under a catch of exits is not, under a rescue of the error is", %{found: found} do
    refute_reports(found, Fixture.CallCatchingExit, @kind)
    assert_reports(found, Fixture.CallRescuingError, {:ask, 0}, @kind)
  end

  test "an answer handed back under both is not, under the exit alone is", %{found: found} do
    refute_reports(found, Fixture.ReturnedCatchingBoth, @kind)
    assert_reports(found, Fixture.ReturnedCatchingExit, {:find, 0}, @kind)
  end
end
