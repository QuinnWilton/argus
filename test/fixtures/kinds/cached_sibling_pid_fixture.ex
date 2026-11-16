defmodule Argus.Test.Fixtures.Kinds.CachedSiblingPid do
  @moduledoc """
  A server that looks a sibling up by its registered name as it starts
  and keeps the pid, where the sibling is a library's process and no
  code in view registers the name. Under `one_for_one` the sibling
  restarts alone, and the kept pid is then a dead one.
  """

  defmodule Kept do
    @moduledoc "Reported: the pid found at boot is the one every request calls."

    defmodule Sup do
      @moduledoc "Starts the bus, then the client."
      use Supervisor

      def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(_opts) do
        children = [
          {Phoenix.PubSub, name: :kept_bus},
          Argus.Test.Fixtures.Kinds.CachedSiblingPid.Kept.Client
        ]

        Supervisor.init(children, strategy: :one_for_one)
      end
    end

    defmodule Client do
      @moduledoc "Asks the bus when it is asked."
      use GenServer

      def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(_), do: {:ok, %{bus: Process.whereis(:kept_bus)}}

      @impl true
      def handle_call(:ping, _from, state), do: {:reply, GenServer.call(state.bus, :ping), state}
    end
  end

  defmodule Together do
    @moduledoc "Quiet: the same, under a supervisor that restarts the client with the bus."

    defmodule Sup do
      @moduledoc "Starts the bus, then the client."
      use Supervisor

      def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(_opts) do
        children = [
          {Phoenix.PubSub, name: :together_bus},
          Argus.Test.Fixtures.Kinds.CachedSiblingPid.Together.Client
        ]

        Supervisor.init(children, strategy: :rest_for_one)
      end
    end

    defmodule Client do
      @moduledoc "Asks the bus when it is asked."
      use GenServer

      def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(_), do: {:ok, %{bus: Process.whereis(:together_bus)}}

      @impl true
      def handle_call(:ping, _from, state), do: {:reply, GenServer.call(state.bus, :ping), state}
    end
  end

  defmodule Named do
    @moduledoc "Quiet: the name is kept and looked up at each call."

    defmodule Sup do
      @moduledoc "Starts the bus, then the client."
      use Supervisor

      def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(_opts) do
        children = [
          {Phoenix.PubSub, name: :named_bus},
          Argus.Test.Fixtures.Kinds.CachedSiblingPid.Named.Client
        ]

        Supervisor.init(children, strategy: :one_for_one)
      end
    end

    defmodule Client do
      @moduledoc "Asks the bus when it is asked."
      use GenServer

      def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(_), do: {:ok, %{bus: :named_bus}}

      @impl true
      def handle_call(:ping, _from, state), do: {:reply, GenServer.call(state.bus, :ping), state}
    end
  end
end
