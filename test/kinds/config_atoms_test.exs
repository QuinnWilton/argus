defmodule Argus.Kinds.ConfigAtomsTest do
  @moduledoc """
  An atom made on a request's path is not the request's where its name
  is the application's configuration alone. Anything else in the name
  keeps the path reported: what a configured function answers, an atom
  looked up, a stored row, or a parameter that is not followed back to
  the configuration.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ConfigAtoms, as: Fixture

  @kind "sink_reachable/atom"

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  test "a configured name is not reported, made in place or by a helper", %{found: found} do
    refute_reports(found, Fixture.ConfigAlone)
    refute_reports(found, Fixture.ConfigAloneThroughHelper)
  end

  test "with what a configured function answers it is", %{found: found} do
    assert_reports(found, Fixture.WithAnAnswer, {:mode, 0}, @kind <> "/adjacent/live_view")

    assert_reports(
      found,
      Fixture.AnswerThroughHelper,
      {:named, 1},
      @kind <> "/transitive/live_view"
    )
  end

  test "built on an atom looked up among the existing ones it is", %{found: found} do
    assert_reports(found, Fixture.WithAChosenAtom, {:mode, 0}, @kind <> "/adjacent/live_view")

    assert_reports(
      found,
      Fixture.ChosenAtomThroughHelper,
      {:named, 1},
      @kind <> "/transitive/live_view"
    )
  end

  test "with a stored row it is", %{found: found} do
    assert_reports(found, Fixture.WithAStoredName, {:mode, 0}, @kind <> "/adjacent/live_view")

    assert_reports(
      found,
      Fixture.StoredNameThroughHelper,
      {:named, 1},
      @kind <> "/transitive/live_view"
    )
  end

  test "respelled by a call the parameter is not followed through it is", %{found: found} do
    assert_reports(
      found,
      Fixture.RespelledByHelper,
      {:named, 1},
      @kind <> "/transitive/live_view"
    )

    assert_reports(
      found,
      Fixture.RespelledOnTheWay,
      {:named, 1},
      @kind <> "/transitive/live_view"
    )
  end
end
