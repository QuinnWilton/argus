defmodule Argus.Test.Fixtures.SupervisionShapes do
  @moduledoc false

  defmodule EventWorker do
    @moduledoc false
    use GenServer, restart: :temporary

    def start_link(event), do: GenServer.start_link(__MODULE__, event)

    @impl true
    def init(event), do: {:ok, event, {:continue, :process}}

    @impl true
    def handle_continue(:process, event), do: {:stop, :normal, event}
  end

  defmodule PermanentConsumers do
    @moduledoc false
    # gen_stage#195: a permanent template restarts every finished child.
    use ConsumerSupervisor

    def start_link(opts), do: ConsumerSupervisor.start_link(__MODULE__, opts)

    @impl true
    def init(_opts) do
      children = [
        %{
          id: Argus.Test.Fixtures.SupervisionShapes.EventWorker,
          start: {Argus.Test.Fixtures.SupervisionShapes.EventWorker, :start_link, []},
          restart: :permanent
        }
      ]

      ConsumerSupervisor.init(children, strategy: :one_for_one)
    end
  end

  defmodule TemporaryConsumers do
    @moduledoc false
    use ConsumerSupervisor

    def start_link(opts), do: ConsumerSupervisor.start_link(__MODULE__, opts)

    @impl true
    def init(_opts) do
      children = [
        %{
          id: Argus.Test.Fixtures.SupervisionShapes.EventWorker,
          start: {Argus.Test.Fixtures.SupervisionShapes.EventWorker, :start_link, []},
          restart: :temporary
        }
      ]

      ConsumerSupervisor.init(children, strategy: :one_for_one)
    end
  end

  defmodule ShorthandConsumers do
    @moduledoc false
    # A shorthand template states no restart: EventWorker's own
    # child_spec/1 (`use GenServer, restart: :temporary`) gives it.
    use ConsumerSupervisor

    def start_link(opts), do: ConsumerSupervisor.start_link(__MODULE__, opts)

    @impl true
    def init(_opts) do
      ConsumerSupervisor.init([Argus.Test.Fixtures.SupervisionShapes.EventWorker],
        strategy: :one_for_one
      )
    end
  end

  defmodule ShorthandPermanentConsumers do
    @moduledoc false
    # A shorthand template whose module states no restart runs under the
    # default, :permanent.
    use ConsumerSupervisor

    def start_link(opts), do: ConsumerSupervisor.start_link(__MODULE__, opts)

    @impl true
    def init(_opts) do
      ConsumerSupervisor.init([{Argus.Test.Fixtures.SupervisionShapes.Conn, []}],
        strategy: :one_for_one
      )
    end
  end

  defmodule Conn do
    @moduledoc false
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(state), do: {:ok, state}
  end

  defmodule TempConn do
    @moduledoc false
    use GenServer, restart: :temporary

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(state), do: {:ok, state}
  end

  defmodule DualManager do
    @moduledoc false
    # redix#334: monitors a permanent DynamicSupervisor child and restarts
    # it on :DOWN — as does the supervisor.
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:connect, _from, state) do
      {:reply, :ok, connect(state)}
    end

    @impl true
    def handle_info({:DOWN, _ref, :process, _pid, _reason}, state) do
      {:noreply, connect(state)}
    end

    defp connect(state) do
      {:ok, pid} =
        DynamicSupervisor.start_child(
          Argus.Test.Fixtures.SupervisionShapes.ConnSup,
          {Argus.Test.Fixtures.SupervisionShapes.Conn, []}
        )

      ref = Process.monitor(pid)
      Map.put(state, ref, pid)
    end
  end

  defmodule TemporaryManager do
    @moduledoc false
    # The same shape over a :temporary child: the manager is the only authority.
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:connect, _from, state) do
      {:reply, :ok, connect(state)}
    end

    @impl true
    def handle_info({:DOWN, _ref, :process, _pid, _reason}, state) do
      {:noreply, connect(state)}
    end

    defp connect(state) do
      {:ok, pid} =
        DynamicSupervisor.start_child(
          Argus.Test.Fixtures.SupervisionShapes.ConnSup,
          {Argus.Test.Fixtures.SupervisionShapes.TempConn, []}
        )

      ref = Process.monitor(pid)
      Map.put(state, ref, pid)
    end
  end

  defmodule StatemDualManager do
    @moduledoc false
    # redix#334 as written: a gen_statem whose :info clause funnels :DOWN into
    # a restart, with the start and the monitor in separate private helpers.
    @behaviour :gen_statem

    def start_link(opts), do: :gen_statem.start_link(__MODULE__, opts, [])

    @impl true
    def callback_mode, do: :state_functions

    @impl true
    def init(data), do: {:ok, :connected, data}

    def connected({:call, from}, :connect, data) do
      {:keep_state, connect(data), [{:reply, from, :ok}]}
    end

    def connected(:info, {:DOWN, ref, :process, _pid, _reason}, data) do
      {:keep_state, handle_down(data, ref)}
    end

    defp handle_down(data, ref), do: connect(Map.delete(data, ref))

    # The monitor is of the pid the (wrapped) start returned; a helper
    # that takes an arbitrary pid would not be attributed, by design.
    defp connect(data) do
      {:ok, pid} = start_child(Map.get(data, :sup))
      Map.put(data, Process.monitor(pid), pid)
    end

    # The guard keeps the start in a helper of its own: one that only
    # forwards is read where it is called, and the start and the monitor
    # would then stand in one function.
    defp start_child(sup) when is_pid(sup) or is_atom(sup) do
      DynamicSupervisor.start_child(sup, {Argus.Test.Fixtures.SupervisionShapes.Conn, []})
    end
  end

  defmodule LateWarmup do
    @moduledoc false
    # phoenix#5981: the listener is accepting before the config it reads is written.

    def start_link(config) do
      {:ok, pid} =
        Supervisor.start_link([Argus.Test.Fixtures.SupervisionShapes.Conn],
          strategy: :one_for_one
        )

      warmup(config)
      {:ok, pid}
    end

    defp warmup(config), do: :persistent_term.put({__MODULE__, :config}, config)
  end

  defmodule EarlyWarmup do
    @moduledoc false

    def start_link(config) do
      :persistent_term.put({__MODULE__, :config}, config)
      Supervisor.start_link([Argus.Test.Fixtures.SupervisionShapes.Conn], strategy: :one_for_one)
    end
  end
end

defmodule Argus.Test.Fixtures.TeardownDeps do
  @moduledoc false
  # A transient Keeper and two permanent children that call it. Drainer
  # calls it only from terminate/2, through a helper (thousand_island's
  # ShutdownListener stopping its Listener): it does not keep running
  # against a Keeper that is gone. User calls the same helper from
  # handle_call/3 too, and does.

  defmodule Keeper do
    @moduledoc false
    use GenServer, restart: :transient

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)
    def drain, do: GenServer.call(__MODULE__, :drain)

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_call(:drain, _from, state), do: {:reply, :ok, state}
  end

  defmodule Drainer do
    @moduledoc false
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg) do
      Process.flag(:trap_exit, true)
      {:ok, arg}
    end

    @impl true
    def terminate(_reason, _state), do: drain_keeper()

    defp drain_keeper, do: Keeper.drain()
  end

  defmodule User do
    @moduledoc false
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg) do
      Process.flag(:trap_exit, true)
      {:ok, arg}
    end

    @impl true
    def handle_call(:flush, _from, state), do: {:reply, drain_keeper(), state}

    @impl true
    def terminate(_reason, _state), do: drain_keeper()

    defp drain_keeper, do: Keeper.drain()
  end

  defmodule Sup do
    @moduledoc false
    use Supervisor

    alias Argus.Test.Fixtures.TeardownDeps

    def start_link(arg), do: Supervisor.start_link(__MODULE__, arg)

    @impl true
    def init(arg) do
      Supervisor.init(
        [{TeardownDeps.Keeper, arg}, {TeardownDeps.Drainer, arg}, {TeardownDeps.User, arg}],
        strategy: :one_for_one
      )
    end
  end
end
