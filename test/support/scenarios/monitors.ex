defmodule Argus.Test.Scenarios.Monitors do
  @moduledoc """
  Scenario classes of the mailbox analysis's repeated monitors, beside
  the wait `Argus.Test.Scenarios` writes itself: a server that drops
  the record of a process it monitors and keeps the monitor, a monitor
  a function returns with and no caller collects, and monitors a
  mapped function hands back to a caller whose wait for them gives up.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [:record_forgotten, :monitor_uncollected, :monitors_mapped]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:record_forgotten) do
    [
      # The monitor's end comes as a `:DOWN`, or under a tag of its own.
      monitor: [:plain, :tagged],
      # What holds the record: a map under a field, by reference; a
      # named table's row; or the field itself, reset to nil.
      record: [:map, :table, :field],
      # The drop in the cast's clause, or in a helper that is a function.
      drop: [:inline, :helper_works],
      server: [:gen_server, :statem],
      # The repair: the monitor released, or the process stopped, by an
      # exit signal or through its supervisor.
      repair: [:demonitor, :exit, :terminate_child],
      # The repair in the cast's clause, or in a helper that is a function.
      release: [:inline, :helper_works]
    ]
  end

  def shapes(:monitor_uncollected) do
    [
      # How the function that returns with its monitor is left open: it
      # is exported, beside a caller that collects; or it is a closure
      # run on every element, by a caller that goes on without waiting.
      exposed: [:export, :each_closure],
      monitor: [:process_monitor, :erlang_monitor]
    ]
  end

  def shapes(:monitors_mapped) do
    [
      monitor: [:process_monitor, :erlang_monitor],
      # What runs the wait on every reference.
      each: [:enum_each, :lists_foreach]
    ]
  end

  @doc """
  Whether the knobs are a shape of their class. A state machine is
  written with the plainest record, drop and repair, and a field that
  is reset is reset where the callback returns.
  """
  @spec shape?(Scenarios.knobs()) :: boolean()
  def shape?(%{class: :record_forgotten} = k) do
    record = Map.get(k, :record, :map)
    drop = Map.get(k, :drop, :inline)

    plain? =
      record == :map and drop == :inline and Map.get(k, :repair, :demonitor) == :demonitor and
        Map.get(k, :release, :inline) == :inline

    cond do
      Map.get(k, :server, :gen_server) == :statem -> plain?
      record == :field -> drop == :inline
      true -> true
    end
  end

  def shape?(_knobs), do: true

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  # Reported where the monitor is taken.
  def expectation(%{class: :record_forgotten, server: server}) do
    %{
      analysis: :mailbox,
      kind: "monitor_leak/ended",
      family: "monitor_leak",
      function: if(server == :statem, do: {:handle_event, 4}, else: {:handle_call, 3})
    }
  end

  def expectation(%{class: :monitor_uncollected, exposed: exposed}) do
    %{
      analysis: :mailbox,
      kind: "monitor_leak/dropped",
      family: "monitor_leak",
      # A closure's monitor is reported at the closure.
      function: if(exposed == :export, do: {:check, 1}, else: :any)
    }
  end

  def expectation(%{class: :monitors_mapped}) do
    %{
      analysis: :mailbox,
      kind: "monitor_leak/wait",
      family: "monitor_leak",
      function: {:watch, 1}
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  # A state machine that monitors each subscriber and has a cast that
  # forgets one. Its clause for the monitor's end forgets too, which is
  # no drop.
  def body(%{class: :record_forgotten, server: :statem} = k, planted?, _tag) do
    release = if planted?, do: "", else: "    Process.demonitor(ref, [:flush])\n"

    "  @behaviour :gen_statem\n" <>
      "  def start_link(arg), do: :gen_statem.start_link(__MODULE__, arg, [])\n" <>
      "  def callback_mode, do: :handle_event_function\n" <>
      "  def init(_arg), do: {:ok, :ready, %{subs: %{}}}\n" <>
      "  def handle_event({:call, from}, {:subscribe, pid}, _state, data) do\n" <>
      Scenarios.pre(k) <>
      "    ref = #{monitor(k)}\n" <>
      "    {:keep_state, %{data | subs: Map.put(data.subs, ref, pid)}, [{:reply, from, ref}]}\n" <>
      "  end\n" <>
      "  def handle_event(:cast, {:unsubscribe, _pid, ref}, _state, data) do\n" <>
      release <>
      "    {:keep_state, %{data | subs: Map.delete(data.subs, ref)}}\n  end\n" <>
      "  def handle_event(:info, {#{down(k)}, ref, :process, _pid, _reason}, _state, data),\n" <>
      "    do: {:keep_state, %{data | subs: Map.delete(data.subs, ref)}}\n"
  end

  # A server that monitors each subscriber, keeps a record of it, and has
  # a cast that drops the record. The clause for the monitor's end drops
  # it too, in every variant: that is the monitor's own end and no drop.
  def body(%{class: :record_forgotten} = k, planted?, tag) do
    table = ":scn_owners_#{tag}"
    stops? = not planted? and k.repair in [:exit, :terminate_child]
    demonitors? = not planted? and k.repair == :demonitor

    {init, keep, forgotten} =
      case k.record do
        :map ->
          {"  def init(sup), do: {:ok, %{subs: %{}, sup: sup}}\n",
           "    {:reply, ref, %{state | subs: Map.put(state.subs, ref, pid)}}\n",
           "%{state | subs: Map.delete(state.subs, ref)}"}

        :table ->
          {"  def init(sup) do\n    :ets.new(#{table}, [:named_table, :public])\n" <>
             "    {:ok, %{sup: sup}}\n  end\n",
           "    :ets.insert(#{table}, {ref, pid})\n    {:reply, ref, state}\n", "state"}

        :field ->
          {"  def init(sup), do: {:ok, %{mon: nil, sup: sup}}\n",
           "    {:reply, ref, %{state | mon: ref}}\n", "%{state | mon: nil}"}
      end

    # The drop: in the clause, or in a helper that binds what the drop
    # answers and goes on, which is a function and no forward.
    {drop, forget} =
      case {k.record, k.drop} do
        {:table, :inline} ->
          {"    :ets.delete(#{table}, ref)\n    {:noreply, state}\n", ""}

        {:table, :helper_works} ->
          {"    forget(ref)\n    {:noreply, state}\n",
           Scenarios.helper(:helper_works, "forget(ref)", ":ets.delete(#{table}, ref)")}

        {:map, :helper_works} ->
          {"    {:noreply, forget(state, ref)}\n",
           "  defp forget(state, ref) do\n    subs = Map.delete(state.subs, ref)\n" <>
             "    :erlang.yield()\n    %{state | subs: subs}\n  end\n"}

        {_record, :inline} ->
          {"    {:noreply, #{forgotten}}\n", ""}
      end

    {released, head} =
      case k.repair do
        :demonitor -> {"Process.demonitor(ref, [:flush])", "release(ref)"}
        :exit -> {"Process.exit(pid, :shutdown)", "release(pid)"}
        :terminate_child -> {"DynamicSupervisor.terminate_child(sup, pid)", "release(sup, pid)"}
      end

    {release, releases} =
      cond do
        planted? ->
          {"", ""}

        k.release == :inline ->
          {"    #{String.replace(released, "(sup,", "(state.sup,")}\n", ""}

        true ->
          {"    #{String.replace(head, "(sup,", "(state.sup,")}\n",
           Scenarios.helper(:helper_works, head, released)}
      end

    pid = if stops?, do: "pid", else: "_pid"
    ref = if k.record != :field or demonitors?, do: "ref", else: "_ref"

    ended =
      case k.record do
        :table ->
          "  def handle_info({#{down(k)}, ref, :process, _pid, _reason}, state) do\n" <>
            "    :ets.delete(#{table}, ref)\n    {:noreply, state}\n  end\n"

        :map ->
          "  def handle_info({#{down(k)}, ref, :process, _pid, _reason}, state),\n" <>
            "    do: {:noreply, #{forgotten}}\n"

        :field ->
          "  def handle_info({#{down(k)}, ref, :process, _pid, _reason}, %{mon: ref} = state),\n" <>
            "    do: {:noreply, #{forgotten}}\n" <>
            "  def handle_info({#{down(k)}, _ref, :process, _pid, _reason}, state),\n" <>
            "    do: {:noreply, state}\n"
      end

    "  use GenServer\n" <>
      "  def start_link(sup), do: GenServer.start_link(__MODULE__, sup)\n" <>
      init <>
      "  def handle_call({:subscribe, pid}, _from, state) do\n" <>
      Scenarios.pre(k) <>
      "    ref = #{monitor(k)}\n" <>
      keep <>
      "  end\n" <>
      Scenarios.cast_clauses(
        k,
        "  def handle_cast({:unsubscribe, #{pid}, #{ref}}, state) do\n#{release}#{drop}  end\n"
      ) <>
      ended <>
      forget <>
      releases
  end

  # A function that returns with a monitor nobody holds the reference
  # of. Exported, any caller is left with it, though the module's own
  # caller waits for its `:DOWN`: repaired by keeping it private. A
  # closure run on every element is collected by the function that runs
  # it or by nobody: repaired by a wait for as many `:DOWN`s.
  def body(%{class: :monitor_uncollected, exposed: :export} = k, planted?, _tag) do
    defines = if planted?, do: "def", else: "defp"

    """
      def stop(pid) do
        :ok = check(pid)

        receive do
          {:DOWN, _ref, :process, ^pid, _reason} -> :ok
        end
      end

      #{defines} check(pid) do
    #{Scenarios.pre(k)}    #{monitor_call(k)}

        receive do
          {:EXIT, ^pid, _reason} -> :exited
        after
          0 -> :ok
        end
      end
    """
  end

  def body(%{class: :monitor_uncollected, exposed: :each_closure} = k, planted?, _tag) do
    {collect, wait} =
      if planted? do
        {":ok", ""}
      else
        {"wait(length(pids))",
         """

           defp wait(0), do: :ok

           defp wait(n) do
             receive do
               {:DOWN, _ref, :process, _pid, _reason} -> wait(n - 1)
             end
           end
         """}
      end

    """
      def stop_all(pids) do
    #{Scenarios.pre(k)}    Enum.each(pids, fn pid ->
          #{monitor_call(k)}
          Process.exit(pid, :shutdown)
        end)

        #{collect}
      end
    #{wait}
    """
  end

  # Monitors an exported function takes, mapped over a list and handed
  # back, each waited for with a timeout: a wait that gives up leaves
  # its monitor. Repaired by a wait for every one.
  def body(%{class: :monitors_mapped} = k, planted?, _tag) do
    give_up = if planted?, do: "      after\n        100 -> :timeout\n", else: ""

    wait =
      "fn ref ->\n      receive do\n        {:DOWN, ^ref, :process, _pid, _reason} -> :ok\n" <>
        give_up <> "      end\n    end"

    each =
      case k.each do
        :enum_each -> "Enum.each(refs, #{wait})"
        :lists_foreach -> ":lists.foreach(#{wait}, refs)"
      end

    "  def drain(pids) do\n" <>
      Scenarios.pre(k) <>
      "    refs = Enum.map(pids, &watch/1)\n\n    #{each}\n  end\n\n" <>
      "  def watch(pid), do: #{monitor_call(k)}\n"
  end

  defp monitor(%{monitor: :plain}), do: "Process.monitor(pid)"
  defp monitor(%{monitor: :tagged}), do: "Process.monitor(pid, tag: :OWNER_DOWN)"

  # The tag the monitor's end comes under.
  defp down(%{monitor: :plain}), do: ":DOWN"
  defp down(%{monitor: :tagged}), do: ":OWNER_DOWN"

  defp monitor_call(%{monitor: :process_monitor}), do: "Process.monitor(pid)"
  defp monitor_call(%{monitor: :erlang_monitor}), do: ":erlang.monitor(:process, pid)"
end
