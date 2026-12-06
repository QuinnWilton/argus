defmodule Argus.Test.Fixtures.Kinds.TcpConnectForms do
  @moduledoc """
  The two forms of `:gen_tcp.connect/3`, which its arguments tell apart:
  `connect(address, port, options)`, which waits for ever, and
  `connect(socket_address, options, timeout)`, whose options are its
  second argument and whose wait is its third. A call no argument tells
  the form of is the first.
  """

  defmodule BoundedByAddress do
    @moduledoc "Quiet: a socket address, the options, and a timeout that bounds the connect."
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
      case :gen_tcp.connect(address, [:binary, active: false], 5_000) do
        {:ok, socket} -> socket
        {:error, _reason} -> nil
      end
    end
  end

  defmodule ForeverByAddress do
    @moduledoc "Reported: the same form with `:infinity` for its timeout."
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
      case :gen_tcp.connect(address, [:binary, active: false], :infinity) do
        {:ok, socket} -> socket
        {:error, _reason} -> nil
      end
    end
  end

  defmodule ForeverByHost do
    @moduledoc "Reported: no argument tells the form, so it is a host, a port and the options."
    use GenServer

    def start_link(target), do: GenServer.start_link(__MODULE__, target)

    @impl true
    def init(target), do: {:ok, %{target: target, socket: nil}}

    @impl true
    def handle_call(:reconnect, _from, state) do
      socket = connect(state.target)
      {:reply, :ok, %{state | socket: socket}}
    end

    defp connect(%{host: host, port: port, options: options}) do
      case :gen_tcp.connect(host, port, options) do
        {:ok, socket} -> socket
        {:error, _reason} -> nil
      end
    end
  end

  defmodule ActiveByAddress do
    @moduledoc "Reported: the options, second, make the socket active, and no clause takes its close."
    use GenServer

    def start_link(address), do: GenServer.start_link(__MODULE__, address)

    @impl true
    def init(address),
      do: {:ok, %{address: address, socket: nil, buffer: ""}, {:continue, :connect}}

    @impl true
    def handle_continue(:connect, state) do
      {:ok, socket} = :gen_tcp.connect(state.address, [:binary, active: true], 5_000)
      {:noreply, %{state | socket: socket}}
    end

    @impl true
    def handle_info({:tcp, _socket, data}, state),
      do: {:noreply, %{state | buffer: state.buffer <> data}}
  end

  defmodule PassiveByAddress do
    @moduledoc "Quiet: the same connect, passive."
    use GenServer

    def start_link(address), do: GenServer.start_link(__MODULE__, address)

    @impl true
    def init(address),
      do: {:ok, %{address: address, socket: nil, buffer: ""}, {:continue, :connect}}

    @impl true
    def handle_continue(:connect, state) do
      {:ok, socket} = :gen_tcp.connect(state.address, [:binary, active: false], 5_000)
      {:noreply, %{state | socket: socket}}
    end

    @impl true
    def handle_info({:tcp, _socket, data}, state),
      do: {:noreply, %{state | buffer: state.buffer <> data}}
  end
end
