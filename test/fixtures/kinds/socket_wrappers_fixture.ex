defmodule Argus.Test.Fixtures.Kinds.SocketWrappers do
  @moduledoc """
  A transport module that wraps the socket calls, and servers that hand
  the wrapper what decides the call: the options of a `setopts`, two
  wrappers down, and the timeout of a TLS `recv`. Distilled from
  Postgrex's protocol (`setopts/3` under `activate/2` and `checkout/1`)
  and KafkaEx's socket module (`recv/3`).
  """

  defmodule Transport do
    @moduledoc "The wrappers: each hands its parameter on to the socket call."
    def configure(socket, options), do: setopts(socket, options)
    def setopts(socket, options), do: :inet.setopts(socket, options)
    def recv(socket, length, timeout), do: :ssl.recv(socket, length, timeout)
  end

  defmodule ActivatesThroughWrappers do
    @moduledoc "Reported: the options two wrappers down turn the mode on, and no clause takes the close."
    use GenServer
    alias Argus.Test.Fixtures.Kinds.SocketWrappers.Transport

    def start_link(host), do: GenServer.start_link(__MODULE__, host)

    @impl true
    def init(host), do: {:ok, host, {:continue, :connect}}

    @impl true
    def handle_continue(:connect, host) do
      {:ok, socket} = :gen_tcp.connect(host, 80, active: false)
      :ok = Transport.configure(socket, active: :once)
      {:noreply, socket}
    end

    @impl true
    def handle_info({:tcp, _socket, _data}, socket), do: {:noreply, socket}
  end

  defmodule StaysPassiveThroughWrappers do
    @moduledoc "Quiet: the same wrappers are handed options that leave the socket passive."
    use GenServer
    alias Argus.Test.Fixtures.Kinds.SocketWrappers.Transport

    def start_link(host), do: GenServer.start_link(__MODULE__, host)

    @impl true
    def init(host), do: {:ok, host, {:continue, :connect}}

    @impl true
    def handle_continue(:connect, host) do
      {:ok, socket} = :gen_tcp.connect(host, 80, active: false)
      :ok = Transport.configure(socket, active: false)
      {:noreply, socket}
    end

    @impl true
    def handle_info({:tcp, _socket, _data}, socket), do: {:noreply, socket}
  end

  defmodule ReadsForEverInInit do
    @moduledoc "Reported: init/1 hands the wrapper `:infinity` for the read's timeout."
    use GenServer
    alias Argus.Test.Fixtures.Kinds.SocketWrappers.Transport

    @impl true
    def init(socket) do
      {:ok, greeting} = Transport.recv(socket, 0, :infinity)
      {:ok, {socket, greeting}}
    end
  end

  defmodule ReadsBoundedInInit do
    @moduledoc "The same read with a timeout spelled."
    use GenServer
    alias Argus.Test.Fixtures.Kinds.SocketWrappers.Transport

    @impl true
    def init(socket) do
      {:ok, greeting} = Transport.recv(socket, 0, 5_000)
      {:ok, {socket, greeting}}
    end
  end
end
