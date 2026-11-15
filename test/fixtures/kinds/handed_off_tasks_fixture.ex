defmodule Argus.Test.Fixtures.Kinds.HandedOffTasks do
  @moduledoc """
  A LiveView that starts a task under a pool and does not wait for it.
  Distilled from aprs.me, whose broadcast pool is a named child of a
  supervisor nested under the application's own.

  A connection's process hands such work off on purpose when the pool
  stops with the program; a pool in a tree no application of the
  program roots goes on running the program's code after its services
  stopped.
  """

  defmodule App do
    @moduledoc "The program's application: its root lists the services' supervisor."
    use Application

    @impl true
    def start(_type, _args) do
      Supervisor.start_link([Argus.Test.Fixtures.Kinds.HandedOffTasks.Services],
        strategy: :one_for_one
      )
    end
  end

  defmodule Services do
    @moduledoc "A supervisor under the application's root, whose child spec names the pool."
    use Supervisor

    def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(_opts) do
      children = [{Task.Supervisor, name: Argus.Test.Fixtures.Kinds.HandedOffTasks.Pool}]
      Supervisor.init(children, strategy: :one_for_one)
    end
  end

  defmodule LibraryTree do
    @moduledoc "A tree no application of the program roots, with a pool of its own."
    use Supervisor

    def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

    @impl true
    def init(_opts) do
      children = [{Task.Supervisor, name: Argus.Test.Fixtures.Kinds.HandedOffTasks.LibraryPool}]
      Supervisor.init(children, strategy: :one_for_one)
    end
  end

  defmodule SavesUnderOwnPool do
    @moduledoc "Quiet: the task goes under the pool the application's tree names."
    @behaviour Phoenix.LiveView

    def handle_event("save", params, socket) do
      Task.Supervisor.start_child(Argus.Test.Fixtures.Kinds.HandedOffTasks.Pool, fn ->
        Application.put_env(:argus_fixture, :saved, params)
      end)

      {:noreply, socket}
    end
  end

  defmodule SavesUnderLibraryPool do
    @moduledoc "Reported: the same task under the pool of the tree no application roots."
    @behaviour Phoenix.LiveView

    def handle_event("save", params, socket) do
      Task.Supervisor.start_child(Argus.Test.Fixtures.Kinds.HandedOffTasks.LibraryPool, fn ->
        Application.put_env(:argus_fixture, :saved, params)
      end)

      {:noreply, socket}
    end
  end
end
