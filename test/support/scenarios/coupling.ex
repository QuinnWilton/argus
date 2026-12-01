defmodule Argus.Test.Scenarios.Coupling do
  @moduledoc """
  Scenario classes of the coupling analysis: a server that keeps the
  pid of a sibling a restart replaces, a permanent child that depends
  on a sibling that may not come back, a child restarted by its
  supervisor and by the process that monitors it, a registration made
  once with a sibling whose restart forgets it, and tasks started
  under an earlier sibling that their owner's restart leaves running.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [
    :sibling_pid_kept,
    :sibling_not_restarted,
    :restarted_twice,
    :registration_lost,
    :tasks_outlive_owner
  ]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:sibling_pid_kept) do
    [
      lookup: [:process_whereis, :erlang_whereis],
      # The sibling's name: its module's, an atom its own start
      # registers, or one its child spec hands a library's process.
      name: [:module, :atom, :spec],
      use: [:call, :cast],
      # The kept pid used by the handler, or by a helper handed it: one
      # that only makes the call, or one with work of its own.
      where: [:inline, :helper, :helper_works],
      # The repair: a supervisor that restarts the two together, or
      # the name kept and looked up at each use.
      repair: [:rest_for_one, :one_for_all, :name_kept]
    ]
  end

  def shapes(:sibling_not_restarted) do
    [
      restart: [:transient, :temporary],
      # The policy said by the sibling's `use`, or by the supervisor's
      # child spec.
      said: [:use, :spec],
      use: [:call, :cast],
      # The repair: a sibling that is restarted, or a client that
      # depends on nothing.
      repair: [:permanent, :independent]
    ]
  end

  def shapes(:restarted_twice) do
    [
      monitor: [:process_monitor, :erlang_monitor],
      # The start and the monitor in a helper the handler shares with
      # `init/1`, or spelled in each.
      where: [:helper, :inline],
      spec: [:tuple, :module],
      # The repair: a child its supervisor does not restart, or a
      # handler that only forgets the child.
      repair: [:temporary, :forgets]
    ]
  end

  def shapes(:registration_lost) do
    [
      # How the keeper keeps what joined: a monitor, a row of a table,
      # the process dictionary, its state.
      kept: [:monitor, :table, :dictionary, :state],
      # The keeping in the request's clause, or in a helper it calls, of
      # either shape.
      where: [:clause, :helper, :helper_works],
      request: [:call, :cast],
      # The repair: a supervisor that restarts the two together, a
      # keeper that keeps nothing, or a joiner that joins again when
      # the keeper it monitors goes down.
      repair: [:one_for_all, :rest_for_one, :keeps_nothing, :joins_again]
    ]
  end

  def shapes(:tasks_outlive_owner) do
    [
      start: [:async_nolink, :start_child, :async],
      # The task supervisor's name spelled where the task starts, or
      # handed to the owner by its child spec.
      named: [:spelled, :handed],
      # The repair: a supervisor that restarts the two together, or
      # the task supervisor started after its owner, and so restarted
      # with it.
      repair: [:one_for_all, :started_after]
    ]
  end

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :sibling_pid_kept}) do
    %{
      analysis: :coupling,
      kind: "sibling_dependency/cached_pid",
      family: "sibling_dependency",
      function: :any
    }
  end

  def expectation(%{class: :sibling_not_restarted, restart: restart}) do
    %{
      analysis: :coupling,
      kind: "sibling_dependency/restart_policy/#{restart}",
      family: "sibling_dependency",
      function: :any
    }
  end

  def expectation(%{class: :restarted_twice}) do
    %{
      analysis: :coupling,
      kind: "dual_restart_authority",
      family: "dual_restart_authority",
      function: :any
    }
  end

  def expectation(%{class: :registration_lost}) do
    %{
      analysis: :coupling,
      kind: "sibling_dependency/restart_isolation",
      family: "sibling_dependency",
      function: :any
    }
  end

  def expectation(%{class: :tasks_outlive_owner}) do
    %{
      analysis: :coupling,
      kind: "rest_for_one_orphaned_children",
      family: "rest_for_one_orphaned_children",
      function: :any
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(%{class: :sibling_pid_kept} = k, planted?, tag) do
    atom = ":bus_#{String.downcase(tag)}"
    kept? = not planted? and k.repair == :name_kept

    {name, registered, child} =
      case k.name do
        :module -> {"Bus", "__MODULE__", "Bus"}
        :atom -> {atom, atom, "Bus"}
        :spec -> {atom, nil, "{Phoenix.PubSub, name: #{atom}}"}
      end

    bus =
      if registered do
        """
          defmodule Bus do
            @moduledoc false
            use GenServer
            def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: #{registered})
            def init(arg), do: {:ok, arg}
            def handle_call(:ping, _from, state), do: {:reply, :pong, state}
            def handle_cast(:ping, state), do: {:noreply, state}
          end
        """
      else
        ""
      end

    lookup =
      case k.lookup do
        :process_whereis -> "Process.whereis(#{name})"
        :erlang_whereis -> ":erlang.whereis(#{name})"
      end

    kept = if kept?, do: name, else: lookup

    ask = fn target ->
      case k.use do
        :call -> "GenServer.call(#{target}, :ping)"
        :cast -> "GenServer.cast(#{target}, :ping)"
      end
    end

    {used, helper} =
      case k.where do
        :inline -> {ask.("state.bus"), ""}
        shape -> {"ping(state.bus)", Scenarios.helper(shape, "ping(bus)", ask.("bus"), "    ")}
      end

    strategy =
      cond do
        planted? or kept? -> ":one_for_one"
        k.repair == :rest_for_one -> ":rest_for_one"
        k.repair == :one_for_all -> ":one_for_all"
      end

    bus <>
      """
        defmodule Client do
          @moduledoc false
          use GenServer
          def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)
          def init(_arg), do: {:ok, %{bus: #{kept}}}

          def handle_call(:ask, _from, state) do
      #{Scenarios.pre(k)}      {:reply, #{used}, state}
          end

      #{helper}  end

        use Supervisor
        def start_link(arg), do: Supervisor.start_link(__MODULE__, arg, name: __MODULE__)
        def init(_arg), do: Supervisor.init([#{child}, Client], strategy: #{strategy})
      """
  end

  def body(%{class: :sibling_not_restarted} = k, planted?, _tag) do
    permanent? = not planted? and k.repair == :permanent
    independent? = not planted? and k.repair == :independent

    use_option = if k.said == :use and not permanent?, do: ", restart: :#{k.restart}", else: ""

    child =
      if k.said == :spec and not permanent?,
        do: "Supervisor.child_spec(Bus, restart: :#{k.restart})",
        else: "Bus"

    used =
      cond do
        independent? -> ":pong"
        k.use == :call -> "GenServer.call(Bus, :ping)"
        k.use == :cast -> "GenServer.cast(Bus, :ping)"
      end

    """
      defmodule Bus do
        @moduledoc false
        use GenServer#{use_option}
        def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)
        def init(arg), do: {:ok, arg}
        def handle_call(:ping, _from, state), do: {:reply, :pong, state}
        def handle_cast(:ping, state), do: {:noreply, state}
      end

      defmodule Client do
        @moduledoc false
        use GenServer
        def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)
        def init(arg), do: {:ok, arg}

        def handle_call(:ask, _from, state) do
    #{Scenarios.pre(k)}      {:reply, #{used}, state}
        end
      end

      use Supervisor
      def start_link(arg), do: Supervisor.start_link(__MODULE__, arg, name: __MODULE__)
      def init(_arg), do: Supervisor.init([#{child}, Client], strategy: :one_for_one)
    """
  end

  def body(%{class: :restarted_twice} = k, planted?, tag) do
    sup = ":workers_#{String.downcase(tag)}"
    temporary? = not planted? and k.repair == :temporary
    forgets? = not planted? and k.repair == :forgets

    spec =
      case k.spec do
        :tuple -> "{Worker, []}"
        :module -> "Worker"
      end

    monitor =
      case k.monitor do
        :process_monitor -> "Process.monitor(pid)"
        :erlang_monitor -> ":erlang.monitor(:process, pid)"
      end

    start = "{:ok, pid} = DynamicSupervisor.start_child(#{sup}, #{spec})\n      #{monitor}"

    {begin, again, helper} =
      case k.where do
        :helper ->
          {"start(arg)", "start(state)",
           "    defp start(state) do\n      #{start}\n      state\n    end\n"}

        :inline ->
          {"(\n      #{start}\n      arg\n    )", "(\n      #{start}\n      state\n    )", ""}
      end

    down = if forgets?, do: "state", else: again

    """
      defmodule Worker do
        @moduledoc false
        use GenServer#{if temporary?, do: ", restart: :temporary", else: ""}
        def start_link(arg), do: GenServer.start_link(__MODULE__, arg)
        def init(arg), do: {:ok, arg}
      end

      use GenServer
      def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

      def init(arg) do
    #{Scenarios.pre(k)}    {:ok, #{begin}}
      end

      def handle_info({:DOWN, _ref, :process, _pid, _reason}, state) do
        {:noreply, #{down}}
      end

    #{helper}
    """
  end

  def body(%{class: :registration_lost} = k, planted?, tag) do
    repair = if planted?, do: nil, else: k.repair
    table = ":joined_#{String.downcase(tag)}"

    keep =
      case {repair, k.kept} do
        {:keeps_nothing, _kept} -> "Process.alive?(pid)"
        {_repair, :monitor} -> "Process.monitor(pid)"
        {_repair, :table} -> ":ets.insert(#{table}, {pid})"
        {_repair, :dictionary} -> "Process.put(:joined, pid)"
        {_repair, :state} -> "pid"
      end

    # What the clause makes of the keeping: the state holds the pid
    # where the state is how it is kept.
    next =
      if k.kept == :state and repair != :keeps_nothing,
        do: "Map.put(state, :joined, kept)",
        else: "state"

    {kept, helper} =
      case k.where do
        :clause -> {keep, ""}
        shape -> {"keep(pid)", Scenarios.helper(shape, "keep(pid)", keep, "    ")}
      end

    {ask, clause} =
      case k.request do
        :call ->
          {"GenServer.call(Keeper, {:join, self()})",
           "    def handle_call({:join, pid}, _from, state) do\n      kept = #{kept}\n" <>
             "      {:reply, kept, #{next}}\n    end\n"}

        :cast ->
          {"GenServer.cast(Keeper, {:join, self()})",
           "    def handle_cast({:join, pid}, state) do\n      kept = #{kept}\n" <>
             "      _ = kept\n      {:noreply, #{next}}\n    end\n"}
      end

    {join, again} =
      if repair == :joins_again do
        {"    defp join do\n      Process.monitor(Keeper)\n      #{ask}\n    end\n",
         "    def handle_info({:DOWN, _ref, :process, _pid, _reason}, state) do\n" <>
           "      join()\n      {:noreply, state}\n    end\n"}
      else
        {"    defp join, do: #{ask}\n", ""}
      end

    strategy =
      case repair do
        :one_for_all -> ":one_for_all"
        :rest_for_one -> ":rest_for_one"
        _other -> ":one_for_one"
      end

    """
      defmodule Keeper do
        @moduledoc false
        use GenServer
        def start_link(arg), do: GenServer.start_link(__MODULE__, arg, name: __MODULE__)

        def init(arg) do
          :ets.new(#{table}, [:named_table])
          {:ok, arg}
        end

    #{clause}    def handle_info({:DOWN, _ref, :process, _pid, _reason}, state), do: {:noreply, state}
    #{helper}  end

      defmodule Joiner do
        @moduledoc false
        use GenServer
        def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

        def init(arg) do
    #{Scenarios.pre(k)}      join()
          {:ok, arg}
        end

    #{again}#{join}  end

      use Supervisor
      def start_link(arg), do: Supervisor.start_link(__MODULE__, arg, name: __MODULE__)
      def init(_arg), do: Supervisor.init([Keeper, Joiner], strategy: #{strategy})
    """
  end

  def body(%{class: :tasks_outlive_owner} = k, planted?, tag) do
    repair = if planted?, do: nil, else: k.repair
    foreman = ":foreman_#{String.downcase(tag)}"

    {target, init, child} =
      case k.named do
        :spelled ->
          {foreman, "{:ok, arg}", "{Owner, []}"}

        :handed ->
          {"state.foreman", "{:ok, %{foreman: Keyword.fetch!(arg, :foreman)}}",
           "{Owner, foreman: #{foreman}}"}
      end

    start =
      case k.start do
        :async_nolink -> "Task.Supervisor.async_nolink(#{target}, fn -> :work end)"
        :start_child -> "Task.Supervisor.start_child(#{target}, fn -> :work end)"
        :async -> "Task.Supervisor.async(#{target}, fn -> :work end)"
      end

    tasks = "{Task.Supervisor, name: #{foreman}}"

    children =
      if repair == :started_after, do: "[#{child}, #{tasks}]", else: "[#{tasks}, #{child}]"

    strategy = if repair == :one_for_all, do: ":one_for_all", else: ":rest_for_one"

    """
      defmodule Owner do
        @moduledoc false
        use GenServer
        def start_link(arg), do: GenServer.start_link(__MODULE__, arg)
        def init(arg), do: #{init}

        def handle_info(:dispatch, state) do
    #{Scenarios.pre(k)}      #{start}
          {:noreply, state}
        end
      end

      use Supervisor
      def start_link(arg), do: Supervisor.start_link(__MODULE__, arg, name: __MODULE__)
      def init(_arg), do: Supervisor.init(#{children}, strategy: #{strategy})
    """
  end
end
