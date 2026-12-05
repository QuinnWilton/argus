defmodule Argus.Kinds.TlsUpgradeTest do
  @moduledoc """
  A socket upgraded to TLS with `:ssl.connect/2` is a client's connect
  as the longer arities are: one that turns verification off is
  reported though another connection of its module verifies, and one
  that verifies the peer is not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.TlsUpgrade, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :exposure)}
  end

  test "an upgrade with verify_none", %{found: found} do
    assert_reports(found, Fixture.Unverified, {:upgrade, 1}, "disables_verification")
  end

  test "an upgrade that verifies the peer", %{found: found} do
    refute_reports(found, Fixture.Verified)
  end
end
