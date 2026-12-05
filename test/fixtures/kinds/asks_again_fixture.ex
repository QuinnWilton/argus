defmodule Argus.Test.Fixtures.Kinds.AsksAgain do
  @moduledoc """
  Servers that register with a sibling as they start, under a
  `one_for_one` supervisor that restarts the sibling alone, and what
  each does when it learns of the restart: the ones that ask again in
  code no clause of the handler is picked for, or on news whose message
  the sibling computes, beside the nearest ones that do not.
  """

  defmodule Sup do
    @moduledoc "Restarts each child alone."
    use Supervisor

    def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(_opts) do
      children = [
        Argus.Test.Fixtures.Kinds.AsksAgain.Registry,
        Argus.Test.Fixtures.Kinds.AsksAgain.ForgetsOnDown,
        Argus.Test.Fixtures.Kinds.AsksAgain.MessagesItselfOnAnything,
        Argus.Test.Fixtures.Kinds.AsksAgain.CallsOnAnything,
        Argus.Test.Fixtures.Kinds.AsksAgain.DownClauseForgets,
        Argus.Test.Fixtures.Kinds.AsksAgain.Told.Keeper,
        Argus.Test.Fixtures.Kinds.AsksAgain.Told.Owner,
        Argus.Test.Fixtures.Kinds.AsksAgain.ToldAndIgnores.Keeper,
        Argus.Test.Fixtures.Kinds.AsksAgain.ToldAndIgnores.Owner,
        Argus.Test.Fixtures.Kinds.AsksAgain.ToldSomething.Keeper,
        Argus.Test.Fixtures.Kinds.AsksAgain.ToldSomething.Owner,
        Argus.Test.Fixtures.Kinds.AsksAgain.ToldSomethingIgnored.Keeper,
        Argus.Test.Fixtures.Kinds.AsksAgain.ToldSomethingIgnored.Owner,
        Argus.Test.Fixtures.Kinds.AsksAgain.ToldSomethingDropped.Keeper,
        Argus.Test.Fixtures.Kinds.AsksAgain.ToldSomethingDropped.Owner
      ]

      Supervisor.init(children, strategy: :one_for_one)
    end
  end

  defmodule Registry do
    @moduledoc "Keeps who registered in its state, and forgets them all when it restarts."
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, %{}, name: __MODULE__)

    def register(pid), do: GenServer.call(__MODULE__, {:register, pid})

    @impl true
    def init(registered), do: {:ok, registered}

    @impl true
    def handle_call({:register, pid}, _from, registered),
      do: {:reply, :ok, Map.put(registered, pid, true)}
  end

  defmodule ForgetsOnDown do
    @moduledoc "Reported: its clause for the registry's :DOWN only forgets the monitor."
    use GenServer

    alias Argus.Test.Fixtures.Kinds.AsksAgain.Registry

    def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

    @impl true
    def init(_) do
      ref = Process.monitor(Registry)
      :ok = Registry.register(self())
      {:ok, %{registry: ref}}
    end

    @impl true
    def handle_info({:DOWN, ref, :process, _pid, _reason}, %{registry: ref} = state),
      do: {:noreply, %{state | registry: nil}}
  end

  defmodule MessagesItselfOnAnything do
    @moduledoc """
    Quiet: it has no clause for a :DOWN, and whatever it has no clause
    for, a :DOWN among it, makes it message itself to register again.
    """
    use GenServer

    alias Argus.Test.Fixtures.Kinds.AsksAgain.Registry

    def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

    @impl true
    def init(_) do
      Process.monitor(Registry)
      :ok = Registry.register(self())
      {:ok, %{}}
    end

    @impl true
    def handle_info(:register, state) do
      Process.monitor(Registry)
      :ok = Registry.register(self())
      {:noreply, state}
    end

    def handle_info(_lost, state) do
      Process.send_after(self(), :register, 50)
      {:noreply, state}
    end
  end

  defmodule CallsOnAnything do
    @moduledoc "Quiet: every message it is sent, a :DOWN among them, makes it register again."
    use GenServer

    alias Argus.Test.Fixtures.Kinds.AsksAgain.Registry

    def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

    @impl true
    def init(_) do
      Process.monitor(Registry)
      :ok = Registry.register(self())
      {:ok, %{}}
    end

    @impl true
    def handle_info(_lost, state) do
      Process.monitor(Registry)
      :ok = Registry.register(self())
      {:noreply, state}
    end
  end

  defmodule DownClauseForgets do
    @moduledoc """
    Reported: what it has no clause for makes it register again, but it
    has a clause for the :DOWN, which only forgets the monitor.
    """
    use GenServer

    alias Argus.Test.Fixtures.Kinds.AsksAgain.Registry

    def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

    @impl true
    def init(_) do
      ref = Process.monitor(Registry)
      :ok = Registry.register(self())
      {:ok, %{registry: ref}}
    end

    @impl true
    def handle_info({:DOWN, ref, :process, _pid, _reason}, %{registry: ref} = state),
      do: {:noreply, %{state | registry: nil}}

    def handle_info(:register, state) do
      :ok = Registry.register(self())
      {:noreply, state}
    end

    def handle_info(_lost, state) do
      Process.send_after(self(), :register, 50)
      {:noreply, state}
    end
  end

  defmodule Told do
    @moduledoc "Quiet: the keeper casts its owner as it starts, and any cast makes the owner register again."

    defmodule Keeper do
      @moduledoc "Keeps its owner's registration, and tells the owner each time it starts."
      use GenServer

      def start_link(_), do: GenServer.start_link(__MODULE__, %{}, name: __MODULE__)

      @impl true
      def init(registered) do
        GenServer.cast(Argus.Test.Fixtures.Kinds.AsksAgain.Told.Owner, :keeper_ready)
        {:ok, registered}
      end

      def register(pid), do: GenServer.call(__MODULE__, {:register, pid})

      @impl true
      def handle_call({:register, pid}, _from, registered),
        do: {:reply, :ok, Map.put(registered, pid, true)}
    end

    defmodule Owner do
      @moduledoc "Registers as it starts, and again on any cast."
      use GenServer

      alias Argus.Test.Fixtures.Kinds.AsksAgain.Told.Keeper

      def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

      @impl true
      def init(_) do
        :ok = Keeper.register(self())
        {:ok, %{}}
      end

      @impl true
      def handle_cast(_news, state) do
        :ok = Keeper.register(self())
        {:noreply, state}
      end
    end
  end

  defmodule ToldAndIgnores do
    @moduledoc "Reported: the same, but the owner has a clause for the keeper's cast, which does nothing."

    defmodule Keeper do
      @moduledoc "Keeps its owner's registration, and tells the owner each time it starts."
      use GenServer

      def start_link(_), do: GenServer.start_link(__MODULE__, %{}, name: __MODULE__)

      @impl true
      def init(registered) do
        GenServer.cast(Argus.Test.Fixtures.Kinds.AsksAgain.ToldAndIgnores.Owner, :keeper_ready)
        {:ok, registered}
      end

      def register(pid), do: GenServer.call(__MODULE__, {:register, pid})

      @impl true
      def handle_call({:register, pid}, _from, registered),
        do: {:reply, :ok, Map.put(registered, pid, true)}
    end

    defmodule Owner do
      @moduledoc "Registers as it starts, and again on any cast but the keeper's."
      use GenServer

      alias Argus.Test.Fixtures.Kinds.AsksAgain.ToldAndIgnores.Keeper

      def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

      @impl true
      def init(_) do
        :ok = Keeper.register(self())
        {:ok, %{}}
      end

      @impl true
      def handle_cast(:keeper_ready, state), do: {:noreply, state}

      def handle_cast(_news, state) do
        :ok = Keeper.register(self())
        {:noreply, state}
      end
    end
  end

  defmodule ToldSomething do
    @moduledoc """
    Quiet: the keeper casts its owner a message it computes as it
    starts, and each clause of the owner for a cast registers again.
    """

    defmodule Keeper do
      @moduledoc "Keeps its owner's registration, and tells the owner what its options name."
      use GenServer

      def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(opts) do
        GenServer.cast(
          Argus.Test.Fixtures.Kinds.AsksAgain.ToldSomething.Owner,
          Keyword.get(opts, :news, :started)
        )

        {:ok, %{}}
      end

      def register(pid), do: GenServer.call(__MODULE__, {:register, pid})

      @impl true
      def handle_call({:register, pid}, _from, registered),
        do: {:reply, :ok, Map.put(registered, pid, true)}
    end

    defmodule Owner do
      @moduledoc "Registers as it starts, and again on either cast it takes."
      use GenServer

      alias Argus.Test.Fixtures.Kinds.AsksAgain.ToldSomething.Keeper

      def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

      @impl true
      def init(_) do
        :ok = Keeper.register(self())
        {:ok, %{}}
      end

      @impl true
      def handle_cast(:started, state) do
        :ok = Keeper.register(self())
        {:noreply, state}
      end

      def handle_cast(:resumed, state) do
        :ok = Keeper.register(self())
        {:noreply, state}
      end
    end
  end

  defmodule ToldSomethingIgnored do
    @moduledoc "Reported: the same, but one of the owner's clauses for a cast does not register."

    defmodule Keeper do
      @moduledoc "Keeps its owner's registration, and tells the owner what its options name."
      use GenServer

      def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(opts) do
        GenServer.cast(
          Argus.Test.Fixtures.Kinds.AsksAgain.ToldSomethingIgnored.Owner,
          Keyword.get(opts, :news, :started)
        )

        {:ok, %{}}
      end

      def register(pid), do: GenServer.call(__MODULE__, {:register, pid})

      @impl true
      def handle_call({:register, pid}, _from, registered),
        do: {:reply, :ok, Map.put(registered, pid, true)}
    end

    defmodule Owner do
      @moduledoc "Registers as it starts, and again on one of the two casts it takes."
      use GenServer

      alias Argus.Test.Fixtures.Kinds.AsksAgain.ToldSomethingIgnored.Keeper

      def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

      @impl true
      def init(_) do
        :ok = Keeper.register(self())
        {:ok, %{}}
      end

      @impl true
      def handle_cast(:started, state) do
        :ok = Keeper.register(self())
        {:noreply, state}
      end

      def handle_cast(:resumed, state), do: {:noreply, state}
    end
  end

  defmodule ToldSomethingDropped do
    @moduledoc "Reported: the same, but the owner drops a cast it has no clause for."

    defmodule Keeper do
      @moduledoc "Keeps its owner's registration, and tells the owner what its options name."
      use GenServer

      def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(opts) do
        GenServer.cast(
          Argus.Test.Fixtures.Kinds.AsksAgain.ToldSomethingDropped.Owner,
          Keyword.get(opts, :news, :started)
        )

        {:ok, %{}}
      end

      def register(pid), do: GenServer.call(__MODULE__, {:register, pid})

      @impl true
      def handle_call({:register, pid}, _from, registered),
        do: {:reply, :ok, Map.put(registered, pid, true)}
    end

    defmodule Owner do
      @moduledoc "Registers as it starts, and again on the one cast it has a clause for."
      use GenServer

      alias Argus.Test.Fixtures.Kinds.AsksAgain.ToldSomethingDropped.Keeper

      def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

      @impl true
      def init(_) do
        :ok = Keeper.register(self())
        {:ok, %{}}
      end

      @impl true
      def handle_cast(:started, state) do
        :ok = Keeper.register(self())
        {:noreply, state}
      end

      def handle_cast(_other, state), do: {:noreply, state}
    end
  end
end
