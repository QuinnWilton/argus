defmodule Argus.Test.Scenarios.Mailbox do
  @moduledoc """
  Scenario classes of the mailbox analysis beside those
  `Argus.Test.Scenarios` writes itself: a `:DOWN` no clause takes, a
  message a receive of the server's own may or may not take, a message
  a task sends back to the server that started it, a deferred reply
  nobody can send, a request no clause names, a socket made active by
  a server with no clause for its close, a subscription made again by
  every tick, an unlinked task's reply or end no clause takes, a
  linked task nothing awaits, a yield on a linked task that expects
  to be told of its crash, a message a state machine has no clause for,
  and a registration a LiveView makes on its static render.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [
    :down_unflushed,
    :receive_beside,
    :task_reports_back,
    :reply_dropped,
    :request_unnamed,
    :socket_active,
    :subscribes_again,
    :nolink_untaken,
    :task_unawaited,
    :task_yielded,
    :statem_info,
    :static_render
  ]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:down_unflushed) do
    [
      monitor: [:process_monitor, :erlang_monitor],
      demonitor: [:process_demonitor, :erlang_demonitor],
      # The flaw: options that flush on one of two paths, or no
      # options at all.
      plant: [:one_path, :no_options],
      callback: [:handle_call, :handle_cast],
      # The repair: `:flush` on every path; a clause for the `:DOWN`; a
      # clause open to any tuple; or the monitor taken with options the
      # request hands in, which may name another tag for its end.
      repair: [:flush, :clause, :open_clause, :options_handed]
    ]
  end

  def shapes(:receive_beside) do
    [
      send: [:send, :send_after, :erlang_send],
      # Where the server's own receive is.
      callback: [:handle_call, :handle_cast],
      # The repair: a receive with a clause for the message's tag, for
      # a pair of any tag, or for any term.
      repair: [:its_tag, :any_pair, :anything]
    ]
  end

  def shapes(:task_reports_back) do
    [
      task: [:task_start, :task_start_link, :spawn, :spawn_link],
      # The server's pid bound before the closure, or handed through
      # one more helper.
      owner: [:bound, :relayed],
      callback: [:handle_cast, :handle_call, :handle_info]
    ]
  end

  def shapes(:reply_dropped) do
    [
      branch: [:if, :case],
      server: [:elixir, :raw],
      # The repair: the other branch keeps `from` too, or replies.
      repair: [:keeps, :replies, :erlang_replies]
    ]
  end

  def shapes(:request_unnamed) do
    [
      # A call, or a cast, which `handle_cast/2` takes.
      call: [:call2, :call3, :erlang_call2, :erlang_call3, :cast, :erlang_cast],
      # The request the API sends: three elements, or a bare atom.
      request: [:triple, :atom],
      # What the server's last clause takes: nothing more, or a pair.
      open: [:none, :pairs],
      # The repair: a clause that names the request; one that takes
      # any term of its sort; or the request sent to another server,
      # by its registered name or through a registry.
      repair: [:named, :any, :other_name, :via_registry]
    ]
  end

  def shapes(:socket_active) do
    [
      transport: [:gen_tcp, :ssl],
      # How the socket is made active: by its connect's options, by a
      # `setopts` after a passive connect, as a pair, as a count, once.
      active: [:connect_true, :setopts_true, :setopts_once, :setopts_count, :setopts_pair],
      callback: [:handle_continue, :init],
      # The repair: the socket left passive, or a clause for the close.
      repair: [:passive, :clause]
    ]
  end

  def shapes(:subscribes_again) do
    [
      timer: [:send_interval, :send_after_loop],
      # The flaw: no gate at all, or a gate the clause leaves open.
      plant: [:no_gate, :gate_left_open],
      # The subscription in a closure handed to `Enum`, spelled, or
      # in a helper with work of its own.
      via: [:each, :inline, :helper_works],
      # The repair: a gate the clause closes, or a subscription made
      # only where the state does not already hold it.
      repair: [:closes_gate, :asks_state]
    ]
  end

  def shapes(:nolink_untaken) do
    [
      # What no clause takes: the task's reply and its end, the reply
      # alone, or the end alone.
      plant: [:both, :reply, :down],
      callback: [:handle_cast, :handle_call],
      # The repair: the clauses that are missing; the reply's clause
      # for the reference the state holds, with a guard and without;
      # the handle handed to code out of view; the task collected where
      # it is started.
      repair: [:clauses, :own_ref_guarded, :own_ref, :handle_leaves, :collected]
    ]
  end

  def shapes(:task_unawaited) do
    [
      # The task started by the callback, or by a function of another
      # module the callback calls.
      start: [:inline, :other_module],
      # The repair, a clause for the reply: of any reference; of the
      # task's own, with a guard and without; of any tuple.
      repair: [:ref_clause, :own_ref_guarded, :open_tuple, :own_ref]
    ]
  end

  def shapes(:task_yielded) do
    [
      # What the task runs: a call that raises, or a fun it is handed.
      body: [:raises, :runs_fun],
      # Where the yield's answer is read for the crash: in the function
      # that yields, or in a helper it hands the answer to.
      read: [:owner, :handed]
    ]
  end

  def shapes(:statem_info) do
    [
      # What sends the machine the message: itself, a timer it arms for
      # itself, or a port it opens.
      source: [:send, :send_after, :port],
      message: [:atom, :tuple],
      mode: [:handle_event_function, :state_functions],
      # The repair: a clause for the message, or one that takes any
      # event of its sort.
      repair: [:clause, :open]
    ]
  end

  def shapes(:static_render) do
    [
      # What registers the process for later messages: a subscription,
      # a timer for itself, a monitor, a key in a registry.
      registration: [:subscribe, :timer, :monitor, :registry],
      # The registration in `mount/3`, or in a helper with work of its
      # own, where the repair's test stands around the call.
      where: [:inline, :helper_works]
    ]
  end

  @doc """
  Whether a combination of a class's knobs is a shape of it. A port's
  output is one message: it has no spelling as an atom or a tuple, and
  the clause that takes it is the one that pins the port.
  """
  @spec shape?(Scenarios.knobs()) :: boolean()
  def shape?(%{class: :statem_info, source: :port} = k),
    do: Map.get(k, :message, :atom) == :atom and Map.get(k, :repair, :clause) == :clause

  def shape?(_knobs), do: true

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :down_unflushed, callback: callback}) do
    %{
      analysis: :mailbox,
      kind: "unhandled_info/sent/crash",
      family: "unhandled_info",
      function: {callback, Scenarios.callback_arity(callback)}
    }
  end

  def expectation(%{class: :receive_beside}) do
    %{
      analysis: :mailbox,
      kind: "unhandled_info/sent/crash",
      family: "unhandled_info",
      function: {:init, 1}
    }
  end

  def expectation(%{class: :task_reports_back}) do
    %{
      analysis: :mailbox,
      kind: "unhandled_info/sent/crash",
      family: "unhandled_info",
      function: {:report, 2}
    }
  end

  def expectation(%{class: :reply_dropped}) do
    %{
      analysis: :mailbox,
      kind: "reply_defect/dropped_from",
      family: "reply_defect",
      function: {:handle_call, 3}
    }
  end

  def expectation(%{class: :request_unnamed}) do
    %{
      analysis: :mailbox,
      kind: "reply_defect/unhandled_tag",
      family: "reply_defect",
      function: {:configure, 3}
    }
  end

  # Reported where the clause for the close would be.
  def expectation(%{class: :socket_active}) do
    %{
      analysis: :mailbox,
      kind: "unhandled_info/socket/crash",
      family: "unhandled_info",
      function: {:handle_info, 2}
    }
  end

  def expectation(%{class: :subscribes_again}) do
    %{
      analysis: :mailbox,
      kind: "repeated_subscription",
      family: "repeated_subscription",
      # A closure's subscription is reported at the closure.
      function: :any
    }
  end

  def expectation(%{class: :nolink_untaken, callback: callback}) do
    %{
      analysis: :mailbox,
      kind: "unhandled_info/sent/crash",
      family: "unhandled_info",
      function: {callback, Scenarios.callback_arity(callback)}
    }
  end

  # Reported where the task is started: in the callback, or in the
  # module the scenario's module holds, whose functions are not its own.
  def expectation(%{class: :task_unawaited, start: start}) do
    %{
      analysis: :mailbox,
      kind: "task_result_defect/never_awaited",
      family: "task_result_defect",
      function: if(start == :inline, do: {:handle_cast, 2}, else: :any)
    }
  end

  # The planted module's task is linked in a function its callers run,
  # which is reported beside the yield, in the same family.
  def expectation(%{class: :task_yielded}) do
    %{
      analysis: :mailbox,
      kind: "task_result_defect/yield_linked",
      family: "task_result_defect",
      function: {:run, 2}
    }
  end

  def expectation(%{class: :statem_info}) do
    %{
      analysis: :mailbox,
      kind: "unhandled_info/sent/state_crash",
      family: "unhandled_info",
      function: {:init, 1}
    }
  end

  def expectation(%{class: :static_render}) do
    %{
      analysis: :mailbox,
      kind: "static_render_registration",
      family: "static_render_registration",
      # A helper's registration is reported at the helper.
      function: :any
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  # A server that monitors a process for the length of one request and
  # has no clause for the `:DOWN` its demonitor may leave behind.
  def body(%{class: :down_unflushed} = k, planted?, _tag) do
    handed? = not planted? and k.repair == :options_handed

    monitor =
      case {k.monitor, handed?} do
        {:process_monitor, false} -> "Process.monitor(pid)"
        {:erlang_monitor, false} -> ":erlang.monitor(:process, pid)"
        {:process_monitor, true} -> "Process.monitor(pid, opts)"
        {:erlang_monitor, true} -> ":erlang.monitor(:process, pid, opts)"
      end

    demonitor =
      case k.demonitor do
        :process_demonitor -> "Process.demonitor"
        :erlang_demonitor -> ":erlang.demonitor"
      end

    flushes? = not planted? and k.repair == :flush

    {request, release} =
      cond do
        flushes? ->
          {"{:watch, pid}", "    #{demonitor}(ref, [:flush])\n"}

        handed? ->
          {"{:watch, pid, opts}", "    #{demonitor}(ref)\n"}

        k.plant == :no_options ->
          {"{:watch, pid}", "    #{demonitor}(ref)\n"}

        true ->
          {"{:watch, pid, flush?}", "    #{demonitor}(ref, if(flush?, do: [:flush], else: []))\n"}
      end

    work =
      Scenarios.pre(k) <>
        "    ref = #{monitor}\n    alive? = Process.alive?(pid)\n" <> release

    {call, cast} =
      case k.callback do
        :handle_call ->
          {"  def handle_call(#{request}, _from, state) do\n#{work}    {:reply, alive?, state}\n  end\n",
           "  def handle_cast(:poke, state), do: {:noreply, state}\n"}

        :handle_cast ->
          {"",
           "  def handle_cast(#{request}, state) do\n#{work}    {:noreply, Map.put(state, :alive, alive?)}\n  end\n"}
      end

    down =
      cond do
        planted? ->
          ""

        k.repair == :clause ->
          "  def handle_info({:DOWN, _ref, :process, _pid, _reason}, state), do: {:noreply, state}\n"

        k.repair == :open_clause ->
          "  def handle_info(event, state) when is_tuple(event), do: {:noreply, Map.put(state, :last, event)}\n"

        true ->
          ""
      end

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)\n" <>
      "  def init(state), do: {:ok, state}\n" <>
      call <>
      Scenarios.cast_clauses(k, cast) <>
      "  def handle_info(:tick, state), do: {:noreply, state}\n" <>
      down
  end

  # A server that sends itself a message `handle_info/2` has no clause
  # for, and waits in a receive of its own for something else. The
  # repair's receive could take the message before `handle_info/2` is
  # asked.
  def body(%{class: :receive_beside} = k, planted?, _tag) do
    send =
      case k.send do
        :send -> "send(self(), {:loaded, :defaults})"
        :send_after -> "Process.send_after(self(), {:loaded, :defaults}, 1_000)"
        :erlang_send -> ":erlang.send(self(), {:loaded, :defaults})"
      end

    pattern =
      cond do
        planted? -> "{:ack, what}"
        k.repair == :its_tag -> "{:loaded, what}"
        k.repair == :any_pair -> "{_tag, what}"
        k.repair == :anything -> "what"
      end

    wait =
      Scenarios.pre(k) <>
        """
            reply =
              receive do
                #{pattern} -> what
              after
                1_000 -> :timeout
              end
        """

    {call, cast} =
      case k.callback do
        :handle_call ->
          {"  def handle_call(:await, _from, state) do\n#{wait}    {:reply, reply, state}\n  end\n",
           "  def handle_cast(:poke, state), do: {:noreply, state}\n"}

        :handle_cast ->
          {"",
           "  def handle_cast(:await, state) do\n#{wait}    {:noreply, Map.put(state, :reply, reply)}\n  end\n"}
      end

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)\n" <>
      "  def init(state) do\n    #{send}\n    {:ok, state}\n  end\n" <>
      call <>
      Scenarios.cast_clauses(k, cast) <>
      "  def handle_info(:tick, state), do: {:noreply, state}\n"
  end

  # A server that starts a task and hands it its own pid, which a
  # helper the task's closure calls sends to: the server has no clause
  # for what the helper sends. Repaired by handing the helper a pid the
  # request named.
  def body(%{class: :task_reports_back} = k, planted?, _tag) do
    start = fn target ->
      inner =
        if k.owner == :relayed, do: "relay(#{target}, state)", else: "report(#{target}, state)"

      case k.task do
        :task_start -> "Task.start(fn -> #{inner} end)"
        :task_start_link -> "Task.start_link(fn -> #{inner} end)"
        :spawn -> "spawn(fn -> #{inner} end)"
        :spawn_link -> "spawn_link(fn -> #{inner} end)"
      end
    end

    {request, bind, target} =
      if planted?,
        do: {":stream", "    owner = self()\n", "owner"},
        else: {"{:stream, caller}", "", "caller"}

    work = Scenarios.pre(k) <> bind <> "    #{start.(target)}\n"

    {call, cast, info} =
      case k.callback do
        :handle_cast ->
          {"", "  def handle_cast(#{request}, state) do\n#{work}    {:noreply, state}\n  end\n",
           ""}

        :handle_call ->
          {"  def handle_call(#{request}, _from, state) do\n#{work}    {:reply, :ok, state}\n  end\n",
           "  def handle_cast(:poke, state), do: {:noreply, state}\n", ""}

        :handle_info ->
          {"", "  def handle_cast(:poke, state), do: {:noreply, state}\n",
           "  def handle_info(#{request}, state) do\n#{work}    {:noreply, state}\n  end\n"}
      end

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)\n" <>
      "  def init(arg), do: {:ok, arg}\n" <>
      call <>
      Scenarios.cast_clauses(k, cast) <>
      info <>
      "  def handle_info(:done, state), do: {:noreply, state}\n" <>
      if(k.owner == :relayed,
        do: "  defp relay(owner, chunk), do: report(owner, chunk)\n",
        else: ""
      ) <>
      "  defp report(owner, chunk), do: send(owner, {:chunk, chunk})\n"
  end

  # A `handle_call/3` that defers its reply on two branches, one of
  # which returns without `from`: that caller waits for ever.
  def body(%{class: :reply_dropped} = k, planted?, _tag) do
    other =
      cond do
        planted? -> "{:noreply, state}"
        k.repair == :keeps -> "{:noreply, %{state | later: from}}"
        k.repair == :replies -> "GenServer.reply(from, plan)\n      {:noreply, state}"
        true -> ":gen_server.reply(from, plan)\n      {:noreply, state}"
      end

    branch =
      case k.branch do
        :if ->
          "    if plan.async do\n      {:noreply, %{state | waiting: from}}\n    else\n      #{other}\n    end\n"

        :case ->
          "    case plan.async do\n      true ->\n        {:noreply, %{state | waiting: from}}\n\n" <>
            "      false ->\n      #{other}\n    end\n"
      end

    {behaviour, start} =
      case k.server do
        :elixir -> {"  use GenServer\n", "GenServer.start_link(__MODULE__, arg)"}
        :raw -> {"  @behaviour :gen_server\n", ":gen_server.start_link(__MODULE__, arg, [])"}
      end

    behaviour <>
      "  def start_link(arg), do: #{start}\n" <>
      "  def init(state), do: {:ok, state}\n" <>
      "  def handle_call(:work, from, state) do\n#{Scenarios.pre(k)}    plan = plan(state)\n#{branch}  end\n" <>
      Scenarios.cast_clauses(k, "  def handle_cast(:poke, state), do: {:noreply, state}\n") <>
      "  defp plan(state), do: Map.get(state, :plan, %{async: true})\n"
  end

  # A server whose API sends it a request none of its clauses names.
  def body(%{class: :request_unnamed} = k, planted?, tag) do
    # A request's tag is an identity across the program: a call whose
    # target the code does not show is put down to the one server with
    # a clause for its tag.
    name = ":configure_#{tag}"
    cast? = k.call in [:cast, :erlang_cast]
    repair = if planted?, do: :none, else: k.repair

    # What a clause that takes the request answers with.
    took = fn state -> if cast?, do: "{:noreply, #{state}}", else: "{:reply, :ok, #{state}}" end

    head = fn request ->
      if cast?,
        do: "handle_cast(#{request}, state)",
        else: "handle_call(#{request}, _from, state)"
    end

    {request, named, any} =
      case k.request do
        :triple ->
          {"{#{name}, key, value}",
           "  def #{head.("{#{name}, key, value}")}, do: #{took.("Map.put(state, key, value)")}\n",
           "  def #{head.("request")} when is_tuple(request), do: #{took.("Map.put(state, :last, run(request))")}\n"}

        :atom ->
          {name, "  def #{head.(name)}, do: #{took.("state")}\n",
           "  def #{head.("request")} when is_atom(request), do: #{took.("Map.put(state, :last, run(request))")}\n"}
      end

    # Where the request goes: the process the caller hands in, or, for
    # the repairs that send it elsewhere, a name no module here
    # registers and a registry's key.
    {target, first} =
      case repair do
        :other_name -> {":scenario_settings_#{tag}", "_pid"}
        :via_registry -> {"{:via, Registry, {ScenarioRegistry, id}}", "id"}
        _held -> {"pid", "pid"}
      end

    call =
      case k.call do
        :call2 -> "GenServer.call(#{target}, #{request})"
        :call3 -> "GenServer.call(#{target}, #{request}, 5_000)"
        :erlang_call2 -> ":gen_server.call(#{target}, #{request})"
        :erlang_call3 -> ":gen_server.call(#{target}, #{request}, 5_000)"
        :cast -> "GenServer.cast(#{target}, #{request})"
        :erlang_cast -> ":gen_server.cast(#{target}, #{request})"
      end

    api =
      case k.request do
        :triple ->
          "  def configure(#{first}, key, value) do\n#{Scenarios.pre(k)}    #{call}\n  end\n"

        :atom ->
          "  def configure(#{first}, _key, _value) do\n#{Scenarios.pre(k)}    #{call}\n  end\n"
      end

    open =
      if k.open == :pairs,
        do:
          "  def #{head.("{op, arg}")} when is_atom(op), do: #{took.("Map.put(state, op, run(arg))")}\n",
        else: ""

    # The clauses the request would enter: one that names it ahead of
    # the open ones, and, in `handle_cast/2`, the open ones after the
    # noise's clauses, which a clause for any pair would leave no
    # message to take.
    named = if repair == :named, do: named, else: ""
    opened = open <> if(repair == :any, do: any, else: "")
    poke = "  def handle_cast(:poke, state), do: {:noreply, state}\n"

    "  use GenServer\n" <>
      api <>
      "  def init(_arg), do: {:ok, %{}}\n" <>
      "  def handle_call({:get, key}, _from, state), do: {:reply, run(Map.get(state, key)), state}\n" <>
      if(cast?, do: "", else: named <> opened) <>
      Scenarios.cast_clauses(k, if(cast?, do: poke <> named, else: poke)) <>
      if(cast?, do: opened, else: "") <>
      "  defp run(request), do: Application.get_env(:argus_scenario, :runner, request)\n"
  end

  # A server that makes a socket active and has a clause for its data
  # and none for its close.
  def body(%{class: :socket_active} = k, planted?, _tag) do
    {connect, setopts, data, closed} =
      case k.transport do
        :gen_tcp ->
          {":gen_tcp.connect(~c\"localhost\", port, [:binary, active: MODE])", ":inet.setopts",
           ":tcp", ":tcp_closed"}

        :ssl ->
          {":ssl.connect(~c\"localhost\", port, [:binary, active: MODE])", ":ssl.setopts", ":ssl",
           ":ssl_closed"}
      end

    passive? = not planted? and k.repair == :passive

    {mode, after_connect} =
      case {k.active, passive?} do
        {:connect_true, false} -> {"true", ""}
        {:connect_true, true} -> {"false", ""}
        {:setopts_true, false} -> {"false", "    :ok = #{setopts}(socket, active: true)\n"}
        {:setopts_once, false} -> {"false", "    :ok = #{setopts}(socket, active: :once)\n"}
        {:setopts_count, false} -> {"false", "    :ok = #{setopts}(socket, active: 10)\n"}
        {:setopts_pair, false} -> {"false", "    :ok = #{setopts}(socket, [{:active, true}])\n"}
        {_setopts, true} -> {"false", "    :ok = #{setopts}(socket, nodelay: true)\n"}
      end

    open =
      Scenarios.pre(k) <>
        "    {:ok, socket} = #{String.replace(connect, "MODE", mode)}\n" <> after_connect

    callbacks =
      case k.callback do
        :handle_continue ->
          "  def init(port), do: {:ok, %{port: port, socket: nil}, {:continue, :connect}}\n" <>
            "  def handle_continue(:connect, %{port: port} = state) do\n#{open}    {:noreply, %{state | socket: socket}}\n  end\n"

        :init ->
          "  def init(port) do\n#{open}    {:ok, %{port: port, socket: socket}}\n  end\n"
      end

    clause =
      if not planted? and k.repair == :clause,
        do:
          "  def handle_info({#{closed}, _socket}, state), do: {:stop, :normal, state}\n" <>
            "  def handle_info({#{data}_error, _socket, _reason}, state), do: {:stop, :normal, state}\n" <>
            if(k.active == :setopts_count,
              do: "  def handle_info({#{data}_passive, _socket}, state), do: {:noreply, state}\n",
              else: ""
            ),
        else: ""

    "  use GenServer\n" <>
      "  def start_link(port), do: GenServer.start_link(__MODULE__, port)\n" <>
      callbacks <>
      Scenarios.cast_clauses(k, "  def handle_cast(:poke, state), do: {:noreply, state}\n") <>
      "  def handle_info({#{data}, _socket, _data}, state), do: {:noreply, state}\n" <>
      clause
  end

  # A server a timer tells `:registered` again and again, which
  # subscribes each time. Repaired by a gate the clause closes, or by
  # asking the state whether the subscription is already held.
  def body(%{class: :subscribes_again} = k, planted?, _tag) do
    subscribe = fn indent ->
      case k.via do
        :each ->
          "#{indent}Enum.each(state.topics, fn topic -> Phoenix.PubSub.subscribe(:scenario_pubsub, topic) end)\n"

        :inline ->
          "#{indent}Phoenix.PubSub.subscribe(:scenario_pubsub, state.topics)\n"

        :helper_works ->
          "#{indent}join(state.topics)\n"
      end
    end

    # A helper that only subscribed would be read where it is called.
    join =
      if k.via == :helper_works,
        do:
          Scenarios.helper(
            :helper_works,
            "join(topics)",
            "Phoenix.PubSub.subscribe(:scenario_pubsub, topics)"
          ),
        else: ""

    {arm, again} =
      case k.timer do
        :send_interval ->
          {"    :timer.send_interval(5_000, self(), :registered)\n", ""}

        :send_after_loop ->
          {"    Process.send_after(self(), :registered, 5_000)\n",
           "    Process.send_after(self(), :registered, 5_000)\n"}
      end

    clauses =
      cond do
        planted? and k.plant == :no_gate ->
          "  def handle_info(:registered, state) do\n#{Scenarios.pre(k)}#{subscribe.("    ")}#{again}    {:noreply, %{state | registered: true}}\n  end\n"

        planted? ->
          "  def handle_info(:registered, %{registered: false} = state) do\n#{Scenarios.pre(k)}#{subscribe.("    ")}#{again}    {:noreply, state}\n  end\n" <>
            "  def handle_info(:registered, state) do\n#{again}    {:noreply, state}\n  end\n"

        k.repair == :closes_gate ->
          "  def handle_info(:registered, %{registered: false} = state) do\n#{Scenarios.pre(k)}#{subscribe.("    ")}#{again}    {:noreply, %{state | registered: true}}\n  end\n" <>
            "  def handle_info(:registered, state) do\n#{again}    {:noreply, state}\n  end\n"

        # The test is of a call's answer about the state, not of a field
        # against an atom: no gate, and nothing a clause could leave open.
        k.repair == :asks_state ->
          "  def handle_info(:registered, state) do\n#{Scenarios.pre(k)}" <>
            "    state =\n      if MapSet.member?(state.joined, :topics) do\n        state\n      else\n" <>
            subscribe.("        ") <>
            "        %{state | joined: MapSet.put(state.joined, :topics)}\n      end\n\n" <>
            "#{again}    {:noreply, state}\n  end\n"
      end

    "  use GenServer\n" <>
      "  @compile {:no_warn_undefined, [Phoenix.PubSub]}\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)\n" <>
      "  def init(topics) do\n#{arm}    {:ok, %{registered: false, topics: topics, joined: MapSet.new()}}\n  end\n" <>
      Scenarios.cast_clauses(k, "  def handle_cast(:poke, state), do: {:noreply, state}\n") <>
      clauses <>
      join
  end

  # A server that starts a task under a supervisor, unlinked, and has
  # no clause for what the task sends it: its reply, and the `:DOWN`
  # that comes in the reply's place when it crashes.
  def body(%{class: :nolink_untaken} = k, planted?, _tag) do
    repair = if planted?, do: :none, else: k.repair
    start = "Task.Supervisor.async_nolink(state.sup, work)"

    {work, state} =
      case repair do
        own when own in [:own_ref_guarded, :own_ref] ->
          {"    task = #{start}\n", "%{state | ref: task.ref}"}

        :handle_leaves ->
          {"    task = #{start}\n    ScenarioTasks.track(task)\n", "state"}

        :collected ->
          {"    task = #{start}\n    result = Task.yield(task, 5_000) || Task.shutdown(task)\n",
           "%{state | last: result}"}

        _dropped ->
          {"    #{start}\n", "state"}
      end

    work = Scenarios.pre(k) <> work

    {call, cast} =
      case k.callback do
        :handle_cast ->
          {"",
           "  def handle_cast({:run, work}, state) do\n#{work}    {:noreply, #{state}}\n  end\n"}

        :handle_call ->
          {"  def handle_call({:run, work}, _from, state) do\n#{work}    {:reply, :ok, #{state}}\n  end\n",
           "  def handle_cast(:poke, state), do: {:noreply, state}\n"}
      end

    any_ref =
      "  def handle_info({ref, result}, state) when is_reference(ref), do: {:noreply, %{state | last: result}}\n"

    down =
      "  def handle_info({:DOWN, _ref, :process, _pid, reason}, state), do: {:noreply, %{state | last: reason}}\n"

    clauses =
      case repair do
        :clauses ->
          any_ref <> down

        :own_ref_guarded ->
          "  def handle_info({ref, result}, %{ref: ref} = state) when is_reference(ref),\n" <>
            "    do: {:noreply, %{state | ref: nil, last: result}}\n" <> down

        :own_ref ->
          "  def handle_info({ref, result}, %{ref: ref} = state), do: {:noreply, %{state | ref: nil, last: result}}\n" <>
            down

        # The planted module's clauses, which a repair that keeps the
        # messages away leaves as they are.
        _as_planted ->
          case k.plant do
            :both -> ""
            :reply -> down
            :down -> any_ref
          end
      end

    "  use GenServer\n" <>
      "  @compile {:no_warn_undefined, [ScenarioTasks]}\n" <>
      "  def start_link(sup), do: GenServer.start_link(__MODULE__, sup)\n" <>
      "  def init(sup), do: {:ok, %{sup: sup, ref: nil, last: nil}}\n" <>
      call <>
      Scenarios.cast_clauses(k, cast) <>
      "  def handle_info(:tick, state), do: {:noreply, state}\n" <>
      clauses
  end

  # A server that starts a linked task, keeps its handle, and neither
  # awaits it nor has a clause for its reply.
  def body(%{class: :task_unawaited} = k, planted?, _tag) do
    work = "Task.async(fn -> Application.fetch_env!(:argus_scenario, key) end)"

    {start, fetch} =
      case k.start do
        :inline ->
          {work, ""}

        :other_module ->
          {"__MODULE__.Fetch.start(key)",
           "  defmodule Fetch do\n    def start(key), do: #{work}\n  end\n"}
      end

    clause =
      cond do
        planted? ->
          ""

        k.repair == :ref_clause ->
          "  def handle_info({ref, result}, state) when is_reference(ref), do: {:noreply, %{state | last: result}}\n"

        k.repair == :own_ref_guarded ->
          "  def handle_info({ref, result}, %{task: %{ref: ref}} = state) when is_reference(ref),\n" <>
            "    do: {:noreply, %{state | task: nil, last: result}}\n"

        k.repair == :own_ref ->
          "  def handle_info({ref, result}, %{task: %{ref: ref}} = state),\n" <>
            "    do: {:noreply, %{state | task: nil, last: result}}\n"

        k.repair == :open_tuple ->
          "  def handle_info(event, state) when is_tuple(event), do: {:noreply, %{state | last: event}}\n"
      end

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)\n" <>
      "  def init(_arg), do: {:ok, %{task: nil, last: nil}}\n" <>
      Scenarios.cast_clauses(
        k,
        "  def handle_cast({:fetch, key}, state) do\n#{Scenarios.pre(k)}    task = #{start}\n" <>
          "    {:noreply, %{state | task: task}}\n  end\n"
      ) <>
      "  def handle_info(:tick, state), do: {:noreply, state}\n" <>
      clause <>
      fetch
  end

  # A function that yields on a linked task and reads the yield for the
  # task's crash, which the link delivers to the function first.
  # Repaired by a task that is not linked.
  def body(%{class: :task_yielded} = k, planted?, _tag) do
    start = if planted?, do: "Task.Supervisor.async", else: "Task.Supervisor.async_nolink"

    work =
      case k.body do
        :raises -> "Application.fetch_env!(:argus_scenario, job)"
        :runs_fun -> "job.()"
      end

    arms = fn indent ->
      "#{indent}nil -> {:ok, :killed}\n#{indent}{:exit, reason} -> {:error, reason}\n" <>
        "#{indent}other -> other\n"
    end

    yielded = "Task.yield(task, 5_000) || Task.shutdown(task)"

    {read, helper} =
      case k.read do
        :owner ->
          {"    case #{yielded} do\n#{arms.("      ")}    end\n", ""}

        :handed ->
          {"    answer(#{yielded})\n",
           "  defp answer(yielded) do\n    case yielded do\n#{arms.("      ")}    end\n  end\n"}
      end

    "  def run(sup, job) do\n#{Scenarios.pre(k)}    task = #{start}(sup, fn -> #{work} end)\n" <>
      read <> "  end\n" <> helper
  end

  # A state machine that is sent a message none of its `:info` clauses
  # takes.
  def body(%{class: :statem_info} = k, planted?, _tag) do
    message =
      case k.message do
        :atom -> ":refresh"
        :tuple -> "{:refresh, 1}"
      end

    {source, data} =
      case k.source do
        :send ->
          {"    send(self(), #{message})\n", "%{arg: arg, last: nil}"}

        :send_after ->
          {"    Process.send_after(self(), #{message}, 1_000)\n", "%{arg: arg, last: nil}"}

        :port ->
          {"    port = Port.open({:spawn, arg}, [:binary])\n", "%{port: port, last: nil}"}
      end

    # The repair's clause, as `{event, data, answer}`.
    {event, held, answer} =
      case {k.source, k.message, k.repair} do
        # The port pinned to the one the data holds: a clause for any
        # pair would take every pair, and says nothing of a port.
        {:port, _message, _repair} ->
          {"{port, {:data, line}}", "%{port: port} = data", "{:keep_state, %{data | last: line}}"}

        {_source, :atom, :clause} ->
          {":refresh", "_data", ":keep_state_and_data"}

        {_source, :tuple, :clause} ->
          {"{:refresh, n}", "data", "{:keep_state, %{data | last: n}}"}

        {_source, :atom, :open} ->
          {"event", "data", "{:keep_state, %{data | last: event}}"}

        {_source, :tuple, :open} ->
          {"event", "data", "{:keep_state, %{data | last: event}}"}
      end

    guard =
      case {k.source, k.message, k.repair} do
        {:port, _message, _repair} -> ""
        {_source, :atom, :open} -> " when is_atom(event)"
        {_source, :tuple, :open} -> " when is_tuple(event)"
        _clause -> ""
      end

    clauses =
      case k.mode do
        :handle_event_function ->
          "  def handle_event({:call, from}, :get, _state, data), do: {:keep_state_and_data, [{:reply, from, data}]}\n" <>
            "  def handle_event(:info, :tick, _state, _data), do: :keep_state_and_data\n" <>
            if(planted?,
              do: "",
              else:
                "  def handle_event(:info, #{event}, _state, #{held})#{guard}, do: #{answer}\n"
            )

        :state_functions ->
          "  def idle({:call, from}, :get, data), do: {:keep_state_and_data, [{:reply, from, data}]}\n" <>
            "  def idle(:info, :tick, _data), do: :keep_state_and_data\n" <>
            if(planted?,
              do: "",
              else: "  def idle(:info, #{event}, #{held})#{guard}, do: #{answer}\n"
            )
      end

    "  @behaviour :gen_statem\n" <>
      "  def start_link(arg), do: :gen_statem.start_link(__MODULE__, arg, [])\n" <>
      "  def callback_mode, do: #{inspect(k.mode)}\n" <>
      "  def init(arg) do\n#{Scenarios.pre(k)}#{source}    {:ok, :idle, #{data}}\n  end\n" <>
      clauses
  end

  # A LiveView whose `mount/3` registers its process for messages on the
  # static render too, where the process is the HTTP connection's.
  # Repaired by registering only once connected.
  def body(%{class: :static_render} = k, planted?, _tag) do
    registration =
      case k.registration do
        :subscribe -> "Phoenix.PubSub.subscribe(:scenario_pubsub, \"hubs\")"
        :timer -> ":timer.send_interval(1_000, self(), :tick)"
        :monitor -> "Process.monitor(:scenario_hub)"
        :registry -> "Registry.register(ScenarioRegistry, \"hubs\", [])"
      end

    {registered, helper} =
      case k.where do
        :inline -> {registration, ""}
        :helper_works -> {"register()", Scenarios.helper(:helper_works, "register", registration)}
      end

    made =
      if planted?,
        do: "    #{registered}\n",
        else: "    if Phoenix.LiveView.connected?(socket) do\n      #{registered}\n    end\n\n"

    "  @behaviour Phoenix.LiveView\n" <>
      "  @compile {:no_warn_undefined, [Phoenix.PubSub, {Phoenix.LiveView, :connected?, 1}]}\n" <>
      "  def mount(_params, _session, socket) do\n#{Scenarios.pre(k)}#{made}    {:ok, socket}\n  end\n" <>
      helper
  end
end
