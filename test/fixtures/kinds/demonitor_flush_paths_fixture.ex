defmodule Argus.Test.Fixtures.Kinds.DemonitorFlushPaths do
  @moduledoc """
  A server with no clause for a `:DOWN` that monitors a process for the
  length of one request and demonitors it: with `:flush` on every path,
  or on one of two.

  A demonitor that flushes takes the `:DOWN` out of the mailbox, so
  the server never sees one. Options that flush on one path and not on
  the other leave a `:DOWN` the server has no clause for.
  """

  defmodule FlushesOnOnePath do
    @moduledoc "Reported: the options flush only where the caller asked."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call({:watch, pid, flush?}, _from, state) do
      ref = Process.monitor(pid)
      alive? = Process.alive?(pid)
      opts = if flush?, do: [:flush], else: []
      Process.demonitor(ref, opts)
      {:reply, alive?, state}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, state}
  end

  defmodule FlushesOnEveryPath do
    @moduledoc "Quiet: the demonitor flushes whichever way the request went."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call({:watch, pid}, _from, state) do
      ref = Process.monitor(pid)
      alive? = Process.alive?(pid)
      Process.demonitor(ref, [:flush])
      {:reply, alive?, state}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, state}
  end
end
