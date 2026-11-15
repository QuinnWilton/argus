defmodule Argus.Test.Fixtures.Kinds.TaskReportsBack do
  @moduledoc """
  A server that starts a task and hands it its own pid, which the task's
  closure passes to a helper that sends to it. Distilled from Anubis's
  streaming transports, whose stream tasks hand the transport's pid to
  the function that reports each event.

  The server's `handle_info/2` has no clause for what the helper sends.
  """

  defmodule SendsToOwner do
    @moduledoc "Reported: the helper's parameter is the server, which takes no `:chunk`."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_cast(:stream, state) do
      owner = self()
      Task.start(fn -> report(owner, state) end)
      {:noreply, state}
    end

    @impl true
    def handle_info(:done, state), do: {:noreply, state}

    defp report(owner, chunk), do: send(owner, {:chunk, chunk})
  end

  defmodule SendsToCaller do
    @moduledoc "Quiet: the same helper is handed a pid the cast named, not the server."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_cast({:stream, caller}, state) do
      Task.start(fn -> report(caller, state) end)
      {:noreply, state}
    end

    @impl true
    def handle_info(:done, state), do: {:noreply, state}

    defp report(owner, chunk), do: send(owner, {:chunk, chunk})
  end
end
