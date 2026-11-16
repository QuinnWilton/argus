defmodule Argus.Test.Fixtures.Kinds.WaitsThroughApply do
  @moduledoc """
  A server whose `handle_continue/2`, continued to from `init/1`, waits
  on another server. Where the continuation makes the call itself, the
  wait has a site: the call. Where it makes the call with `apply/3` on
  arguments built beforehand, no call instruction names the callee, and
  the wait is known with no site to show.
  """

  defmodule Peer do
    @moduledoc "The server waited on, with its client function."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)
    def peek(key), do: GenServer.call(__MODULE__, {:peek, key})

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_call({:peek, key}, _from, state), do: {:reply, Map.get(state, key), state}
  end

  defmodule Reads do
    @moduledoc "A helper module between a server and `Peer`."
    def fetch(key), do: Argus.Test.Fixtures.Kinds.WaitsThroughApply.Peer.peek(key)
  end

  defmodule CallsHelper do
    @moduledoc "The continuation calls the helper: the wait is at that call."
    use GenServer

    alias Argus.Test.Fixtures.Kinds.WaitsThroughApply.Reads

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(arg), do: {:ok, arg, {:continue, :load}}

    @impl true
    def handle_continue(:load, key) do
      {:noreply, Reads.fetch(key)}
    end
  end

  defmodule AppliesHelper do
    @moduledoc "The continuation applies the helper to arguments built beforehand: no site."
    use GenServer

    alias Argus.Test.Fixtures.Kinds.WaitsThroughApply.Reads

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(arg), do: {:ok, arg, {:continue, :load}}

    @impl true
    def handle_continue(:load, key) do
      args = [key]
      {:noreply, apply(Reads, :fetch, args)}
    end
  end

  defmodule AppliesClient do
    @moduledoc "The continuation applies the peer's own client function the same way: no site."
    use GenServer

    alias Argus.Test.Fixtures.Kinds.WaitsThroughApply.Peer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

    @impl true
    def init(arg), do: {:ok, arg, {:continue, :load}}

    @impl true
    def handle_continue(:load, key) do
      args = [key]
      {:noreply, apply(Peer, :peek, args)}
    end
  end
end
