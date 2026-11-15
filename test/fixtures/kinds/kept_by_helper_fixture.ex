defmodule Argus.Test.Fixtures.Kinds.KeptByHelper do
  @moduledoc """
  A registration a sibling's restart loses, where the keeper's clause
  for the request calls a helper that does the keeping. Distilled from
  BB's robot runtime, whose `handle_call/3` clauses hand their request
  to functions that monitor the caller, and from Phoenix's and Hex's
  servers of the same shape.

  Each supervisor starts a keeper and a child that joins it once, from
  `init/1`, under `:one_for_one`.
  """

  defmodule Sup do
    @moduledoc "Reported: the keeper's helper monitors whoever joined."
    use Supervisor
    alias Argus.Test.Fixtures.Kinds.KeptByHelper.{Joiner, Keeper}

    def start_link(arg), do: Supervisor.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(_arg), do: Supervisor.init([Keeper, Joiner], strategy: :one_for_one)
  end

  defmodule Keeper do
    @moduledoc false
    use GenServer

    def start_link(_arg), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)
    def join(pid), do: GenServer.call(__MODULE__, {:join, pid})

    @impl true
    def init(_arg), do: {:ok, nil}

    @impl true
    def handle_call({:join, pid}, _from, state), do: {:reply, watch(pid), state}
    def handle_call(:joined, _from, state), do: {:reply, state, state}

    @impl true
    def handle_info({:DOWN, _ref, :process, _pid, _reason}, state), do: {:noreply, state}

    defp watch(pid), do: Process.monitor(pid)
  end

  defmodule Joiner do
    @moduledoc false
    use GenServer
    alias Argus.Test.Fixtures.Kinds.KeptByHelper.Keeper

    def start_link(_arg), do: GenServer.start_link(__MODULE__, nil)

    @impl true
    def init(_arg) do
      Keeper.join(self())
      {:ok, nil}
    end
  end

  defmodule ReadingSup do
    @moduledoc "Quiet: the same keeper's helper answers and keeps nothing."
    use Supervisor
    alias Argus.Test.Fixtures.Kinds.KeptByHelper.{Asker, Reader}

    def start_link(arg), do: Supervisor.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(_arg), do: Supervisor.init([Reader, Asker], strategy: :one_for_one)
  end

  defmodule Reader do
    @moduledoc false
    use GenServer

    def start_link(_arg), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)
    def join(pid), do: GenServer.call(__MODULE__, {:join, pid})

    @impl true
    def init(_arg), do: {:ok, nil}

    @impl true
    def handle_call({:join, pid}, _from, state), do: {:reply, watch(pid), state}
    def handle_call(:joined, _from, state), do: {:reply, state, state}

    defp watch(pid), do: Process.alive?(pid)
  end

  defmodule Asker do
    @moduledoc false
    use GenServer
    alias Argus.Test.Fixtures.Kinds.KeptByHelper.Reader

    def start_link(_arg), do: GenServer.start_link(__MODULE__, nil)

    @impl true
    def init(_arg) do
      Reader.join(self())
      {:ok, nil}
    end
  end
end
