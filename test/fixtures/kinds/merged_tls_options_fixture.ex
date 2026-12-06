defmodule Argus.Test.Fixtures.Kinds.MergedTlsOptions do
  @moduledoc """
  TLS options built by a merge that takes a fun to settle a key both
  sides hold (`Keyword.merge/3`, `Map.merge/3`): a `verify_none` merged
  in and handed to a server's start is the server's, which asks its
  clients for no certificate, as with the arity that takes no fun.
  """

  defmodule Server do
    @moduledoc "Quiet: the merged options are a listener's, and name nothing to check clients with."
    @compile {:no_warn_undefined, :cowboy}

    def listen(port, options) do
      :ssl.listen(
        port,
        Keyword.merge(options, [verify: :verify_none], fn _key, _ours, theirs -> theirs end)
      )
    end

    def start(ref, transport) do
      :cowboy.start_tls(
        ref,
        Map.merge(transport, %{socket_opts: [verify: :verify_none]}, fn _key, _ours, theirs ->
          theirs
        end),
        %{}
      )
    end
  end

  defmodule Client do
    @moduledoc "Reported: the same merge, handed to a client's connect."

    def connect(host, options) do
      :ssl.connect(
        host,
        443,
        Keyword.merge(options, [verify: :verify_none], fn _key, _ours, theirs -> theirs end)
      )
    end
  end

  defmodule ServerNamingAuthority do
    @moduledoc "Reported: the listener names a CA to check its clients against, and checks none."

    def listen(port) do
      :ssl.listen(
        port,
        Keyword.merge([cacertfile: "/etc/tls/clients.pem"], [verify: :verify_none], fn _key,
                                                                                       _ours,
                                                                                       theirs ->
          theirs
        end)
      )
    end
  end
end
