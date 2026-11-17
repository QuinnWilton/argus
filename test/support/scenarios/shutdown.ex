defmodule Argus.Test.Scenarios.Shutdown do
  @moduledoc """
  Scenario classes of the shutdown analysis beside the stop of a
  monitored process `Argus.Test.Scenarios` writes itself: a server
  that traps exits, links a process, and has no clause for the exit.
  """

  alias Argus.Test.Scenarios

  @classes [:trap_unhandled]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:trap_unhandled) do
    [
      flag: [:process_flag, :erlang_process_flag],
      # The flag set by `init/1`, by a helper it calls, or by a closure
      # it builds and a helper applies.
      set: [:init, :helper, :closure],
      link: [:spawn_link, :task_start_link, :process_link],
      # The repair: a clause for the exit, or the flag set in another
      # process.
      repair: [:clause, :elsewhere]
    ]
  end

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :trap_unhandled}) do
    %{
      analysis: :shutdown,
      kind: "unhandled_exit_signal/no_exit_clause",
      family: "unhandled_exit_signal",
      function: :any
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(%{class: :trap_unhandled} = k, planted?, _tag) do
    flag =
      case k.flag do
        :process_flag -> "Process.flag(:trap_exit, true)"
        :erlang_process_flag -> ":erlang.process_flag(:trap_exit, true)"
      end

    elsewhere? = not planted? and k.repair == :elsewhere

    {init, helpers} =
      cond do
        elsewhere? ->
          {"  def init(arg) do\n    spawn(fn -> configure(arg) end)\n    {:ok, arg}\n  end\n",
           "  defp configure(arg) do\n    #{flag}\n    arg\n  end\n"}

        k.set == :init ->
          {"  def init(arg) do\n    #{flag}\n    {:ok, arg}\n  end\n", ""}

        k.set == :helper ->
          {"  def init(arg), do: {:ok, configure(arg)}\n",
           "  defp configure(arg) do\n    #{flag}\n    arg\n  end\n"}

        k.set == :closure ->
          {"  def init(arg), do: {:ok, guarded(fn -> configure(arg) end)}\n",
           "  defp guarded(fun), do: fun.()\n  defp configure(arg) do\n    #{flag}\n    arg\n  end\n"}
      end

    link =
      case k.link do
        :spawn_link -> "spawn_link(fn -> :ok end)"
        :task_start_link -> "Task.start_link(fn -> :ok end)"
        :process_link -> "Process.link(spawn(fn -> :ok end))"
      end

    clause =
      if not planted? and k.repair == :clause,
        do: "  def handle_info({:EXIT, _pid, _reason}, state), do: {:noreply, state}\n",
        else: ""

    "  use GenServer\n" <>
      init <>
      Scenarios.cast_clauses(
        k,
        "  def handle_cast(:work, state) do\n#{Scenarios.pre(k)}    #{link}\n    {:noreply, state}\n  end\n"
      ) <>
      "  def handle_info(:tick, state), do: {:noreply, state}\n" <>
      clause <>
      helpers
  end
end
