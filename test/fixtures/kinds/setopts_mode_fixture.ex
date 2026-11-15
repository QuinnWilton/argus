defmodule Argus.Test.Fixtures.Kinds.SetoptsMode do
  @moduledoc """
  A socket a server makes active sends its close to the server's mailbox.
  A `setopts` that says nothing of `active` leaves a passive socket
  passive; one that turns the mode on does not. Distilled from Postgrex,
  Redix, Supavisor and ztlp, whose `:inet.setopts/2` calls set other
  options alone.
  """

  defmodule SetsOtherOption do
    @moduledoc "Quiet: connected passive, and the setopts says nothing of the mode."
    use GenServer

    def start_link(port), do: GenServer.start_link(__MODULE__, port)

    @impl true
    def init(port), do: {:ok, %{port: port, socket: nil}, {:continue, :connect}}

    @impl true
    def handle_continue(:connect, state) do
      {:ok, socket} = :gen_tcp.connect(~c"localhost", state.port, [:binary, active: false])
      :ok = :inet.setopts(socket, nodelay: true)
      {:noreply, %{state | socket: socket}}
    end

    @impl true
    def handle_info({:tcp, _socket, _data}, state), do: {:noreply, state}
  end

  defmodule TurnsActive do
    @moduledoc "Reported: the same server, the setopts making the socket active."
    use GenServer

    def start_link(port), do: GenServer.start_link(__MODULE__, port)

    @impl true
    def init(port), do: {:ok, %{port: port, socket: nil}, {:continue, :connect}}

    @impl true
    def handle_continue(:connect, state) do
      {:ok, socket} = :gen_tcp.connect(~c"localhost", state.port, [:binary, active: false])
      :ok = :inet.setopts(socket, active: true)
      {:noreply, %{state | socket: socket}}
    end

    @impl true
    def handle_info({:tcp, _socket, _data}, state), do: {:noreply, state}
  end
end
