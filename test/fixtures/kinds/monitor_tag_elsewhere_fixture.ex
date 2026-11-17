defmodule Argus.Test.Fixtures.Kinds.MonitorTagElsewhere do
  @moduledoc """
  A monitor taken with a tag in one module, and servers in another
  with a clause for a five-tuple: headed by that tag, and by a tag no
  monitor names.

  The tag replaces `:DOWN` in the message of the monitor's end, so the
  clause for it is the handler of that end, wherever the monitor was
  taken.
  """

  defmodule Watcher do
    @moduledoc "Monitors a process, naming the tag its end arrives under."

    def watch(pid), do: Process.monitor(pid, tag: :worker_down)
  end

  defmodule HandlesTheTag do
    @moduledoc "A handler of a monitor's end: its clause is headed by the watcher's tag."

    use GenServer

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_info({:worker_down, _ref, :process, pid, _reason}, state),
      do: {:noreply, Map.delete(state, pid)}
  end

  defmodule HandlesAnotherTag do
    @moduledoc "No handler of one: no monitor names the tag its clause is headed by."

    use GenServer

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_info({:worker_gone, _ref, :process, pid, _reason}, state),
      do: {:noreply, Map.delete(state, pid)}
  end
end
