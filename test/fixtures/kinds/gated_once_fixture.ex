defmodule Argus.Test.Fixtures.Kinds.GatedOnce do
  @moduledoc """
  A clause that runs its work once because it closes the gate it tests:
  `handle_info(:registered, %{registered: false} = state)` sets the
  field, and the clause after it takes the message from then on.
  Distilled from Blockster's Mnesia initializer and its caches, whose
  work behind the gate is a closure handed to a task or to `Enum`.

  Each server is told `:registered` again and again by a timer, and
  subscribes from a closure in the clause.
  """

  defmodule SubscribesBehindGate do
    @moduledoc "Quiet: the closure that subscribes is handed on behind the gate, which then closes."
    use GenServer
    @compile {:no_warn_undefined, [Phoenix.PubSub]}

    @impl true
    def init(topics) do
      :timer.send_interval(5_000, self(), :registered)
      {:ok, %{registered: false, topics: topics}}
    end

    @impl true
    def handle_info(:registered, %{registered: false} = state) do
      Enum.each(state.topics, fn topic -> Phoenix.PubSub.subscribe(:fixture_pubsub, topic) end)
      {:noreply, %{state | registered: true}}
    end

    def handle_info(:registered, state), do: {:noreply, state}
  end

  defmodule SubscribesEachTime do
    @moduledoc "Reported: the same clause tests no gate, and subscribes at every message."
    use GenServer
    @compile {:no_warn_undefined, [Phoenix.PubSub]}

    @impl true
    def init(topics) do
      :timer.send_interval(5_000, self(), :registered)
      {:ok, %{registered: false, topics: topics}}
    end

    @impl true
    def handle_info(:registered, state) do
      Enum.each(state.topics, fn topic -> Phoenix.PubSub.subscribe(:fixture_pubsub, topic) end)
      {:noreply, %{state | registered: true}}
    end
  end

  defmodule LeavesGateOpen do
    @moduledoc "Reported: the gate is tested, and the clause leaves it as it found it."
    use GenServer
    @compile {:no_warn_undefined, [Phoenix.PubSub]}

    @impl true
    def init(topics) do
      :timer.send_interval(5_000, self(), :registered)
      {:ok, %{registered: false, topics: topics}}
    end

    @impl true
    def handle_info(:registered, %{registered: false} = state) do
      Enum.each(state.topics, fn topic -> Phoenix.PubSub.subscribe(:fixture_pubsub, topic) end)
      {:noreply, state}
    end

    def handle_info(:registered, state), do: {:noreply, state}
  end
end
