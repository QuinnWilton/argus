defmodule Argus.Test.Fixtures.HubBehaviour do
  @moduledoc """
  One process that every implementation of a behaviour is handed: the
  shape of a hub object. A store is started once and its pid goes to
  each handler's callback, so most of the program's variables hold the
  one process (`Argus.Rules.Clientlib.HubObjects`).
  """

  defmodule Handler do
    @moduledoc "What a handler is: it is handed the store and an event."
    @callback handle(store :: pid(), event :: term()) :: term()
  end

  defmodule Store do
    @moduledoc "The process every handler is handed."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_call(request, _from, state), do: {:reply, request, state}
  end

  defmodule Audit do
    @moduledoc "A handler that asks the store."
    @behaviour Argus.Test.Fixtures.HubBehaviour.Handler

    @impl true
    def handle(store, event), do: GenServer.call(store, {:audit, event})
  end

  defmodule Index do
    @moduledoc "A handler that asks the store through a helper of its own."
    @behaviour Argus.Test.Fixtures.HubBehaviour.Handler

    @impl true
    def handle(store, event), do: put(store, event)

    defp put(store, event), do: GenServer.call(store, {:index, event})
  end

  defmodule Notify do
    @moduledoc "A handler that asks the store twice."
    @behaviour Argus.Test.Fixtures.HubBehaviour.Handler

    @impl true
    def handle(store, event) do
      GenServer.call(store, {:seen, event})
      GenServer.call(store, {:notify, event})
    end
  end

  defmodule Dispatch do
    @moduledoc "Starts the store and hands it to each handler in turn."
    alias Argus.Test.Fixtures.HubBehaviour.{Audit, Index, Notify, Store}

    def run(event) do
      {:ok, store} = Store.start_link(:ok)
      Audit.handle(store, event)
      Index.handle(store, event)
      Notify.handle(store, event)
    end
  end

  @doc "The fixture's modules."
  @spec modules() :: [module()]
  def modules, do: [Handler, Store, Audit, Index, Notify, Dispatch]
end
