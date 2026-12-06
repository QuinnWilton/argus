defmodule Argus.Test.Fixtures.Kinds.TimerApplyFuns do
  @moduledoc """
  A fun handed to `:timer.apply_after/2,3`, `:timer.apply_interval/2,3`
  or `:timer.apply_repeatedly/2,3` runs in a process of its own when
  the timer fires, not in the process that arms the timer.

  Each counting server reads a row and writes it back in one callback,
  which is safe while the server is the table's only writer: the fun
  its timer runs writes the row too, from another process. And a flag
  a timer's fun sets is the timer's process's, not the server's.
  """

  defmodule After do
    @moduledoc "Reported: the fun `:timer.apply_after/2` runs resets the count the server bumps."
    use GenServer
    @table __MODULE__

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(arg) do
      :ets.new(@table, [:named_table, :public])
      _ = :timer.apply_after(1000, fn -> :ets.insert(@table, {:count, 0}) end)
      {:ok, arg}
    end

    @impl true
    def handle_call(:bump, _from, state) do
      case :ets.lookup(@table, :count) do
        [{:count, n}] -> :ets.insert(@table, {:count, n + 1})
        [] -> :ets.insert(@table, {:count, 1})
      end

      {:reply, :ok, state}
    end
  end

  defmodule AfterWithArguments do
    @moduledoc "Reported: the fun `:timer.apply_after/3` runs resets the count the server bumps."
    use GenServer
    @table __MODULE__

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(arg) do
      :ets.new(@table, [:named_table, :public])
      _ = :timer.apply_after(1000, fn count -> :ets.insert(@table, {:count, count}) end, [0])
      {:ok, arg}
    end

    @impl true
    def handle_call(:bump, _from, state) do
      case :ets.lookup(@table, :count) do
        [{:count, n}] -> :ets.insert(@table, {:count, n + 1})
        [] -> :ets.insert(@table, {:count, 1})
      end

      {:reply, :ok, state}
    end
  end

  defmodule Interval do
    @moduledoc "Reported: the fun `:timer.apply_interval/2` runs resets the count the server bumps."
    use GenServer
    @table __MODULE__

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(arg) do
      :ets.new(@table, [:named_table, :public])
      _ = :timer.apply_interval(1000, fn -> :ets.insert(@table, {:count, 0}) end)
      {:ok, arg}
    end

    @impl true
    def handle_call(:bump, _from, state) do
      case :ets.lookup(@table, :count) do
        [{:count, n}] -> :ets.insert(@table, {:count, n + 1})
        [] -> :ets.insert(@table, {:count, 1})
      end

      {:reply, :ok, state}
    end
  end

  defmodule IntervalWithArguments do
    @moduledoc "Reported: the fun `:timer.apply_interval/3` runs resets the count the server bumps."
    use GenServer
    @table __MODULE__

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(arg) do
      :ets.new(@table, [:named_table, :public])
      _ = :timer.apply_interval(1000, fn count -> :ets.insert(@table, {:count, count}) end, [0])
      {:ok, arg}
    end

    @impl true
    def handle_call(:bump, _from, state) do
      case :ets.lookup(@table, :count) do
        [{:count, n}] -> :ets.insert(@table, {:count, n + 1})
        [] -> :ets.insert(@table, {:count, 1})
      end

      {:reply, :ok, state}
    end
  end

  defmodule Repeatedly do
    @moduledoc "Reported: the fun `:timer.apply_repeatedly/2` runs resets the count the server bumps."
    use GenServer
    @table __MODULE__

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(arg) do
      :ets.new(@table, [:named_table, :public])
      _ = :timer.apply_repeatedly(1000, fn -> :ets.insert(@table, {:count, 0}) end)
      {:ok, arg}
    end

    @impl true
    def handle_call(:bump, _from, state) do
      case :ets.lookup(@table, :count) do
        [{:count, n}] -> :ets.insert(@table, {:count, n + 1})
        [] -> :ets.insert(@table, {:count, 1})
      end

      {:reply, :ok, state}
    end
  end

  defmodule RepeatedlyWithArguments do
    @moduledoc "Reported: the fun `:timer.apply_repeatedly/3` runs resets the count the server bumps."
    use GenServer
    @table __MODULE__

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(arg) do
      :ets.new(@table, [:named_table, :public])
      _ = :timer.apply_repeatedly(1000, fn count -> :ets.insert(@table, {:count, count}) end, [0])
      {:ok, arg}
    end

    @impl true
    def handle_call(:bump, _from, state) do
      case :ets.lookup(@table, :count) do
        [{:count, n}] -> :ets.insert(@table, {:count, n + 1})
        [] -> :ets.insert(@table, {:count, 1})
      end

      {:reply, :ok, state}
    end
  end

  defmodule Timed do
    @moduledoc "Quiet: `:timer.tc/1` runs its fun in the caller, so the server is the only writer."
    use GenServer
    @table __MODULE__

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(arg) do
      :ets.new(@table, [:named_table, :public])
      _ = :timer.tc(fn -> :ets.insert(@table, {:count, 0}) end)
      {:ok, arg}
    end

    @impl true
    def handle_call(:bump, _from, state) do
      case :ets.lookup(@table, :count) do
        [{:count, n}] -> :ets.insert(@table, {:count, n + 1})
        [] -> :ets.insert(@table, {:count, 1})
      end

      {:reply, :ok, state}
    end
  end

  defmodule TrapsInTimer do
    @moduledoc """
    Quiet: the flag is set in the timer's process. The server links a
    worker and has no clause for an exit, and does not trap.
    """
    use GenServer

    @impl true
    def init(arg) do
      _ = :timer.apply_after(10, fn -> configure(arg) end)
      {:ok, arg}
    end

    @impl true
    def handle_cast(:work, state) do
      spawn_link(fn -> :ok end)
      {:noreply, state}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, state}

    defp configure(arg) do
      Process.flag(:trap_exit, true)
      arg
    end
  end

  defmodule TrapsInCaller do
    @moduledoc "Reported: `:timer.tc/1` runs the same fun on `init/1`'s stack, so the server traps."
    use GenServer

    @impl true
    def init(arg) do
      _ = :timer.tc(fn -> configure(arg) end)
      {:ok, arg}
    end

    @impl true
    def handle_cast(:work, state) do
      spawn_link(fn -> :ok end)
      {:noreply, state}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, state}

    defp configure(arg) do
      Process.flag(:trap_exit, true)
      arg
    end
  end

  defmodule WaitsInTimer do
    @moduledoc "Quiet: the receive with no timeout is the timer's process's, and holds up no callback."
    use GenServer

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_cast(:arm, state) do
      _ =
        :timer.apply_after(100, fn ->
          receive do
            :never -> :ok
          end
        end)

      {:noreply, state}
    end
  end

  defmodule WaitsInCaller do
    @moduledoc "Reported: `:timer.tc/1` runs the same receive in `handle_cast/2`."
    use GenServer

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_cast(:arm, state) do
      _ =
        :timer.tc(fn ->
          receive do
            :never -> :ok
          end
        end)

      {:noreply, state}
    end
  end
end
