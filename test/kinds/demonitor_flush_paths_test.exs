defmodule Argus.Kinds.DemonitorFlushPathsTest do
  @moduledoc """
  A demonitor flushes where its options hold `:flush` on every path:
  a `:DOWN` the server has no clause for is reported where one path's
  options do not, and not where every path's do.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.DemonitorFlushPaths, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "options that flush on one of two paths", %{found: found} do
    assert_reports(
      found,
      Fixture.FlushesOnOnePath,
      {:handle_call, 3},
      "unhandled_info/sent/crash"
    )
  end

  test "options that flush on every path", %{found: found} do
    refute_reports(found, Fixture.FlushesOnEveryPath)
  end
end
