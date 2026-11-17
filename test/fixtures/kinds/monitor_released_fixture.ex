defmodule Argus.Test.Fixtures.Kinds.MonitorReleased do
  @moduledoc """
  A server that stops a process it monitors, with the monitor's release
  in another function than the stop. Distilled from Anubis's session
  server, whose task stops sit in helpers and whose `Process.demonitor`
  is sometimes in the helper's caller, sometimes in what the helper
  calls, and sometimes in another helper the same clause calls.

  Each server keeps a crash clause for `:DOWN`, which a deliberate stop
  reaches unless the monitor is released on the way.
  """

  defmodule KeepsMonitor do
    @moduledoc "Reported: the stop is in a helper, and nothing near it releases the monitor."
    use GenServer

    @impl true
    def init(_arg), do: {:ok, %{}}

    @impl true
    def handle_call({:watch, pid}, _from, watched) do
      {:reply, :ok, Map.put(watched, Process.monitor(pid), pid)}
    end

    @impl true
    def handle_cast({:drop, ref}, watched) do
      stop(Map.fetch!(watched, ref))
      {:noreply, Map.delete(watched, ref)}
    end

    @impl true
    def handle_info({:DOWN, ref, :process, _pid, reason}, watched) do
      {:noreply, watched |> Map.delete(ref) |> Map.put(:crashed, reason)}
    end

    defp stop(pid), do: GenServer.stop(pid)
  end

  defmodule CallerReleases do
    @moduledoc "Quiet: the helper's caller releases the monitor before it calls the helper."
    use GenServer

    @impl true
    def init(_arg), do: {:ok, %{}}

    @impl true
    def handle_call({:watch, pid}, _from, watched) do
      {:reply, :ok, Map.put(watched, Process.monitor(pid), pid)}
    end

    @impl true
    def handle_cast({:drop, ref}, watched) do
      Process.demonitor(ref, [:flush])
      stop(Map.fetch!(watched, ref))
      {:noreply, Map.delete(watched, ref)}
    end

    @impl true
    def handle_info({:DOWN, ref, :process, _pid, reason}, watched) do
      {:noreply, watched |> Map.delete(ref) |> Map.put(:crashed, reason)}
    end

    defp stop(pid), do: GenServer.stop(pid)
  end

  defmodule CalleeReleases do
    @moduledoc "Quiet: the function that stops the process calls one that releases the monitor."
    use GenServer

    @impl true
    def init(_arg), do: {:ok, %{}}

    @impl true
    def handle_call({:watch, pid}, _from, watched) do
      {:reply, :ok, Map.put(watched, Process.monitor(pid), pid)}
    end

    @impl true
    def handle_cast({:drop, ref}, watched) do
      GenServer.stop(Map.fetch!(watched, ref))
      {:noreply, forget(watched, ref)}
    end

    @impl true
    def handle_info({:DOWN, ref, :process, _pid, reason}, watched) do
      {:noreply, watched |> Map.delete(ref) |> Map.put(:crashed, reason)}
    end

    defp forget(watched, ref) do
      Process.demonitor(ref, [:flush])
      Map.delete(watched, ref)
    end
  end

  defmodule SiblingReleases do
    @moduledoc """
    Quiet: the clause calls one helper that stops the process and
    another that releases the monitor.
    """
    use GenServer

    @impl true
    def init(_arg), do: {:ok, %{}}

    @impl true
    def handle_call({:watch, pid}, _from, watched) do
      {:reply, :ok, Map.put(watched, Process.monitor(pid), pid)}
    end

    @impl true
    def handle_cast({:drop, ref}, watched) do
      stop(Map.fetch!(watched, ref))
      {:noreply, forget(watched, ref)}
    end

    @impl true
    def handle_info({:DOWN, ref, :process, _pid, reason}, watched) do
      {:noreply, watched |> Map.delete(ref) |> Map.put(:crashed, reason)}
    end

    defp stop(pid), do: GenServer.stop(pid)

    defp forget(watched, ref) do
      Process.demonitor(ref, [:flush])
      Map.delete(watched, ref)
    end
  end
end
