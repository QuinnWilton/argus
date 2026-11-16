defmodule Argus.Test.Fixtures.Kinds.MonitorOfAnswer do
  @moduledoc """
  A server that monitors, each time a job arrives, the pid a function
  of its own answers, and throws the monitor's reference away. Where
  every answer of that function is a process a start has just made,
  the target is new each time and one monitor is all it will hold.
  Where an answer is not a start's, or sits deeper in a start's answer
  than answers are followed, the pid may be one monitored before.
  """

  defmodule ThroughWrapper do
    @moduledoc """
    Quiet: the wrapper hands back a start's answer.
    """
    use GenServer

    @impl true
    def init(_), do: {:ok, %{}}

    @impl true
    def handle_cast({:run, job}, state) do
      {:ok, pid} = start(job)
      Process.monitor(pid)
      {:noreply, Map.put(state, pid, job)}
    end

    @impl true
    def handle_info({:DOWN, _ref, :process, pid, _}, state),
      do: {:noreply, Map.delete(state, pid)}

    defp start(job), do: Task.start_link(fn -> job.() end)
  end

  defmodule WrapperOfLookup do
    @moduledoc """
    Reported: the wrapper hands back what a function of the module
    builds from the job, which is no call's answer.
    """
    use GenServer

    @impl true
    def init(_), do: {:ok, %{}}

    @impl true
    def handle_cast({:run, job}, state) do
      {:ok, pid} = start(job)
      Process.monitor(pid)
      {:noreply, Map.put(state, pid, job)}
    end

    @impl true
    def handle_info({:DOWN, _ref, :process, pid, _}, state),
      do: {:noreply, Map.delete(state, pid)}

    defp start(job), do: owner(job)
    defp owner(job), do: {:ok, job.owner}
  end

  defmodule TwoWrappersOfLookup do
    @moduledoc """
    Reported: the same, a second wrapper between.
    """
    use GenServer

    @impl true
    def init(_), do: {:ok, %{}}

    @impl true
    def handle_cast({:run, job}, state) do
      {:ok, pid} = start(job)
      Process.monitor(pid)
      {:noreply, Map.put(state, pid, job)}
    end

    @impl true
    def handle_info({:DOWN, _ref, :process, pid, _}, state),
      do: {:noreply, Map.delete(state, pid)}

    defp start(job), do: find(job)
    defp find(job), do: owner(job)
    defp owner(job), do: {:ok, job.owner}
  end

  defmodule PayloadOfPayload do
    @moduledoc """
    Reported: the monitored pid is the payload of the payload of the
    start's answer, the wrapper having taken one off.
    """
    use GenServer
    @compile {:no_warn_undefined, :pool_client}

    @impl true
    def init(_), do: {:ok, %{}}

    @impl true
    def handle_cast({:run, job}, state) do
      {:ok, pid} = start(job)
      Process.monitor(pid)
      {:noreply, Map.put(state, pid, job)}
    end

    @impl true
    def handle_info({:DOWN, _ref, :process, pid, _}, state),
      do: {:noreply, Map.delete(state, pid)}

    defp start(job) do
      {:ok, lease} = :pool_client.start_leased(job)
      lease
    end
  end

  defmodule WrappersTakeTwoPayloads do
    @moduledoc """
    Reported: two wrappers each hand back the payload of what they
    are answered.
    """
    use GenServer
    @compile {:no_warn_undefined, :pool_client}

    @impl true
    def init(_), do: {:ok, %{}}

    @impl true
    def handle_cast({:run, job}, state) do
      pid = start(job)
      Process.monitor(pid)
      {:noreply, Map.put(state, pid, job)}
    end

    @impl true
    def handle_info({:DOWN, _ref, :process, pid, _}, state),
      do: {:noreply, Map.delete(state, pid)}

    defp start(job) do
      {:ok, found} = open(job)
      found
    end

    defp open(job) do
      {:ok, lease} = :pool_client.start_leased(job)
      lease
    end
  end

  defmodule WrapperTakesPayload do
    @moduledoc """
    Quiet: the wrapper hands back the payload of a start's answer,
    which is the process.
    """
    use GenServer

    @impl true
    def init(_), do: {:ok, %{}}

    @impl true
    def handle_cast({:run, job}, state) do
      pid = start(job)
      Process.monitor(pid)
      {:noreply, Map.put(state, pid, job)}
    end

    @impl true
    def handle_info({:DOWN, _ref, :process, pid, _}, state),
      do: {:noreply, Map.delete(state, pid)}

    defp start(job) do
      {:ok, started} = Task.start_link(fn -> job.() end)
      started
    end
  end
end
