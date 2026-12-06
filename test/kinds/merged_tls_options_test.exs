defmodule Argus.Kinds.MergedTlsOptionsTest do
  @moduledoc """
  A `verify_none` merged into a listener's options with
  `Keyword.merge/3` or `Map.merge/3` is the server's, which asks its
  clients for no certificate. Merged into a client's options, or into
  a listener's that name a CA to check clients against, it is
  reported.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.MergedTlsOptions, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :exposure)}
  end

  test "merged into a listener's options", %{found: found} do
    refute_reports(found, Fixture.Server)
  end

  test "merged into a client's", %{found: found} do
    assert_reports(found, Fixture.Client, {:connect, 2}, "disables_verification")
  end

  test "merged into a listener's that name a CA for its clients", %{found: found} do
    assert_reports(found, Fixture.ServerNamingAuthority, {:listen, 1}, "disables_verification")
  end
end
