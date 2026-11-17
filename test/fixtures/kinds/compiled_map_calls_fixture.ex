defmodule Argus.Test.Fixtures.Kinds.CompiledMapCalls do
  @moduledoc """
  Calls on a map that a compiler writes as something other than a
  call, each in a function whose verdict turns on the call being read:
  `Map.put/3` (a call under OTP 29, a map update under OTP 28) and
  `Map.fetch!/2` (the `map_get` BIF under both).

  Each pair is reported alike whichever toolchain compiled it, which
  the suite holds by running under both.
  """

  defmodule PutsNoVerification do
    @moduledoc "Reported: the option put into the map turns verification off."

    def opts(base, %{tls: true}), do: Map.put(base, :ssl, verify: :verify_none)
    def opts(base, _config), do: base
  end

  defmodule PutsVerification do
    @moduledoc "Quiet: the option put into the map asks for verification."

    def opts(base, %{tls: true}), do: Map.put(base, :ssl, verify: :verify_peer)
    def opts(base, _config), do: base
  end

  defmodule ResetStoresOver do
    @moduledoc "Reported: the reset arms the loop again over the timer the loop keeps."

    use GenServer

    def init(_arg), do: {:ok, %{timer: Process.send_after(self(), :tick, 1000)}}

    def handle_info(:tick, state),
      do: {:noreply, %{state | timer: Process.send_after(self(), :tick, 1000)}}

    def handle_cast(:reset, state),
      do: {:noreply, %{state | timer: Process.send_after(self(), :tick, 1000)}}
  end

  defmodule ResetCancelsFetched do
    @moduledoc "Not that: the reset cancels the timer it fetches from the state first."

    use GenServer

    def init(_arg), do: {:ok, %{timer: Process.send_after(self(), :tick, 1000)}}

    def handle_info(:tick, state),
      do: {:noreply, %{state | timer: Process.send_after(self(), :tick, 1000)}}

    def handle_cast(:reset, state) do
      Process.cancel_timer(Map.fetch!(state, :timer))
      {:noreply, %{state | timer: Process.send_after(self(), :tick, 1000)}}
    end
  end

  defmodule FetchedCookies do
    @moduledoc """
    A controller that verifies its signed session cookie and decodes a
    cookie it fetches from the conn: the one the client could have
    written is reported as fed by the request, the verified one is not.
    """

    @behaviour Plug
    @compile {:no_warn_undefined, Plug.Conn}

    def init(opts), do: opts
    def call(conn, opts), do: phoenix_controller_pipeline(conn, opts)
    def phoenix_controller_pipeline(conn, opts), do: action(conn, opts)

    def action(%{private: %{phoenix_action: name}} = conn, _opts),
      do: apply(__MODULE__, name, [conn, conn.params])

    def unsigned(conn, _params) do
      conn = Plug.Conn.fetch_cookies(conn, signed: ["session"])
      :erlang.binary_to_term(Map.fetch!(conn.cookies, "prefs"))
    end

    def signed(conn, _params) do
      conn = Plug.Conn.fetch_cookies(conn, signed: ["session"])
      :erlang.binary_to_term(Map.fetch!(conn.cookies, "session"))
    end
  end
end
