defmodule Argus.Test.Fixtures.Kinds.MonitorWait do
  @moduledoc """
  A function that monitors a process and waits for it to end, with a
  timeout after which it returns: with the monitor left in place, or
  released.

  The pair is the seed of a relation more than a pair of its own
  (`test/kinds/metamorphic_test.exs`): with the monitor moved into a
  one-line helper that hands the reference back, the first is the same
  leak, and is not reported.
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
end
