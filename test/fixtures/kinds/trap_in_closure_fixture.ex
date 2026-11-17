defmodule Argus.Test.Fixtures.Kinds.TrapInClosure do
  @moduledoc """
  A server whose `trap_exit` flag is set inside a closure its `init/1`
  builds, not by a call `init/1` makes itself. Distilled from Anubis's
  interactive shell, whose loop hands on a closure that calls back into
  the function that set the flag.

  Each server links a worker in `handle_cast/2` and its
  `handle_info/2` has no clause for an exit, so whether the server
  traps decides whether the worker's exit finds none. The link is the
  server's own: without one a trapping server has no exit for
  `handle_info/2` to miss, and the first module was once reported only
  because the helper's call through a fun might link.
  """

  defmodule SetsInClosure do
    @moduledoc "Reported: the closure runs on init/1's stack, so the server traps."
    use GenServer

    @impl true
    def init(arg), do: {:ok, guarded(fn -> configure(arg) end)}

    @impl true
    def handle_cast(:work, state) do
      spawn_link(fn -> :ok end)
      {:noreply, state}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, state}

    defp guarded(fun), do: fun.()

    defp configure(arg) do
      Process.flag(:trap_exit, true)
      arg
    end
  end

  defmodule SetsInSpawn do
    @moduledoc "Quiet: the same closure handed to a spawn sets the flag of another process."
    use GenServer

    @impl true
    def init(arg) do
      spawn(fn -> configure(arg) end)
      {:ok, arg}
    end

    @impl true
    def handle_cast(:work, state) do
      spawn_link(fn -> :ok end)
      {:noreply, state}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, state}

    defp configure(arg) do
      Process.flag(:trap_exit, true)
      arg
    end
  end
end
