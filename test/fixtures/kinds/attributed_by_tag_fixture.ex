defmodule Argus.Test.Fixtures.Kinds.AttributedByTag do
  @moduledoc """
  A synchronous call to a pid the code does not name, whose request
  only one server in the program has a clause for: the call is put down
  to that server by its tag. The servers below reach such a call from
  `handle_call/3` through a helper (which takes the pid first, or last,
  or asks one of two requests), through a closure, and through a task
  they await; one makes it in `init/1`.
  """

  defmodule Store do
    @moduledoc "The one server with a clause for `{:fetch_row, key}`."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_call({:fetch_row, key}, _from, rows), do: {:reply, Map.get(rows, key), rows}
  end

  defmodule ThroughHelper do
    @moduledoc "`handle_call/3` calls a helper that asks the pid."
    use GenServer

    def start_link(store), do: GenServer.start_link(__MODULE__, store)

    @impl true
    def init(store), do: {:ok, store}

    @impl true
    def handle_call({:read, key}, _from, store), do: {:reply, read(store, key), store}

    defp read(store, key), do: GenServer.call(store, {:fetch_row, key})
  end

  defmodule ThroughClosure do
    @moduledoc "`handle_call/3` hands `:timer.tc/1` a closure that asks the pid."
    use GenServer

    def start_link(store), do: GenServer.start_link(__MODULE__, store)

    @impl true
    def init(store), do: {:ok, store}

    @impl true
    def handle_call({:read, key}, _from, store) do
      {_micros, row} = :timer.tc(fn -> GenServer.call(store, {:fetch_row, key}) end)
      {:reply, row, store}
    end
  end

  defmodule ThroughElementClosure do
    @moduledoc """
    `handle_call/3` hands `Enum.map/2` a closure that asks the pid for
    each key: the request is built from the closure's own argument.
    """
    use GenServer

    def start_link(store), do: GenServer.start_link(__MODULE__, store)

    @impl true
    def init(store), do: {:ok, store}

    @impl true
    def handle_call({:read_all, keys}, _from, store) do
      {:reply, Enum.map(keys, fn key -> GenServer.call(store, {:fetch_row, key}) end), store}
    end
  end

  defmodule ThroughHelperKeyFirst do
    @moduledoc """
    `handle_call/3` calls a helper that takes the key before the pid: the
    compiler builds the request first and swaps it into its place.
    """
    use GenServer

    def start_link(store), do: GenServer.start_link(__MODULE__, store)

    @impl true
    def init(store), do: {:ok, store}

    @impl true
    def handle_call({:read, key}, _from, store), do: {:reply, read(key, store), store}

    defp read(key, store), do: GenServer.call(store, {:fetch_row, key})
  end

  defmodule ThroughHelperOnTwoPaths do
    @moduledoc """
    `handle_call/3` calls a helper that asks the pid one of two requests:
    no one term is its request, and the store has a clause for one.
    """
    use GenServer

    def start_link(store), do: GenServer.start_link(__MODULE__, store)

    @impl true
    def init(store), do: {:ok, store}

    @impl true
    def handle_call({:read, key, whole?}, _from, store),
      do: {:reply, read(store, key, whole?), store}

    defp read(store, key, whole?) do
      request = if whole?, do: {:fetch_all, key}, else: {:fetch_row, key}
      GenServer.call(store, request)
    end
  end

  defmodule ThroughAwaitedTask do
    @moduledoc "`handle_call/3` awaits a task whose function asks the pid."
    use GenServer

    def start_link(store), do: GenServer.start_link(__MODULE__, store)

    @impl true
    def init(store), do: {:ok, store}

    @impl true
    def handle_call({:read, key}, _from, store) do
      task = Task.async(fn -> GenServer.call(store, {:fetch_row, key}) end)
      {:reply, Task.await(task), store}
    end
  end

  defmodule ThroughDetachedTask do
    @moduledoc "Beside it: the task is started and not awaited, so the handler does not wait on the store."
    use GenServer

    def start_link(store), do: GenServer.start_link(__MODULE__, store)

    @impl true
    def init(store), do: {:ok, store}

    @impl true
    def handle_call({:read, key}, _from, store) do
      Task.start(fn -> GenServer.call(store, {:fetch_row, key}) end)
      {:reply, :started, store}
    end
  end

  defmodule AsksInInit do
    @moduledoc "`init/1` asks the pid before it answers."
    use GenServer

    def start_link(store), do: GenServer.start_link(__MODULE__, store)

    @impl true
    def init(store), do: {:ok, {store, GenServer.call(store, {:fetch_row, :first})}}

    @impl true
    def handle_call(:first, _from, {_store, row} = state), do: {:reply, row, state}
  end

  defmodule AsksAnotherTag do
    @moduledoc "Beside it: a request no server in view has a clause for names no server."
    use GenServer

    def start_link(store), do: GenServer.start_link(__MODULE__, store)

    @impl true
    def init(store), do: {:ok, store}

    @impl true
    def handle_call({:read, key}, _from, store), do: {:reply, read(store, key), store}

    defp read(store, key), do: GenServer.call(store, {:fetch_cell, key})
  end
end
