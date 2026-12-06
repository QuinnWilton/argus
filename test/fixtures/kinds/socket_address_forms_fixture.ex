defmodule Argus.Test.Fixtures.Kinds.SocketAddressForms do
  @moduledoc """
  Socket calls at the arities their tables' other rows do not name:
  `:gen_tcp.connect/2`, which takes a socket address and the options
  and waits for ever, `:socket.open/1`, and three calls that use a
  socket and leave it open (`:socket.getopt/3`, `:socket.setopt/4`,
  `:inet.send/2`).
  """

  defmodule ReconnectsByAddress do
    @moduledoc "Reported: `handle_call/3` connects to a socket address with no timeout."
    use GenServer

    def start_link(address), do: GenServer.start_link(__MODULE__, address)

    @impl true
    def init(address), do: {:ok, %{address: address, socket: nil}}

    @impl true
    def handle_call(:reconnect, _from, state) do
      socket = connect(state.address)
      {:reply, :ok, %{state | socket: socket}}
    end

    defp connect(address) do
      case :gen_tcp.connect(address, [:binary, active: false]) do
        {:ok, socket} -> socket
        {:error, _reason} -> nil
      end
    end
  end

  defmodule ReconnectsBounded do
    @moduledoc "Quiet: the same reconnect to a host and a port, with a timeout."
    use GenServer

    def start_link(address), do: GenServer.start_link(__MODULE__, address)

    @impl true
    def init(address), do: {:ok, %{address: address, socket: nil}}

    @impl true
    def handle_call(:reconnect, _from, state) do
      socket = connect(state.address)
      {:reply, :ok, %{state | socket: socket}}
    end

    defp connect(%{addr: host, port: port}) do
      case :gen_tcp.connect(host, port, [:binary, active: false], 5_000) do
        {:ok, socket} -> socket
        {:error, _reason} -> nil
      end
    end
  end

  defmodule ActiveByAddress do
    @moduledoc "Reported: connects active to a socket address and takes its data, not its close."
    use GenServer

    def start_link(address), do: GenServer.start_link(__MODULE__, address)

    @impl true
    def init(address),
      do: {:ok, %{address: address, socket: nil, buffer: ""}, {:continue, :connect}}

    @impl true
    def handle_continue(:connect, state) do
      {:ok, socket} = :gen_tcp.connect(state.address, [:binary, active: true])
      {:noreply, %{state | socket: socket}}
    end

    @impl true
    def handle_info({:tcp, _socket, data}, state),
      do: {:noreply, %{state | buffer: state.buffer <> data}}
  end

  defmodule PassiveByAddress do
    @moduledoc "Quiet: the same connect, passive, which sends its owner no message."
    use GenServer

    def start_link(address), do: GenServer.start_link(__MODULE__, address)

    @impl true
    def init(address),
      do: {:ok, %{address: address, socket: nil, buffer: ""}, {:continue, :connect}}

    @impl true
    def handle_continue(:connect, state) do
      {:ok, socket} = :gen_tcp.connect(state.address, [:binary, active: false])
      {:noreply, %{state | socket: socket}}
    end

    @impl true
    def handle_info({:tcp, _socket, data}, state),
      do: {:noreply, %{state | buffer: state.buffer <> data}}
  end

  defmodule Leaks do
    @moduledoc "Reported: each socket is left open where the step after it fails."

    def connected(address) do
      with {:ok, socket} <- :gen_tcp.connect(address, [:binary, active: false]),
           :ok <- :inet.setopts(socket, active: :once) do
        {:ok, socket}
      end
    end

    def opened(descriptor, greeting) do
      with {:ok, socket} <- :socket.open(descriptor),
           :ok <- :socket.send(socket, greeting) do
        {:ok, socket}
      end
    end

    def read_option(domain) do
      with {:ok, socket} <- :socket.open(domain, :stream),
           {:ok, _size} <- :socket.getopt(socket, :socket, :rcvbuf) do
        {:ok, socket}
      end
    end

    def set_option(domain) do
      with {:ok, socket} <- :socket.open(domain, :stream),
           :ok <- :socket.setopt(socket, :socket, :keepalive, true) do
        {:ok, socket}
      end
    end

    def sent(host, port, greeting) do
      with {:ok, socket} <- :gen_tcp.connect(host, port, [:binary, active: false]),
           :ok <- :inet.send(socket, greeting) do
        {:ok, socket}
      end
    end
  end

  defmodule Closes do
    @moduledoc "Quiet: the same steps, each closing its socket where the step fails."

    def connected(address) do
      with {:ok, socket} <- :gen_tcp.connect(address, [:binary, active: false]) do
        case :inet.setopts(socket, active: :once) do
          :ok ->
            {:ok, socket}

          error ->
            :gen_tcp.close(socket)
            error
        end
      end
    end

    def opened(descriptor, greeting) do
      with {:ok, socket} <- :socket.open(descriptor) do
        case :socket.send(socket, greeting) do
          :ok ->
            {:ok, socket}

          error ->
            :socket.close(socket)
            error
        end
      end
    end

    def read_option(domain) do
      with {:ok, socket} <- :socket.open(domain, :stream) do
        case :socket.getopt(socket, :socket, :rcvbuf) do
          {:ok, _size} ->
            {:ok, socket}

          error ->
            :socket.close(socket)
            error
        end
      end
    end

    def set_option(domain) do
      with {:ok, socket} <- :socket.open(domain, :stream) do
        case :socket.setopt(socket, :socket, :keepalive, true) do
          :ok ->
            {:ok, socket}

          error ->
            :socket.close(socket)
            error
        end
      end
    end

    def sent(host, port, greeting) do
      with {:ok, socket} <- :gen_tcp.connect(host, port, [:binary, active: false]) do
        case :inet.send(socket, greeting) do
          :ok ->
            {:ok, socket}

          error ->
            :gen_tcp.close(socket)
            error
        end
      end
    end
  end
end
