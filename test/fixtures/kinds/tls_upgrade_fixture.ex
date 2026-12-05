defmodule Argus.Test.Fixtures.Kinds.TlsUpgrade do
  @moduledoc """
  A connected socket upgraded to TLS with `:ssl.connect/2`, whose second
  argument is the options: the arity with neither a host nor a timeout.
  """

  defmodule Unverified do
    @moduledoc """
    Reported: the upgrade turns verification off, whatever another
    connection of the module verifies.
    """

    def upgrade(socket), do: :ssl.connect(socket, verify: :verify_none)

    def connect(host),
      do: :ssl.connect(host, 443, verify: :verify_peer, cacerts: :public_key.cacerts_get())
  end

  defmodule Verified do
    @moduledoc "Quiet: the same upgrade, verifying the peer."

    def upgrade(socket),
      do: :ssl.connect(socket, verify: :verify_peer, cacerts: :public_key.cacerts_get())
  end
end
