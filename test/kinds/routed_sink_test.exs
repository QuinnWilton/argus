defmodule Argus.Kinds.RoutedSinkTest do
  @moduledoc """
  A sink a controller action holds itself is reported with the route
  to the controller, whatever kind of sink it is, and with none where
  the router names no path to it.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.RoutedSink, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  test "an atom made in the routed action itself", %{found: found} do
    finding =
      assert_reports(
        found,
        Fixture.AtomInAction,
        {:create, 2},
        "sink_reachable/atom/fed/controller"
      )

    assert_frame_in(finding, Fixture.AtomInAction)
  end

  test "the route named is the action's, not every route to the controller", %{found: found} do
    finding =
      assert_reports(
        found,
        Fixture.AtomInOneAction,
        {:index, 2},
        "sink_reachable/atom/fed/controller"
      )

    assert [_one_route] = finding.related
  end

  test "code evaluated in the routed action itself", %{found: found} do
    finding =
      assert_reports(
        found,
        Fixture.CodeInAction,
        {:create, 2},
        "sink_reachable/code/fed/controller"
      )

    assert_frame_in(finding, Fixture.CodeInAction)
  end

  test "the same action behind no route has no route to name", %{found: found} do
    finding =
      assert_reports(
        found,
        Fixture.AtomBehindNoRoute,
        {:create, 2},
        "sink_reachable/atom/fed/controller"
      )

    assert finding.related == []
  end

  test "a plug the controller runs before every action is behind every route to it",
       %{found: found} do
    assert [finding] =
             Enum.filter(found, fn %{mfa: {module, _name, _arity}, kind: kind} ->
               module == Fixture.AtomInControllerPlug and
                 String.starts_with?(kind, "sink_reachable/atom")
             end)

    assert [_index_route, _show_route] = finding.related
  end
end
