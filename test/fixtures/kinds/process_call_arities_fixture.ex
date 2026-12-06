defmodule Argus.Test.Fixtures.Kinds.ProcessCallArities do
  @moduledoc """
  Calls on a process at the arities and under the modules their
  tables' other rows do not name: `:erlang.exit/3` and `:erlang.link/2`,
  which take options last; `PartitionSupervisor.stop/1,2,3`; a spawn
  with options and `node/1`, whose answers are never `nil`; and
  `:gen.stop/1,3`, whose failure is the stopped process's.
  """

  defmodule Worker do
    @moduledoc "A named worker its supervisor owns."
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

    @impl true
    def init(:ok), do: {:ok, nil}
  end

  defmodule Tree do
    @moduledoc "The supervisor of the worker and of the two servers that signal it."
    use Supervisor

    alias Argus.Test.Fixtures.Kinds.ProcessCallArities.{Kills, Nudges, Worker}

    def start_link(_), do: Supervisor.start_link(__MODULE__, nil)

    @impl true
    def init(nil), do: Supervisor.init([Worker, Kills, Nudges], strategy: :one_for_one)
  end

  defmodule Kills do
    @moduledoc "Reported: kills the worker its supervisor owns, with `:erlang.exit/3`."
    use GenServer

    alias Argus.Test.Fixtures.Kinds.ProcessCallArities.Worker

    def start_link(_), do: GenServer.start_link(__MODULE__, :ok)

    @impl true
    def init(:ok), do: {:ok, nil}

    @impl true
    def handle_cast(:bounce, state) do
      :erlang.exit(Process.whereis(Worker), :kill, [:priority])
      {:noreply, state}
    end
  end

  defmodule Nudges do
    @moduledoc "Quiet: the same signal with reason `:normal`, which kills nothing."
    use GenServer

    alias Argus.Test.Fixtures.Kinds.ProcessCallArities.Worker

    def start_link(_), do: GenServer.start_link(__MODULE__, :ok)

    @impl true
    def init(:ok), do: {:ok, nil}

    @impl true
    def handle_cast(:nudge, state) do
      :erlang.exit(Process.whereis(Worker), :normal, [:priority])
      {:noreply, state}
    end
  end

  defmodule Watched do
    @moduledoc "A spawn its caller links to with `:erlang.link/2` is watched; one left alone is not."

    def linked do
      pid = spawn(fn -> :ok end)
      :erlang.link(pid, [:priority])
      pid
    end

    def unwatched, do: spawn(fn -> :ok end)
  end

  defmodule TrapsLinked do
    @moduledoc """
    Reported: traps exits, links to a process it is handed with
    `:erlang.link/2`, and takes only a normal exit of it.
    """
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, :ok)

    @impl true
    def init(:ok) do
      Process.flag(:trap_exit, true)
      {:ok, []}
    end

    @impl true
    def handle_cast({:adopt, pid}, peers) do
      :erlang.link(pid, [:priority])
      {:noreply, [pid | peers]}
    end

    @impl true
    def handle_info({:EXIT, pid, :normal}, peers), do: {:noreply, List.delete(peers, pid)}
  end

  defmodule TrapsUnlinked do
    @moduledoc "Quiet: the same server, which keeps the process and links to nothing."
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, :ok)

    @impl true
    def init(:ok) do
      Process.flag(:trap_exit, true)
      {:ok, []}
    end

    @impl true
    def handle_cast({:adopt, pid}, peers), do: {:noreply, [pid | peers]}

    @impl true
    def handle_info({:EXIT, pid, :normal}, peers), do: {:noreply, List.delete(peers, pid)}
  end

  defmodule Stops do
    @moduledoc "Each stop waits on the partition supervisor it names; a count of partitions waits on none."

    def stop(name), do: PartitionSupervisor.stop(name)
    def stop(name, reason), do: PartitionSupervisor.stop(name, reason)
    def stop(name, reason, timeout), do: PartitionSupervisor.stop(name, reason, timeout)
    def partitions(name), do: PartitionSupervisor.partitions(name)
  end

  defmodule ComparedWithStarted do
    @moduledoc """
    Quiet: a lookup compared with what a spawn with options answers,
    or with a process's node, is no use of a missing name.
    """

    def by_fun?(fun),
      do: Process.spawn(fun, [:link]) == Process.whereis(:process_call_arities_a)

    def by_fun_on?(node, fun),
      do: :erlang.spawn_opt(node, fun, [:link]) == Process.whereis(:process_call_arities_b)

    def by_mfa?(module, function, arguments) do
      Process.spawn(module, function, arguments, [:link]) ==
        Process.whereis(:process_call_arities_c)
    end

    def by_mfa_on?(node, module, function, arguments) do
      :erlang.spawn_opt(node, module, function, arguments, [:link]) ==
        Process.whereis(:process_call_arities_d)
    end

    def node_of?(pid), do: node(pid) == Process.whereis(:process_call_arities_e)
  end

  defmodule ComparedWithHanded do
    @moduledoc "Reported: what the caller hands may be `nil`, as the lookup's answer may."

    def same?(pid), do: pid == Process.whereis(:process_call_arities_f)
  end

  defmodule GuardsPeer do
    @moduledoc "A catch-all around a signal, a link or a stop alone takes a peer's failure."

    def kill(pid) do
      try do
        :erlang.exit(pid, :kill, [:priority])
      catch
        _, _ -> false
      end
    end

    def link(pid) do
      try do
        :erlang.link(pid, [:priority])
      catch
        _, _ -> false
      end
    end

    def stop(server) do
      try do
        :gen.stop(server)
      catch
        _, _ -> :ok
      end
    end

    def stop(server, timeout) do
      try do
        :gen.stop(server, :normal, timeout)
      catch
        _, _ -> :ok
      end
    end
  end

  defmodule GuardsOwnWork do
    @moduledoc "Reported: the same catch-all around the stop and arithmetic of the program's own."

    def stop(server, timeout) do
      try do
        :gen.stop(server, :normal, timeout * 2)
      catch
        _, _ -> :ok
      end
    end
  end
end
