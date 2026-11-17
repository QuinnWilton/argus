defmodule Argus.Test.Fixtures.Kinds.ReceiveBesideHandler do
  @moduledoc """
  A server that sends itself a message its `handle_info/2` has no
  clause for, and that waits in a `receive` of its own in one request:
  for another message, for that message, and for any tuple.

  A receive in the server's own code may take the message before
  `handle_info/2` is asked, so one that could take it keeps the server
  quiet. One that waits for something else does not.
  """

  defmodule WaitsForAnother do
    @moduledoc "Reported: the receive waits for an acknowledgement, not for the message sent."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(state) do
      send(self(), {:loaded, :defaults})
      {:ok, state}
    end

    @impl true
    def handle_call({:push, peer}, _from, state) do
      ref = make_ref()
      send(peer, {:push, self(), ref})

      reply =
        receive do
          {:ack, ^ref} -> :ok
        after
          1_000 -> :timeout
        end

      {:reply, reply, state}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, state}
  end

  defmodule WaitsForIt do
    @moduledoc "Quiet: the receive has a clause for the message's tag."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(state) do
      send(self(), {:loaded, :defaults})
      {:ok, state}
    end

    @impl true
    def handle_call(:await, _from, state) do
      reply =
        receive do
          {:loaded, what} -> what
        after
          1_000 -> :timeout
        end

      {:reply, reply, state}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, state}
  end

  defmodule WaitsForAnyPair do
    @moduledoc "Quiet: the receive takes a tuple of any tag."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init(state) do
      send(self(), {:loaded, :defaults})
      {:ok, state}
    end

    @impl true
    def handle_call(:await, _from, state) do
      reply =
        receive do
          {_tag, what} -> what
        after
          1_000 -> :timeout
        end

      {:reply, reply, state}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, state}
  end
end
