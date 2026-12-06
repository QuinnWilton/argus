defmodule Argus.Test.Fixtures.Kinds.ClasslessCatch do
  @moduledoc """
  Handlers whose clauses name a reason and test no class (`catch _kind,
  {:noproc, _}`, Erlang's `catch _:{noproc, _}`). Such a clause takes the
  reason of every class, so each rule that asks what a handler of exits
  or of errors names is answered by it: beside each module is the nearest
  one the handler does not make quiet, or does not make reported.
  """

  defmodule NilUse do
    @moduledoc "Reported: nothing takes the badarg a lookup's nil raises where it is used."
    def memory do
      {:memory, bytes} = Process.info(Process.whereis(:kinds_classless_metrics), :memory)
      bytes
    end
  end

  defmodule NilUseCaught do
    @moduledoc "Quiet: a clause of no class names `:badarg`."
    def memory do
      {:memory, bytes} = Process.info(Process.whereis(:kinds_classless_metrics), :memory)
      bytes
    catch
      _kind, :badarg -> 0
    end
  end

  defmodule Claim do
    @moduledoc "Reported: a name looked up and then registered, the loser's badarg untaken."
    def claim(name) do
      if Process.whereis(name) == nil do
        Process.register(self(), name)
      end
    end
  end

  defmodule ClaimCaught do
    @moduledoc "Quiet: a clause of no class takes the loser's `:badarg`."
    def claim(name) do
      if Process.whereis(name) == nil do
        Process.register(self(), name)
      end
    catch
      _kind, :badarg -> :theirs
    end
  end

  defmodule PeerNoprocAlone do
    @moduledoc """
    Reported: the clause takes `{:noproc, _}`, an exit as much as anything,
    and no stop the peer makes itself.
    """
    use GenServer

    def start_link(parent), do: GenServer.start_link(__MODULE__, parent)

    @impl true
    def init(parent), do: {:ok, parent}

    @impl true
    def handle_info(:sync, parent) do
      _ = sync_with_parent(parent)
      {:noreply, parent}
    end

    defp sync_with_parent(parent) do
      GenServer.call(parent, {:child_mount, self()})
    catch
      _kind, {:noproc, _} -> {:error, :noproc}
    end
  end

  defmodule PeerNoprocAndNormal do
    @moduledoc "Quiet: a second clause of no class takes the peer's normal stop."
    use GenServer

    def start_link(parent), do: GenServer.start_link(__MODULE__, parent)

    @impl true
    def init(parent), do: {:ok, parent}

    @impl true
    def handle_info(:sync, parent) do
      _ = sync_with_parent(parent)
      {:noreply, parent}
    end

    defp sync_with_parent(parent) do
      GenServer.call(parent, {:child_mount, self()})
    catch
      _kind, {:noproc, _} -> {:error, :noproc}
      _kind, {:normal, _} -> {:error, :parent_stopped}
    end
  end

  defmodule Farewell do
    @moduledoc """
    Reported: a watchman calls a later sibling from `terminate/2`, with
    nothing around the call.
    """

    defmodule Sup do
      @moduledoc false
      use Supervisor

      def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(_opts) do
        alias Argus.Test.Fixtures.Kinds.ClasslessCatch.Farewell
        Supervisor.init([Farewell.Watchman, Farewell.Ledger], strategy: :one_for_one)
      end
    end

    defmodule Ledger do
      @moduledoc false
      use GenServer

      def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(opts), do: {:ok, opts}

      @impl true
      def handle_call({:stopping, _reason}, _from, state), do: {:reply, :ok, state}
    end

    defmodule Watchman do
      @moduledoc false
      use GenServer

      def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(opts) do
        Process.flag(:trap_exit, true)
        {:ok, opts}
      end

      @impl true
      def terminate(reason, _state) do
        GenServer.call(
          Argus.Test.Fixtures.Kinds.ClasslessCatch.Farewell.Ledger,
          {:stopping, reason}
        )
      end
    end
  end

  defmodule FarewellCaught do
    @moduledoc "Quiet: a clause of no class takes the `{:noproc, _}` the sibling's absence exits with."

    defmodule Sup do
      @moduledoc false
      use Supervisor

      def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(_opts) do
        alias Argus.Test.Fixtures.Kinds.ClasslessCatch.FarewellCaught
        Supervisor.init([FarewellCaught.Watchman, FarewellCaught.Ledger], strategy: :one_for_one)
      end
    end

    defmodule Ledger do
      @moduledoc false
      use GenServer

      def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(opts), do: {:ok, opts}

      @impl true
      def handle_call({:stopping, _reason}, _from, state), do: {:reply, :ok, state}
    end

    defmodule Watchman do
      @moduledoc false
      use GenServer

      def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(opts) do
        Process.flag(:trap_exit, true)
        {:ok, opts}
      end

      @impl true
      def terminate(reason, _state) do
        try do
          GenServer.call(
            Argus.Test.Fixtures.Kinds.ClasslessCatch.FarewellCaught.Ledger,
            {:stopping, reason}
          )
        catch
          _kind, {:noproc, _} -> :ok
        end
      end
    end
  end

  defmodule RemoteUnwrapped do
    @moduledoc """
    Reported: the clause of no class unwraps the remote exception and has
    no clause for a transport failure, which reaches the `case`.
    """
    def get(node, key) do
      try do
        :erpc.call(node, :ets, :lookup, [:kinds_classless_cache, key])
      catch
        _kind, reason ->
          case reason do
            {:exception, r, _stack} -> {:error, r}
          end
      end
    end
  end

  defmodule RemoteTransportTaken do
    @moduledoc "Quiet: a clause of no class takes `{:erpc, _}` first."
    def get(node, key) do
      try do
        :erpc.call(node, :ets, :lookup, [:kinds_classless_cache, key])
      catch
        _kind, {:erpc, reason} ->
          {:error, {:node_down, reason}}

        _kind, reason ->
          case reason do
            {:exception, r, _stack} -> {:error, r}
          end
      end
    end
  end
end
