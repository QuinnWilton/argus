defmodule Argus.Test.Fixtures.Kinds.RequestSentAhead do
  @moduledoc """
  A server with a `handle_call/3` clause that starts a task, and a
  client API that asks for another clause with `GenServer.call/2`. The
  clause that starts the task is asked for by `:gen_server.send_request/2`
  in one module, and by nothing in view in the other.

  A clause no request in the program enters starts nothing. A request
  sent ahead of its answer enters a clause as a call does, and the
  model of requests does not read its message: it may be for any
  clause of the server it names.
  """

  defmodule AskedBySendRequest do
    @moduledoc "The task is started: the clause is asked for by a request sent ahead."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
    def status, do: GenServer.call(__MODULE__, :status)
    def load(key), do: :gen_server.send_request(__MODULE__, {:load, key})

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:status, _from, state), do: {:reply, state, state}

    def handle_call({:load, key}, _from, state) do
      Task.start(fn -> send(__MODULE__, {:loaded, key}) end)
      {:reply, :ok, state}
    end
  end

  defmodule AskedByNothing do
    @moduledoc "The task is not started: no request in view asks for its clause."

    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
    def status, do: GenServer.call(__MODULE__, :status)

    @impl true
    def init(state), do: {:ok, state}

    @impl true
    def handle_call(:status, _from, state), do: {:reply, state, state}

    def handle_call({:load, key}, _from, state) do
      Task.start(fn -> send(__MODULE__, {:loaded, key}) end)
      {:reply, :ok, state}
    end
  end
end
