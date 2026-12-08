defmodule Argus.Kinds.AdmittedChildrenTest do
  @moduledoc """
  A request's start under a supervisor with no `max_children` is not
  reported where every path from the request passes an admission
  control argus reads, and is reported, in words that claim no more
  than was established, where some path passes none or the control is
  of a kind argus does not evaluate (issue 19).
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.AdmittedChildren, as: Fixture

  @kind "unbounded_children_from_request"

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  test "a limiter every request asks, which answers :ok below its limit", %{found: found} do
    refute_reports(found, Fixture.AdmitsUpstream)
  end

  test "the same start with no limiter asked", %{found: found} do
    assert_reports(found, Fixture.StartsUnasked, {:launch, 1}, @kind)
  end

  test "a limiter one event asks and another does not", %{found: found} do
    assert_reports(found, Fixture.AdmitsOneEvent, {:launch, 1}, @kind)
  end

  test "a limiter asked once admits one pass, not a start for each of many", %{found: found} do
    assert_reports(found, Fixture.AdmitsOnceForMany, {:launch, 1}, @kind)
    refute_reports(found, Fixture.AdmitsEachOfMany)
  end

  test "a count of the supervisor's own children, the start below the limit", %{found: found} do
    refute_reports(found, Fixture.CountsItsChildren)
  end

  test "a check that counts nothing admits nothing", %{found: found} do
    assert_reports(found, Fixture.AsksWhoNotHowMany, {:handle_event, 3}, @kind)
  end

  test "a rate limit is not evaluated, and the finding says what was", %{found: found} do
    finding = assert_reports(found, Fixture.RateLimited, {:handle_event, 3}, @kind)

    assert finding.title == "Request starts children under a supervisor with no child limit"
    # A limit that was not evaluated may bound the starts: not an error.
    assert finding.severity == :warning
    assert finding.detail =~ "sets no max_children"
    assert finding.detail =~ "argus found no admission control of a kind it reads"
    assert finding.detail =~ "A limit of another kind was not evaluated: a rate limiter"
    assert finding.detail =~ "If nothing bounds the starts"
    assert finding.at_label == "starts a child per request, under no supervisor-level limit"

    # What was not shown is not said.
    for text <- [finding.title, finding.detail, finding.at_label | finding.help] do
      refute text =~ "without limit"
      refute text =~ "with no ceiling"
    end
  end
end
