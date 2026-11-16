defmodule Argus.Kinds.StatemTargetsTest do
  @moduledoc """
  A state no transition enters is reported only where every target a
  helper is handed is a state's name. A target that is not known lets
  any state be entered, and so does a transition built where callers
  out of view may reach it.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.StatemTargets, as: Fixture

  @kind "unreachable_state"

  setup_all do
    %{found: found(nested(Fixture), :state_machine)}
  end

  test "a state no call names is reported where each call names a state", %{found: found} do
    assert_reports(found, Fixture.Known, {:orphan, 3}, @kind)
  end

  test "not where a call hands the helper an atom that names no state", %{found: found} do
    refute_reports(found, Fixture.NamesNoState, @kind)
  end

  test "not where a call hands the helper a term that is no atom", %{found: found} do
    refute_reports(found, Fixture.HandsATerm, @kind)
  end

  test "not where a call hands the helper the event", %{found: found} do
    refute_reports(found, Fixture.EventNamesTarget, @kind)
  end

  test "not where another helper reads its target from the data", %{found: found} do
    refute_reports(found, Fixture.HelperReadsData, @kind)
  end

  test "not where a function nothing in view calls enters the state", %{found: found} do
    refute_reports(found, Fixture.EnteredFromOutside, @kind)
  end
end
