defmodule Argus.Test.Fixtures.Kinds.LateConfig do
  @moduledoc """
  A function that starts a supervision tree and writes the application
  environment itself: after the start, when the children may already
  have read it, or before.
  """

  defmodule Child do
    @moduledoc "A child that reads the environment as it starts."
    use GenServer

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(_arg), do: {:ok, Application.get_env(:late_config, :limits)}
  end

  defmodule EnvAfterStart do
    @moduledoc "Reported: `Application.put_env/3` after the tree has started."
    def start_link(limits) do
      {:ok, pid} = Supervisor.start_link([Child], strategy: :one_for_one)
      Application.put_env(:late_config, :limits, limits)
      {:ok, pid}
    end
  end

  defmodule AllEnvAfterStart do
    @moduledoc "Reported: `Application.put_all_env/1` after the tree has started."
    def start_link(limits) do
      {:ok, pid} = Supervisor.start_link([Child], strategy: :one_for_one)
      Application.put_all_env(late_config: [limits: limits])
      {:ok, pid}
    end
  end

  defmodule EnvBeforeStart do
    @moduledoc "Quiet: the environment is written before the tree starts."
    def start_link(limits) do
      Application.put_env(:late_config, :limits, limits)
      Supervisor.start_link([Child], strategy: :one_for_one)
    end
  end

  defmodule ReadAfterStart do
    @moduledoc "Quiet: after the start the environment is only read."
    def start_link(_limits) do
      {:ok, pid} = Supervisor.start_link([Child], strategy: :one_for_one)
      {:ok, pid, Application.get_env(:late_config, :limits)}
    end
  end
end
