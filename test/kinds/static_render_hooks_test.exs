defmodule Argus.Kinds.StaticRenderHooksTest do
  @moduledoc """
  A subscription made in an `on_mount/4` hook or in a LiveComponent's
  `mount/1` is reported as made on the static render; the same call
  behind `connected?/1`, or in a function of the same shape that no
  LiveView runs, is not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.StaticRenderHooks, as: Fixture

  @kind "static_render_registration"

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "an on_mount/4 hook", %{found: found} do
    assert_reports(found, Fixture.Hook, {:on_mount, 4}, @kind)
    refute_reports(found, Fixture.ConnectedHook)
    refute_reports(found, Fixture.NotAHook)
  end

  test "a LiveComponent's mount/1", %{found: found} do
    assert_reports(found, Fixture.Component, {:mount, 1}, @kind)
    refute_reports(found, Fixture.NotAComponent)
  end
end
