defmodule Argus.Test.Fixtures.Kinds.TimerRefKept do
  @moduledoc """
  A periodic loop that something else arms again while it runs, by
  what becomes of the timer's reference: dropped, kept in a map under
  a key computed at run time, put into the state by a helper whose
  last expression is the put, and cancelled before the next arming.

  A reference nothing keeps makes the loop one nobody can stop. One
  kept under a computed key is kept, in a term the timer walk does not
  follow, and is not said to be dropped.
  """

  defmodule DropsRef do
    @moduledoc "Reported: the loop's timer is armed again by a cast, and nothing keeps its reference."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(_arg), do: {:ok, arm(%{timers: %{}}, :first)}

    @impl true
    def handle_cast({:watch, key}, state), do: {:noreply, arm(state, key)}

    @impl true
    def handle_info(:sweep, state), do: {:noreply, arm(state, :again)}

    defp arm(%{timers: %{}} = state, _key) do
      Process.send_after(self(), :sweep, 1_000)
      state
    end
  end

  defmodule KeepsUnderComputedKey do
    @moduledoc "Quiet: each reference is kept in a map of timers, under the key it was armed for."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(_arg), do: {:ok, arm(%{timers: %{}}, :first)}

    @impl true
    def handle_cast({:watch, key}, state), do: {:noreply, arm(state, key)}

    @impl true
    def handle_info(:sweep, state), do: {:noreply, arm(state, :again)}

    defp arm(%{timers: %{} = timers} = state, key) do
      ref = Process.send_after(self(), :sweep, 1_000)
      %{state | timers: Map.put(timers, key, ref)}
    end
  end

  defmodule HelperPutsLast do
    @moduledoc "Reported: a helper's last expression puts the reference in the state, and the reset arms over it."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(_arg), do: {:ok, arm(%{timer: nil})}

    @impl true
    def handle_cast(:reset, state), do: {:noreply, arm(state)}

    @impl true
    def handle_info(:tick, state), do: {:noreply, arm(state)}

    defp arm(state), do: put_timer(state, Process.send_after(self(), :tick, 1_000))
    defp put_timer(state, ref), do: Map.put(state, :timer, ref)
  end

  defmodule HelperPutsLastCancelled do
    @moduledoc "Not that: the reset cancels the timer the helper put in the state before arming again."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(_arg), do: {:ok, arm(%{timer: nil})}

    @impl true
    def handle_cast(:reset, state) do
      if state.timer, do: Process.cancel_timer(state.timer)
      {:noreply, arm(state)}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, arm(state)}

    defp arm(state), do: put_timer(state, Process.send_after(self(), :tick, 1_000))
    defp put_timer(state, ref), do: Map.put(state, :timer, ref)
  end

  defmodule PutIsLast do
    @moduledoc "Reported: the arming function's last expression puts a helper's timer in the state."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(_arg), do: {:ok, arm(%{timer: nil})}

    @impl true
    def handle_cast(:reset, state), do: {:noreply, arm(state)}

    @impl true
    def handle_info(:tick, state), do: {:noreply, arm(state)}

    defp arm(state), do: Map.put(state, :timer, schedule())
    defp schedule, do: Process.send_after(self(), :tick, 1_000)
  end

  defmodule PutIsLastCancelled do
    @moduledoc "Not that: the reset cancels the stored timer before arming again."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(_arg), do: {:ok, arm(%{timer: nil})}

    @impl true
    def handle_cast(:reset, state) do
      if state.timer, do: Process.cancel_timer(state.timer)
      {:noreply, arm(state)}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, arm(state)}

    defp arm(state), do: Map.put(state, :timer, schedule())
    defp schedule, do: Process.send_after(self(), :tick, 1_000)
  end
end
