defmodule Argus.Test.Fixtures.Kinds.NameOfReceivedPid do
  @moduledoc """
  A name a server's module registers for a pid, and a call made to
  that name elsewhere. Where the pid's origin is one value flow reads
  (a message its callback is handed), the name is that pid's. Where it
  is not (a pid taken in a `receive` of the module's own), the name
  falls back to the module that registers it: its server.
  """

  defmodule TakesInReceive do
    @moduledoc "Registers the pid a `receive` in `init/1` takes: the name is put down to this server."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg) do
      receive do
        {:announce, pid} -> Process.register(pid, :kinds_received_pid)
      after
        0 -> :ok
      end

      {:ok, arg}
    end

    @impl true
    def handle_call(:ping, _from, state), do: {:reply, :pong, state}

    def ask, do: GenServer.call(:kinds_received_pid, :ping)
  end

  defmodule TakesInCallback do
    @moduledoc "Registers the pid a message hands its callback: the name is that pid's, whose process is not in view."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_info({:announce, pid}, state) do
      Process.register(pid, :kinds_handed_pid)
      {:noreply, state}
    end

    @impl true
    def handle_call(:ping, _from, state), do: {:reply, :pong, state}

    def ask, do: GenServer.call(:kinds_handed_pid, :ping)
  end
end
