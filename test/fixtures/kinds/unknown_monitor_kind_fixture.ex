defmodule Argus.Test.Fixtures.Kinds.UnknownMonitorKind do
  @moduledoc """
  A server that monitors whatever its caller names, of a kind the
  caller names too: a process, or a port. A monitor of a kind the code
  does not show is read as a process's, so a clause that takes every
  reason of a process's `:DOWN` takes it, and one that takes a port's
  alone does not.
  """

  defmodule TakesProcessDowns do
    @moduledoc "Quiet: the one clause takes a process's `:DOWN` for any reason."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(_arg), do: {:ok, []}

    @impl true
    def handle_call({:watch, kind, what}, _from, refs),
      do: {:reply, :ok, [:erlang.monitor(kind, what) | refs]}

    @impl true
    def handle_info({:DOWN, ref, :process, _pid, _reason}, refs),
      do: {:noreply, List.delete(refs, ref)}
  end

  defmodule TakesPortDowns do
    @moduledoc "Reported: the one clause takes a port's `:DOWN`, and the monitor may be a process's."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(_arg), do: {:ok, []}

    @impl true
    def handle_call({:watch, kind, what}, _from, refs),
      do: {:reply, :ok, [:erlang.monitor(kind, what) | refs]}

    @impl true
    def handle_info({:DOWN, ref, :port, _port, _reason}, refs),
      do: {:noreply, List.delete(refs, ref)}
  end
end
