defmodule Argus.Kinds.RemotePidFieldTest do
  @moduledoc """
  A local-only probe of a field of a helper's parameter is reported at
  the function that stored a possibly remote pid in the field, two calls
  up, and not where the field holds a process the function spawned.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.RemotePidField, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :failure)}
  end

  test "a field holding what :global names", %{found: found} do
    assert_reports(found, Fixture.GlobalHolder, {:check, 1}, "remote_pid_probe")
  end

  test "a field holding a process spawned here", %{found: found} do
    refute_reports(found, Fixture.LocalHolder, "remote_pid_probe")
  end
end
