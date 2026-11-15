defmodule Argus.Kinds.SocketWrappersTest do
  @moduledoc """
  What a server hands a transport module's wrappers decides the socket
  call two wrappers down: options that turn the mode on leave the close
  unhandled and options that keep it off do not; an `:infinity` handed
  for a read's timeout makes `init/1` wait for ever, and a number does
  not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.SocketWrappers, as: Fixture

  setup_all do
    modules = nested(Fixture)
    %{mailbox: found(modules, :mailbox), startup: found(modules, :startup)}
  end

  test "options handed through two wrappers turn the mode on", %{mailbox: found} do
    assert_reports(
      found,
      Fixture.ActivatesThroughWrappers,
      {:handle_info, 2},
      "unhandled_info/socket/crash"
    )
  end

  test "options handed through two wrappers leave it off", %{mailbox: found} do
    refute_reports(found, Fixture.StaysPassiveThroughWrappers)
  end

  test "init/1 hands a read's wrapper :infinity", %{startup: found} do
    assert_reports(found, Fixture.ReadsForEverInInit, {:init, 1}, "unbounded_effect_in_init/recv")
  end

  test "init/1 hands it a number", %{startup: found} do
    refute_reports(found, Fixture.ReadsBoundedInInit, "unbounded_effect_in_init")
  end
end
