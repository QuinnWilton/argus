defmodule Argus.Test.Scenarios.Shutdown do
  @moduledoc """
  Scenario classes of the shutdown analysis beside the stop of a
  monitored process `Argus.Test.Scenarios` writes itself: a server
  that traps exits, links a process, and has no clause for the exit,
  a task that runs an external program and is killed, which leaves the
  program running, and a server that does not trap exits whose
  `terminate/2` writes what outlasts it, or calls code the program
  does not hold, which a supervisor's shutdown never runs, and a
  server whose `terminate/2` waits on a sibling its supervisor has
  already stopped.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [
    :trap_unhandled,
    :orphaned_program,
    :cleanup_skipped,
    :cleanup_unclear,
    :terminate_calls_sibling
  ]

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

  def shapes(:cleanup_skipped) do
    [
      # What `terminate/2` leaves behind: a file, a row of a table the
      # server does not make, or a row of its own named table that it
      # renamed or gave an heir, and that so outlives it.
      write: [:file, :foreign_table, :renamed_table, :heir_table],
      # The write in `terminate/2`, in a helper that does it and answers
      # for itself, or in one that only forwards to it.
      where: [:inline, :helper, :forwarder],
      # The repair: the server traps exits, so `terminate/2` runs; or
      # what it writes is a row of its own named table, which goes
      # with the process whether `terminate/2` runs or not.
      repair: [:traps, :released]
    ]
  end

  def shapes(:cleanup_unclear) do
    [
      # Work of code the program does not hold, which may be cleanup:
      # in `terminate/2`, in a helper that answers for itself, or in
      # one that only forwards to it.
      where: [:inline, :helper, :forwarder],
      # The repair: the server traps exits, or `terminate/2` does
      # nothing.
      repair: [:traps, :nothing]
    ]
  end

  def shapes(:terminate_calls_sibling) do
    [
      # How `terminate/2` waits on the sibling: a call of the sibling's
      # registered name, of its API, of its API by a closure handed to
      # `Enum.each/2`, or by a capture of it.
      how: [:genserver_call, :api, :closure, :capture],
      # The wait in `terminate/2`, in a helper that answers for itself,
      # or in one that only forwards.
      where: [:inline, :helper, :forwarder],
      strategy: [:one_for_one, :rest_for_one, :one_for_all],
      # The repair: the sibling started first, and so stopped last,
      # under a supervisor that restarts no later child when it
      # crashes (under the other strategies the sibling's crash stops
      # this server while the sibling is down, and the wait is
      # reported still); the exit of a call to a stopped process
      # caught; or a cast, which waits for nothing.
      repair: [:started_first, :caught, :cast]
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

  def expectation(%{class: :cleanup_skipped}) do
    %{
      analysis: :shutdown,
      kind: "cleanup_defect/never_runs",
      family: "cleanup_defect",
      function: :any
    }
  end

  def expectation(%{class: :cleanup_unclear}) do
    %{
      analysis: :shutdown,
      kind: "cleanup_defect/unclear",
      family: "cleanup_defect",
      function: :any
    }
  end

  def expectation(%{class: :terminate_calls_sibling}) do
    %{
      analysis: :shutdown,
      kind: "teardown_touches_sibling/terminate",
      family: "teardown_touches_sibling",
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

  def body(%{class: :cleanup_skipped} = k, planted?, tag) do
    own = ":own_#{String.downcase(tag)}"
    released? = not planted? and k.repair == :released
    own? = released? or k.write in [:renamed_table, :heir_table]

    write =
      cond do
        own? -> ":ets.insert(#{own}, {:last, state})"
        k.write == :file -> "File.write!(\"last_state.bin\", state)"
        k.write == :foreign_table -> ":ets.insert(:scenario_shared_rows, {:last, state})"
      end

    {cleanup, helper} =
      case k.where do
        :inline -> {write, ""}
        :helper -> {"save(state)", "  defp save(state) do\n    #{write}\n    :saved\n  end\n"}
        :forwarder -> {"save(state)", "  defp save(state), do: #{write}\n"}
      end

    trap =
      if not planted? and k.repair == :traps, do: "    Process.flag(:trap_exit, true)\n", else: ""

    table = if own?, do: "    :ets.new(#{own}, [:named_table, :public])\n", else: ""

    # What makes the server's own table outlast it.
    work =
      cond do
        released? -> ":ok"
        k.write == :renamed_table -> ":ets.rename(#{own}, :kept_#{String.downcase(tag)})"
        k.write == :heir_table -> ":ets.setopts(#{own}, {:heir, state, nil})"
        true -> ":ok"
      end

    "  use GenServer\n" <>
      "  def init(arg) do\n#{trap}#{table}    {:ok, arg}\n  end\n" <>
      Scenarios.cast_clauses(
        k,
        "  def handle_cast(:work, state) do\n#{Scenarios.pre(k)}    #{work}\n    {:noreply, state}\n  end\n"
      ) <>
      "  def terminate(_reason, state) do\n    #{cleanup}\n    :ok\n  end\n" <>
      helper
  end

  def body(%{class: :cleanup_unclear} = k, planted?, _tag) do
    work = "ScenarioLibrary.Store.flush(state)"

    {cleanup, helper} =
      cond do
        not planted? and k.repair == :nothing ->
          {":ok", ""}

        k.where == :inline ->
          {work, ""}

        k.where == :helper ->
          {"flush(state)", "  defp flush(state) do\n    #{work}\n    :flushed\n  end\n"}

        k.where == :forwarder ->
          {"flush(state)", "  defp flush(state), do: #{work}\n"}
      end

    trap =
      if not planted? and k.repair == :traps, do: "    Process.flag(:trap_exit, true)\n", else: ""

    state = if not planted? and k.repair == :nothing, do: "_state", else: "state"

    "  use GenServer\n  @compile {:no_warn_undefined, ScenarioLibrary.Store}\n" <>
      "  def init(arg) do\n#{trap}    {:ok, arg}\n  end\n" <>
      Scenarios.cast_clauses(
        k,
        "  def handle_cast(:work, state) do\n#{Scenarios.pre(k)}    {:noreply, state}\n  end\n"
      ) <>
      "  def terminate(_reason, #{state}) do\n    #{cleanup}\n    :ok\n  end\n" <>
      helper
  end

  def body(%{class: :terminate_calls_sibling} = k, planted?, _tag) do
    cast? = not planted? and k.repair == :cast
    caught? = not planted? and k.repair == :caught
    request = if cast?, do: "cast", else: "call"

    wait =
      case k.how do
        :genserver_call -> "GenServer.#{request}(Store, :flush)"
        :api -> "Store.flush()"
        :closure -> "Enum.each([:first, :second], fn _part -> Store.flush() end)"
        :capture -> "Enum.each([:first, :second], &Store.forget/1)"
      end

    wait =
      if caught?,
        do: "try do\n      #{wait}\n    catch\n      :exit, _reason -> :ok\n    end",
        else: wait

    {teardown, helper} =
      case k.where do
        :inline ->
          {wait, ""}

        :helper ->
          {"flush_all()", "    defp flush_all do\n    #{wait}\n    :flushed\n    end\n"}

        :forwarder when k.how == :genserver_call and not caught? ->
          {"flush_all()", "    defp flush_all, do: #{wait}\n"}

        # Only a lone call forwards: the other waits stand in a helper
        # that does no more than make them.
        :forwarder ->
          {"flush_all()", "    defp flush_all do\n    #{wait}\n    end\n"}
      end

    started_first? = not planted? and k.repair == :started_first
    children = if started_first?, do: "[Store, Worker]", else: "[Worker, Store]"
    strategy = if started_first?, do: :one_for_one, else: k.strategy

    """
      defmodule Store do
        @moduledoc false
        use GenServer
        def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)
        def flush, do: GenServer.#{request}(__MODULE__, :flush)
        def forget(part), do: GenServer.#{request}(__MODULE__, {:forget, part})
        def init(arg), do: {:ok, arg}
        def handle_call(_request, _from, state), do: {:reply, :ok, state}
        def handle_cast(_request, state), do: {:noreply, state}
      end

      defmodule Worker do
        @moduledoc false
        use GenServer
        def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

        def init(arg) do
          Process.flag(:trap_exit, true)
          {:ok, arg}
        end

        def handle_cast(:work, state) do
    #{Scenarios.pre(k)}      {:noreply, state}
        end

        def terminate(_reason, _state) do
        #{teardown}
          :ok
        end
    #{helper}
      end

      use Supervisor
      def start_link(arg), do: Supervisor.start_link(__MODULE__, arg, name: __MODULE__)
      def init(_arg), do: Supervisor.init(#{children}, strategy: :#{strategy})
    """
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
