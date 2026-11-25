defmodule Argus.Test.Scenarios.Shutdown do
  @moduledoc """
  Scenario classes of the shutdown analysis beside the stop of a
  monitored process `Argus.Test.Scenarios` writes itself: a server
  that traps exits, links a process, and has no clause for the exit,
  and a task that runs an external program and is killed, which
  leaves the program running.
  """

  alias Argus.Test.Scenarios

  @classes [:trap_unhandled, :orphaned_program]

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
      # Every way a callback may link the server to another process:
      # a link by name, a task awaited, a port, a socket, a file's io
      # server, code the program does not hold, a fun it is handed.
      link: [
        :spawn_link,
        :task_start_link,
        :process_link,
        :task_async,
        :task_supervisor_async,
        :port,
        :socket,
        :file,
        :unknown_code,
        :fun
      ],
      # The repair: a clause for the exit, the flag set in another
      # process, or a server that links nothing, whose only exit is
      # its parent's, which `gen_server` takes itself.
      repair: [:clause, :elsewhere, :links_nothing]
    ]
  end

  def shapes(:orphaned_program) do
    [
      # Every call the rules take to run a program through a port.
      program: [:system_cmd, :system_shell, :os_cmd, :open_port],
      kill: [:shutdown, :brutal_kill, :exit_kill],
      # The program run by the task's closure, or by a helper it calls.
      where: [:inline, :helper],
      # The repair: the task waited for, a task that runs no program,
      # or a signal whose reason is `:normal`, which stops no task.
      repair: [:waits, :pure, :signals_normal]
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

  def expectation(%{class: :orphaned_program}) do
    %{
      analysis: :shutdown,
      kind: "orphaned_os_process",
      family: "orphaned_os_process",
      # Reported where the program is run: the closure, or its helper.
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

        k.set == :helper or (k.set == :closure and not planted? and k.repair == :links_nothing) ->
          {"  def init(arg), do: {:ok, configure(arg)}\n",
           "  defp configure(arg) do\n    #{flag}\n    arg\n  end\n"}

        # A fun applied may link, so a server that links nothing sets
        # its flag by a helper called by name.
        k.set == :closure and not (not planted? and k.repair == :links_nothing) ->
          {"  def init(arg), do: {:ok, guarded(fn -> configure(arg) end)}\n",
           "  defp guarded(fun), do: fun.()\n  defp configure(arg) do\n    #{flag}\n    arg\n  end\n"}
      end

    link =
      case {k.link, not planted? and k.repair == :links_nothing} do
        {_any, true} -> "spawn(fn -> :ok end)"
        {:spawn_link, false} -> "spawn_link(fn -> :ok end)"
        {:task_start_link, false} -> "Task.start_link(fn -> :ok end)"
        {:process_link, false} -> "Process.link(spawn(fn -> :ok end))"
        {:task_async, false} -> "Task.async(fn -> :ok end)"
        {:task_supervisor_async, false} -> "Task.Supervisor.async(state, fn -> :ok end)"
        {:port, false} -> "Port.open({:spawn, \"cat\"}, [:binary])"
        {:socket, false} -> ":gen_tcp.connect(~c\"localhost\", 4000, [])"
        {:file, false} -> "File.open(\"work.log\", [:append])"
        {:unknown_code, false} -> "ScenarioLibrary.Worker.begin(state)"
        {:fun, false} -> "state.()"
      end

    clause =
      if not planted? and k.repair == :clause,
        do: "  def handle_info({:EXIT, _pid, _reason}, state), do: {:noreply, state}\n",
        else: ""

    "  use GenServer\n  @compile {:no_warn_undefined, ScenarioLibrary.Worker}\n" <>
      init <>
      Scenarios.cast_clauses(
        k,
        "  def handle_cast(:work, state) do\n#{Scenarios.pre(k)}    #{link}\n    {:noreply, state}\n  end\n"
      ) <>
      "  def handle_info(:tick, state), do: {:noreply, state}\n" <>
      clause <>
      helpers
  end

  def body(%{class: :orphaned_program} = k, planted?, _tag) do
    pure? = not planted? and k.repair == :pure

    program =
      case {k.program, pure?} do
        {_any, true} -> "Enum.sum(1..byte_size(path))"
        {:system_cmd, false} -> "System.cmd(path, [])"
        {:system_shell, false} -> "System.shell(path)"
        {:os_cmd, false} -> ":os.cmd(String.to_charlist(path))"
        {:open_port, false} -> "Port.open({:spawn_executable, path}, [:binary, :exit_status])"
      end

    {work, helper} =
      case k.where do
        :inline -> {program, ""}
        :helper -> {"convert(path)", "  defp convert(path), do: #{program}\n"}
      end

    ending =
      cond do
        not planted? and k.repair == :waits ->
          "Task.await(task, timeout)"

        not planted? and k.repair == :signals_normal ->
          "Process.exit(task.pid, :normal)\n    Task.await(task, timeout)"

        k.kill == :shutdown ->
          "Task.yield(task, timeout) || Task.shutdown(task)"

        k.kill == :brutal_kill ->
          "Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill)"

        k.kill == :exit_kill ->
          "Task.yield(task, timeout) || Process.exit(task.pid, :kill)"
      end

    "  def run(path, timeout) do\n#{Scenarios.pre(k)}    task = Task.async(fn -> #{work} end)\n    #{ending}\n  end\n" <>
      helper
  end
end
