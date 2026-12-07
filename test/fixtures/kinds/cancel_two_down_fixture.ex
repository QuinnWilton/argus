defmodule Argus.Test.Fixtures.Kinds.CancelTwoDown do
  @moduledoc """
  A periodic loop that keeps its timer's reference, and a request that
  arms it again: the request cancels the kept timer first, two helpers
  down, or only on one branch of the helper in between.
  """

  defmodule CancelsTwoDown do
    @moduledoc """
    Quiet: `cleanup/1` hands the state on to `release/1` on every path,
    and `release/1` cancels the kept timer and takes a tick already
    sent, so the arm that follows starts the one loop again.
    """
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(_arg), do: {:ok, arm(%{timer: nil, dirty: false})}

    @impl true
    def handle_cast(:reset, state) do
      cleanup(state)
      {:noreply, arm(state)}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, arm(state)}

    defp arm(state), do: Map.put(state, :timer, Process.send_after(self(), :tick, 1_000))

    defp cleanup(state) do
      :erlang.yield()
      release(state)
    end

    defp release(state) do
      if state.timer do
        if Process.cancel_timer(state.timer) == false do
          receive do
            :tick -> :ok
          after
            0 -> :ok
          end
        end
      end

      :ok
    end
  end

  defmodule CancelsOnABranch do
    @moduledoc """
    Reported: `cleanup/1` reaches `release/1` only when the state is
    dirty, so a reset of a clean state arms a second loop beside the
    one still running.
    """
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(_arg), do: {:ok, arm(%{timer: nil, dirty: false})}

    @impl true
    def handle_cast(:reset, state) do
      cleanup(state)
      {:noreply, arm(state)}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, arm(state)}

    defp arm(state), do: Map.put(state, :timer, Process.send_after(self(), :tick, 1_000))

    defp cleanup(state) do
      :erlang.yield()

      if state.dirty do
        release(state)
      else
        :ok
      end
    end

    defp release(state) do
      if state.timer do
        if Process.cancel_timer(state.timer) == false do
          receive do
            :tick -> :ok
          after
            0 -> :ok
          end
        end
      end

      :ok
    end
  end
end
