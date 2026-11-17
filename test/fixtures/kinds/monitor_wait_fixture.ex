defmodule Argus.Test.Fixtures.Kinds.MonitorWait do
  @moduledoc """
  A function that monitors a process and waits for it to end, with a
  timeout after which it returns: with the monitor left in place, or
  released.

  The second pair has the monitor in a one-line helper that hands the
  reference back, which is the same leak and the same release. The
  helper's monitor is no tail call there: the compiler binds a receive
  marker to the reference before it returns, since the caller's receive
  matches it, and that marker is what says the wait is the caller's.
  """

  defmodule LeavesMonitor do
    @moduledoc "Reported: the wait times out and returns with the monitor still there."

    def wait(pid) do
      ref = Process.monitor(pid)

      receive do
        {:DOWN, ^ref, :process, _pid, _reason} -> :down
      after
        1000 -> :timeout
      end
    end
  end

  defmodule ReleasesOnTimeout do
    @moduledoc "Quiet: the wait that times out releases the monitor."

    def wait(pid) do
      ref = Process.monitor(pid)

      receive do
        {:DOWN, ^ref, :process, _pid, _reason} -> :down
      after
        1000 ->
          Process.demonitor(ref, [:flush])
          :timeout
      end
    end
  end

  defmodule LeavesMonitorByHelper do
    @moduledoc "Reported: the helper's monitor is still there when its caller's wait times out."

    def wait(pid) do
      ref = watch(pid)

      receive do
        {:DOWN, ^ref, :process, _pid, _reason} -> :down
      after
        1000 -> :timeout
      end
    end

    defp watch(pid), do: Process.monitor(pid)
  end

  defmodule ReleasesByHelperOnTimeout do
    @moduledoc "Quiet: the caller releases the helper's monitor when its wait times out."

    def wait(pid) do
      ref = watch(pid)

      receive do
        {:DOWN, ^ref, :process, _pid, _reason} -> :down
      after
        1000 ->
          Process.demonitor(ref, [:flush])
          :timeout
      end
    end

    defp watch(pid), do: Process.monitor(pid)
  end
end
