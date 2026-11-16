defmodule Argus.Kinds.ReleasedByAnotherTest do
  @moduledoc """
  A lookup that decides a release of a literal name, in a server's one
  process, is reported where another function in view releases the
  same name, and not where it releases another.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ReleasedByAnother, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :races)}
  end

  test "a release of the same name elsewhere is a rival", %{found: found} do
    assert_reports(found, Fixture.Contested, {:handle_call, 3}, "registry_race/unregister")
  end

  test "a release of another name is not", %{found: found} do
    refute_reports(found, Fixture.Uncontested)
  end
end
