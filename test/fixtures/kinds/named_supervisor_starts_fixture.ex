defmodule Argus.Test.Fixtures.Kinds.NamedSupervisorStarts do
  @moduledoc """
  Starts the name tables' other rows do not name:
  `:supervisor.start_child/2`, which creates a child as Elixir's
  `Supervisor.start_child/2` does, and `DynamicSupervisor.start_link/1,3`,
  whose options hold a name. Each follows a lookup that found nothing,
  in every caller's process.
  """

  defmodule LooksUpThenAddsChild do
    @moduledoc "Reported: a lookup in a registry, then `:supervisor.start_child/2`."
    def get_or_start(key) do
      case Registry.lookup(NamedSupervisorStarts.Registry, key) do
        [{pid, _}] -> {:ok, pid}
        [] -> :supervisor.start_child(NamedSupervisorStarts.Workers, [key])
      end
    end
  end

  defmodule AddsChild do
    @moduledoc "Quiet: the same start with no lookup before it."
    def start(key), do: :supervisor.start_child(NamedSupervisorStarts.Workers, [key])
  end

  defmodule PoolByModule do
    @moduledoc "Reported: a lookup of the name `DynamicSupervisor.start_link/3` then claims."
    use DynamicSupervisor

    def ensure do
      case Process.whereis(__MODULE__) do
        nil ->
          {:ok, pid} =
            DynamicSupervisor.start_link(__MODULE__, [], name: __MODULE__)

          pid

        pid ->
          pid
      end
    end

    @impl true
    def init(_arg), do: DynamicSupervisor.init(strategy: :one_for_one)
  end

  defmodule PoolByOptions do
    @moduledoc "Reported: the same with `DynamicSupervisor.start_link/1`, whose one argument is the options."
    def ensure do
      case Process.whereis(__MODULE__) do
        nil ->
          {:ok, pid} =
            DynamicSupervisor.start_link(
              name: __MODULE__,
              strategy: :one_for_one
            )

          pid

        pid ->
          pid
      end
    end
  end

  defmodule PoolUnderAnotherName do
    @moduledoc "Quiet: the name looked up is not the name the start claims."
    use DynamicSupervisor

    def ensure do
      case Process.whereis(:named_supervisor_starts_other) do
        nil ->
          {:ok, pid} =
            DynamicSupervisor.start_link(__MODULE__, [], name: __MODULE__)

          pid

        pid ->
          pid
      end
    end

    @impl true
    def init(_arg), do: DynamicSupervisor.init(strategy: :one_for_one)
  end

  defmodule ChildrenUnderName do
    @moduledoc "Reported: a lookup of the name a supervisor of a list of children then claims."
    def ensure(children) do
      case Process.whereis(__MODULE__) do
        nil -> Supervisor.start_link(children, name: __MODULE__)
        pid -> {:ok, pid}
      end
    end
  end

  defmodule ModuleWithNamedArgument do
    @moduledoc """
    Quiet: the callback module is first, so the second argument is its
    init argument, and the `name:` in it names no process.
    """
    use Supervisor

    def ensure do
      case Process.whereis(:named_supervisor_starts_argument) do
        nil -> Supervisor.start_link(__MODULE__, name: :named_supervisor_starts_argument)
        pid -> {:ok, pid}
      end
    end

    @impl true
    def init(_arg), do: Supervisor.init([], strategy: :one_for_one)
  end
end
