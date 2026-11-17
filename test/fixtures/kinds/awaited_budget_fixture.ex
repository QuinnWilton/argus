defmodule Argus.Test.Fixtures.Kinds.AwaitedBudget do
  @moduledoc """
  A front server that calls a middle one with a one-second timeout,
  where the middle one's `handle_call/3` awaits a task that calls a
  third server with thirty: with no bound on the await, and with one.

  A task the handler awaits is not detached, so the handler waits for
  what the task waits for, and the front's second is too short. An
  await with a bound of its own answers within that bound.
  """

  defmodule Slow do
    @moduledoc "The server at the end of the chain."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:slow, _from, state), do: {:reply, :ok, state}
  end

  defmodule AwaitsUnbounded do
    @moduledoc "Waits for its task for as long as the task waits on `Slow`."

    use GenServer

    alias Argus.Test.Fixtures.Kinds.AwaitedBudget.Slow

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:sync, _from, state) do
      task = Task.async(fn -> GenServer.call(Slow, :slow, 30_000) end)
      {:reply, Task.await(task, :infinity), state}
    end
  end

  defmodule FrontOfUnbounded do
    @moduledoc "Reported: its second is shorter than the thirty its callee may wait."

    use GenServer

    alias Argus.Test.Fixtures.Kinds.AwaitedBudget.AwaitsUnbounded

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:go, _from, state),
      do: {:reply, GenServer.call(AwaitsUnbounded, :sync, 1_000), state}
  end

  defmodule AwaitsBounded do
    @moduledoc "Waits for its task for half a second, whatever the task waits for."

    use GenServer

    alias Argus.Test.Fixtures.Kinds.AwaitedBudget.Slow

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:sync, _from, state) do
      task = Task.async(fn -> GenServer.call(Slow, :slow, 30_000) end)
      {:reply, Task.await(task, 500), state}
    end
  end

  defmodule FrontOfBounded do
    @moduledoc "Not that: its callee answers within its own half second."

    use GenServer

    alias Argus.Test.Fixtures.Kinds.AwaitedBudget.AwaitsBounded

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:go, _from, state),
      do: {:reply, GenServer.call(AwaitsBounded, :sync, 1_000), state}
  end
end
