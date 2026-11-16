defmodule Argus.Kinds.CachedSiblingPidTest do
  @moduledoc """
  A sibling's pid looked up at boot and called from a handler is
  reported under `one_for_one`, where the sibling is a library's process
  whose name nothing in view registers.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.CachedSiblingPid, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :coupling)}
  end

  test "the pid kept from boot is reported", %{found: found} do
    assert_reports(found, Fixture.Kept.Client, {:init, 1}, "sibling_dependency/cached_pid")
  end

  test "not where the supervisor restarts the two together", %{found: found} do
    refute_reports(found, Fixture.Together.Client)
  end

  test "not where the name is kept and not the pid", %{found: found} do
    refute_reports(found, Fixture.Named.Client)
  end
end
