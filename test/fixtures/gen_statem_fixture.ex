defmodule Argus.Test.Fixtures.SimpleStatem do
  @moduledoc false
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :idle, %{}}

  def idle(:cast, :start, data) do
    {:next_state, :running, data}
  end

  def idle(:cast, _, data) do
    {:keep_state, data}
  end

  def running(:cast, :stop, data) do
    {:next_state, :idle, data}
  end

  def running(:cast, :finish, data) do
    {:stop, :normal, data}
  end

  @impl true
  def terminate(_reason, _state, _data), do: :ok
end

defmodule Argus.Test.Fixtures.TimeoutStatem do
  @moduledoc false
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :waiting, %{}}

  def waiting(:cast, :begin, data) do
    {:next_state, :processing, data, [{:state_timeout, 5000, :timeout}]}
  end

  def processing(:state_timeout, :timeout, data) do
    {:next_state, :waiting, data}
  end

  def processing(:cast, :done, data) do
    {:next_state, :waiting, data}
  end

  @impl true
  def terminate(_reason, _state, _data), do: :ok
end

defmodule Argus.Test.Fixtures.OrphanStateStatem do
  @moduledoc false
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  # init/1 declares :idle as the entry point — read directly, so :idle is
  # never mistaken for an unreachable state despite having no incoming
  # transition of its own.
  @impl true
  def init(_args), do: {:ok, :idle, %{}}

  def idle(:cast, :go, data) do
    {:next_state, :running, data}
  end

  def running(:cast, :stop, data) do
    {:next_state, :idle, data}
  end

  # Dead state: it returns a real gen_statem action (so it IS a state
  # function, not a helper), but no transition ever targets it and it is
  # not the initial state — genuinely unreachable dead code.
  def abandoned(:cast, :never, data) do
    {:next_state, :running, data}
  end

  @impl true
  def terminate(_reason, _state, _data), do: :ok
end

defmodule Argus.Test.Fixtures.DelegatingStatem do
  @moduledoc false
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :idle, %{}}

  # Both state functions delegate to a helper, so the extractor sees the
  # states but none of their transitions — an extraction gap, not a
  # machine with no edges. Must produce zero structural findings.
  #
  # The helper chain is two levels deep because an arity-3 helper is
  # itself picked up as a state function, and a recognizable return
  # tuple in it would count as an extracted transition.
  def idle(type, msg, data), do: dispatch(type, msg, data)
  def busy(type, msg, data), do: dispatch(type, msg, data)

  # Each helper does something of its own (a head that matches, a call
  # whose answer it goes on with): one that only hands on or only builds
  # the answer is read in the state function, transitions and all.
  defp dispatch(_type, _msg, %{} = data), do: keep(data)

  defp keep(data), do: {:keep_state, Map.delete(data, :pending)}

  @impl true
  def terminate(_reason, _state, _data), do: :ok
end

defmodule Argus.Test.Fixtures.PrivateHelperStatem do
  @moduledoc false
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :idle, %{items: []}}

  # Real states — exported, arity 3.
  def idle(:cast, :go, data), do: {:next_state, :running, normalize(data)}

  def running(:cast, :stop, data) do
    # An anonymous closure the compiler lifts to a private arity-3
    # top-level function (`-running/3-fun-0-`). It must not register as a
    # state.
    filtered = Enum.map(data.items, fn item -> {item, :running, data} end)
    # A locally-called, exported, arity-3 helper that returns a gen_statem
    # action tuple on the caller's behalf — the Redix `disconnect/3`
    # shape. It must not register as a state.
    finalize(%{data | items: filtered}, :idle, [])
  end

  def finalize(data, target, _opts) do
    {:next_state, target, data}
  end

  # A private arity-3 helper — same shape as a state function but not a
  # state. Must not register as a state.
  defp normalize(data, extra \\ [], _opts \\ []) do
    %{data | items: data.items ++ extra}
  end

  @impl true
  def terminate(_reason, _state, _data), do: :ok
end

defmodule Argus.Test.Fixtures.HandleEventStatem do
  @moduledoc false
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :handle_event_function

  # Single sentinel state, à la DBConnection.Connection. The body matches
  # many atoms (message tags, commands) that are NOT states — the old
  # atom-harvesting extraction wrongly registered each as a phantom state.
  @impl true
  def init(_args), do: {:ok, :no_state, %{}}

  @impl true
  def handle_event({:call, from}, :connect, :no_state, data) do
    {:keep_state, data, [{:reply, from, :ok}]}
  end

  def handle_event(:info, {:DOWN, _ref, :process, _pid, _reason}, :no_state, data) do
    {:stop, :shutdown, data}
  end

  def handle_event(:info, {:EXIT, _pid, _reason}, :no_state, data) do
    {:keep_state, data}
  end

  def handle_event(:cast, :ping, :no_state, _data) do
    :keep_state_and_data
  end

  @impl true
  def terminate(_reason, _state, _data), do: :ok
end

defmodule Argus.Test.Fixtures.AsymmetricInfoStatem do
  @moduledoc """
  The Redix Cluster.Manager shape: two states end with an :info catch-all,
  the third does not, and a stray message in that state is a crash.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :disconnected, %{}}

  def disconnected(:cast, :connect, data), do: {:next_state, :ready, data}
  def disconnected(:info, _msg, _data), do: :keep_state_and_data

  def ready(:cast, :disconnect, data), do: {:next_state, :cooling_down, data}
  def ready(:info, {:DOWN, _ref, :process, _pid, _reason}, data), do: {:keep_state, data}

  def cooling_down(:cast, :connect, data), do: {:next_state, :ready, data}
  def cooling_down(:info, _msg, _data), do: :keep_state_and_data
end

defmodule Argus.Test.Fixtures.SymmetricInfoStatem do
  @moduledoc false
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :disconnected, %{}}

  def disconnected(:cast, :connect, data), do: {:next_state, :ready, data}
  def disconnected(:info, _msg, _data), do: :keep_state_and_data

  def ready(:cast, :disconnect, data), do: {:next_state, :disconnected, data}
  def ready(:info, {:DOWN, _ref, :process, _pid, _reason}, data), do: {:keep_state, data}
  def ready(:info, _msg, _data), do: :keep_state_and_data
end

defmodule Argus.Test.Fixtures.DataPatternInfoStatem do
  @moduledoc """
  Catch-alls that ask something of the machine's data or state and
  nothing of the content: `ready/3` destructures the data, and
  handle_event/4 of `OneStateInfoStatem` names the one state it has.
  `busy/3` tests the content, and is no catch-all.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :ready, %{events: []}}

  def ready(:cast, :work, data), do: {:next_state, :busy, data}

  def ready(:info, msg, %{events: events} = data),
    do: {:keep_state, %{data | events: [msg | events]}}

  def busy(:cast, :done, data), do: {:next_state, :ready, data}
  def busy(:info, {:progress, _n}, %{events: _} = data), do: {:keep_state, data}
end

defmodule Argus.Test.Fixtures.OneStateInfoStatem do
  @moduledoc false
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :handle_event_function

  @impl true
  def init(_args), do: {:ok, :only, %{events: []}}

  @impl true
  def handle_event(:info, msg, :only, %{events: events} = data),
    do: {:keep_state, %{data | events: [msg | events]}}

  def handle_event({:call, from}, :ping, :only, _data),
    do: {:keep_state_and_data, [{:reply, from, :pong}]}
end

defmodule Argus.Test.Fixtures.TimeoutMismatchStatem do
  @moduledoc """
  The Postgrex SimpleConnection shape: a {:timeout, ms, content} action
  is armed, and the handler is written for event type :info.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :handle_event_function

  @impl true
  def init(_args), do: {:ok, :connected, %{}}

  @impl true
  def handle_event(:cast, :activity, :connected, data) do
    {:keep_state, data, [{:timeout, 1000, nil}]}
  end

  def handle_event(:info, :timeout, :connected, data) do
    {:keep_state, Map.put(data, :pinged, true)}
  end

  def handle_event(:info, _msg, :connected, _data), do: :keep_state_and_data
end

defmodule Argus.Test.Fixtures.TimeoutHandledStatem do
  @moduledoc false
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :handle_event_function

  @impl true
  def init(_args), do: {:ok, :connected, %{}}

  @impl true
  def handle_event(:cast, :activity, :connected, data) do
    {:keep_state, data, [{:timeout, 1000, nil}]}
  end

  def handle_event(:timeout, nil, :connected, data) do
    {:keep_state, Map.put(data, :pinged, true)}
  end

  def handle_event(:info, _msg, :connected, _data), do: :keep_state_and_data
end

defmodule Argus.Test.Fixtures.GenericTimeoutMismatchStatem do
  @moduledoc """
  A generic timeout {{:timeout, :backoff}, ms, content} is armed, and
  the handler is written for the :timeout atom: the event arrives as
  {:timeout, :backoff}.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :handle_event_function

  @impl true
  def init(_args), do: {:ok, :disconnected, %{backoff: 100}}

  @impl true
  def handle_event(:internal, :connect, :disconnected, data) do
    {:keep_state, data, {{:timeout, :backoff}, data.backoff, nil}}
  end

  def handle_event(:timeout, nil, :disconnected, data) do
    {:keep_state, data, {:next_event, :internal, :connect}}
  end

  def handle_event(:info, _msg, _state, _data), do: :keep_state_and_data
end

defmodule Argus.Test.Fixtures.GenericTimeoutHandledStatem do
  @moduledoc """
  Postgrex.ReplicationConnection, Finch.HTTP2.Pool: the generic timeout
  is matched by a tuple head whose name varies, which compiles to a
  get_tuple_element and an atom test rather than is_tagged_tuple.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :handle_event_function

  @impl true
  def init(_args), do: {:ok, :disconnected, %{backoff: 100}}

  @impl true
  def handle_event(:internal, :connect, :disconnected, data) do
    {:keep_state, data, {{:timeout, :backoff}, data.backoff, nil}}
  end

  def handle_event({:timeout, name}, nil, :disconnected, data) do
    {:keep_state, Map.put(data, :last, name), {:next_event, :internal, :connect}}
  end

  def handle_event(:info, _msg, _state, _data), do: :keep_state_and_data
end

defmodule Argus.Test.Fixtures.UnrepliedCallStatem do
  @moduledoc false
  # finch#213: a cancel while disconnected returns :keep_state_and_data and
  # the caller waits forever.
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :disconnected, %{requests: %{}}}

  def disconnected({:call, from}, {:request, _req}, data) do
    {:keep_state, data, [{:reply, from, {:error, :disconnected}}]}
  end

  def disconnected({:call, _from}, {:cancel, _ref}, _data) do
    :keep_state_and_data
  end

  def disconnected(:info, :connect, data) do
    {:next_state, :connected, data}
  end

  def connected({:call, from}, {:request, req}, data) do
    {:keep_state, %{data | requests: Map.put(data.requests, req, from)}}
  end

  def connected({:call, from}, {:cancel, ref}, data) do
    :gen_statem.reply(from, :ok)
    {:keep_state, %{data | requests: Map.delete(data.requests, ref)}}
  end

  def connected({:call, _from}, :later, _data) do
    {:keep_state_and_data, [:postpone]}
  end

  def connected(:info, :disconnect, data) do
    {:next_state, :disconnected, data}
  end
end

defmodule Argus.Test.Fixtures.PendingCallStatem do
  @moduledoc false
  # A call clause that parks `from` in its data for a later reply. The
  # multi-line body saves the event to a y register and reads `from` from
  # there, not from {x,0}.
  @behaviour :gen_statem

  def start_link(_opts), do: :gen_statem.start_link({:local, __MODULE__}, __MODULE__, [], [])

  def drain(expected), do: :gen_statem.call(__MODULE__, {:drain, expected}, 60_000)

  @impl :gen_statem
  def callback_mode, do: :handle_event_function

  @impl :gen_statem
  def init(_opts), do: {:ok, :rising, %{count: 0, pending: nil}}

  @impl :gen_statem
  def handle_event({:call, from}, {:drain, expected}, _phase, data) do
    if data.count >= expected do
      {:keep_state_and_data, [{:reply, from, data.count}]}
    else
      {:keep_state, %{data | pending: {from, expected}}}
    end
  end

  # `from` lives in a y register across the local call and reaches
  # Map.put through an x register afterwards: kept.
  def handle_event({:call, from}, :later, _phase, data) do
    data = bump(data)
    {:keep_state, Map.put(data, :waiting, from)}
  end

  def handle_event(:cast, :pulse, phase, data) do
    data = bump(data)

    case data.pending do
      {from, expected} when data.count >= expected ->
        {:next_state, phase, %{data | pending: nil}, [{:reply, from, data.count}]}

      _ ->
        {:next_state, phase, data}
    end
  end

  defp bump(data), do: %{data | count: data.count + 1}
end

defmodule Argus.Test.Fixtures.ClosedForeverStatem do
  @moduledoc """
  A machine that closes and never stops: `:closed` is entered from
  `:open` and every one of its clauses keeps the state, so the process
  idles forever once it gets there (terminal_without_stop). `:abandoned`
  is a dead state whose catch-all keeps the state: its own self-loop is
  no way in (unreachable_state).
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :open, %{}}

  def open(:cast, :close, data), do: {:next_state, :closed, data}
  def open(:cast, _msg, data), do: {:keep_state, data}

  def closed({:call, from}, _msg, _data), do: {:keep_state_and_data, [{:reply, from, :closed}]}
  def closed(_type, _msg, data), do: {:keep_state, data}

  def abandoned(:cast, :resume, data), do: {:next_state, :open, data}
  def abandoned(_type, _msg, _data), do: :keep_state_and_data

  @impl true
  def terminate(_reason, _state, _data), do: :ok
end

defmodule Argus.Test.Fixtures.HelperTransitionStatem do
  @moduledoc """
  Quiet for both structural rules. `:disconnected` is entered only
  through `disconnect/2`, a helper that builds the transition on its
  caller's behalf, so it is reachable though no state function names
  it. `:connected` leaves only through that helper and keeps its state
  otherwise, so it is not terminal. `:waiting` returns what another
  module's function returns in one clause: that may leave it.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :connecting, %{}}

  def connecting(:cast, :up, data), do: {:next_state, :connected, data}
  def connecting(:cast, :waiting, data), do: {:next_state, :waiting, data}
  def connecting(_type, _msg, data), do: {:keep_state, data}

  def connected(:info, {:tcp_closed, _socket}, data), do: disconnect(data, :closed)
  def connected(_type, _msg, data), do: {:keep_state, data}

  def disconnected(:cast, :retry, data), do: {:next_state, :connecting, data}
  def disconnected(_type, _msg, data), do: {:keep_state, data}

  def waiting(:cast, {:handoff, handler}, data), do: handler.handle(data)
  def waiting(_type, _msg, data), do: {:keep_state, data}

  defp disconnect(data, reason), do: {:next_state, :disconnected, Map.put(data, :reason, reason)}

  @impl true
  def terminate(_reason, _state, _data), do: :ok
end

defmodule Argus.Test.Fixtures.RestingStatem do
  @moduledoc """
  Quiet: a machine with one state it never leaves is a server, not a
  machine stuck in a terminal state; its state is entered by no other.
  `ready` also re-enters itself by name, which is no way out.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :ready, %{}}

  def ready(:cast, :tick, data), do: {:next_state, :ready, data}
  def ready(_type, _msg, data), do: {:keep_state, data}

  @impl true
  def terminate(_reason, _state, _data), do: :ok
end

defmodule Argus.Test.Fixtures.DelegatedAbyssStatem do
  @moduledoc """
  encore's Rondo.Broken: `:abyss` is entered from `:start` and hands
  every event to a private helper that keeps the state, so its function
  returns no action of its own and is recognised only as a transition's
  target. It never leaves and never stops (terminal_without_stop).
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_opts), do: {:ok, :start, %{}}

  def start({:call, from}, :descend, data),
    do: {:next_state, :abyss, data, [{:reply, from, :descending}]}

  def abyss(event_type, event, data), do: linger(event_type, event, data)

  # Map.put compiles to a map update whose {:badmap, _} raise is the
  # function's last call: a raise returns nothing.
  defp linger({:call, from}, :probe, data) do
    count = Map.get(data, :probes, 0) + 1
    :gen_statem.reply(from, {:lingering, count})
    {:keep_state, Map.put(data, :probes, count)}
  end

  defp linger(_event_type, _event, data), do: {:keep_state, data}

  @impl true
  def terminate(_reason, _state, _data), do: :ok
end

defmodule Argus.Test.Fixtures.StatemDataFromArgs do
  @moduledoc false
  @behaviour :gen_statem

  # {ok, State, Data} with Data the start's argument: a three-element :ok
  # tuple whose last element no return spells, which is no timeout.
  @impl true
  def callback_mode, do: :handle_event_function

  @impl true
  def init(data), do: {:ok, :idle, data}

  @impl true
  def handle_event(:info, :tick, _state, data), do: {:keep_state, data}
end

defmodule Argus.Test.Fixtures.TargetParamStatem do
  @moduledoc """
  ra's shape: every transition goes through a private helper that builds
  `{:next_state, target, data}` from the target its callers hand it, one
  of them through a second helper. :orphan is entered by no call.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :follower, %{}}

  def follower(:cast, :timeout, data), do: next_state(:candidate, data)

  def candidate(:cast, :won, data), do: next_state(:leader, data)
  def candidate(:cast, :lost, data), do: next_state(:follower, data)

  def leader(:cast, :step_down, data), do: step_down(:follower, data)
  def leader(:cast, :lost_quorum, data), do: step_down(:candidate, data)

  def orphan(:cast, _event, data), do: {:keep_state, data}

  defp step_down(to, data), do: next_state(to, Map.put(data, :leader, nil))

  defp next_state(to, data), do: {:next_state, to, data}

  @impl true
  def terminate(_reason, _state, _data), do: :ok
end

defmodule Argus.Test.Fixtures.EventTargetStatem do
  @moduledoc """
  TargetParamStatem's twin whose follower hands the helper a state the
  event names: the target is the event's, any state may be entered.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :follower, %{}}

  def follower(:cast, {:goto, state}, data), do: next_state(state, data)

  def candidate(:cast, :won, data), do: next_state(:follower, data)

  def orphan(:cast, _event, data), do: {:keep_state, data}

  defp next_state(to, data), do: {:next_state, to, data}

  @impl true
  def terminate(_reason, _state, _data), do: :ok
end

defmodule Argus.Test.Fixtures.CatchAllCallStatem do
  @moduledoc """
  erlang_quic's quic_h3_connection: `waiting` answers the calls it
  expects, one with what another call returns, and its last clause takes
  every other event, an unexpected call among them, without replying.
  `running` replies in its catch-all. `logging`'s catch-all logs, Supavisor's
  DbHandler shape, and its log call places it. `sharing` has two clauses
  sharing their call tests and parting on the data, the second of which
  never replies, beside its catch-all: two findings.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :waiting, %{conn: nil, settings: %{}}}

  def waiting({:call, from}, :settings, data),
    do: {:keep_state_and_data, [{:reply, from, data.settings}]}

  def waiting({:call, from}, :accepted, %{conn: conn}),
    do: {:keep_state_and_data, [{:reply, from, :persistent_term.get({__MODULE__, conn}, false)}]}

  def waiting(:cast, :go, data), do: {:next_state, :running, data}
  def waiting(_type, _event, _data), do: :keep_state_and_data

  def running({:call, from}, _request, _data),
    do: {:keep_state_and_data, [{:reply, from, {:error, :unexpected}}]}

  def running(_type, _event, _data), do: :keep_state_and_data

  def sharing({:call, from}, {:get, key}, %{ready: true}),
    do: {:keep_state_and_data, [{:reply, from, key}]}

  def sharing({:call, _from}, {:get, _key}, data), do: {:keep_state, Map.put(data, :asked, true)}
  def sharing(_type, _event, _data), do: :keep_state_and_data

  def logging({:call, from}, :ping, _data), do: {:keep_state_and_data, [{:reply, from, :pong}]}

  def logging(type, event, _data) do
    :logger.debug(~c"unexpected ~p ~p", [type, event])
    :keep_state_and_data
  end
end

defmodule Argus.Test.Fixtures.StoppingEnterStatem do
  @moduledoc """
  erlang_quic's quic_connection: with state enter calls, `:closed` stops
  the machine on entry, so its catch-all never takes a call. `:draining`
  stops on entry only when nothing is pending: a call can reach its
  catch-all, which never replies.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: [:state_functions, :state_enter]

  @impl true
  def init(_args), do: {:ok, :open, %{pending: []}}

  def open(:enter, _old, _data), do: :keep_state_and_data

  def open({:call, from}, _request, data),
    do: {:next_state, :draining, data, [{:reply, from, :ok}]}

  def open(_type, _event, _data), do: :keep_state_and_data

  def draining(:enter, _old, %{pending: []} = data), do: {:stop, :normal, data}
  def draining(:enter, _old, _data), do: {:keep_state_and_data, [{:state_timeout, 100, :flush}]}
  def draining(:state_timeout, :flush, data), do: {:next_state, :closed, data}

  def draining({:call, from}, :status, _data),
    do: {:keep_state_and_data, [{:reply, from, :draining}]}

  def draining(_type, _event, _data), do: :keep_state_and_data

  def closed(:enter, _old, data), do: {:stop, :normal, data}
  def closed({:call, from}, :status, _data), do: {:keep_state_and_data, [{:reply, from, :closed}]}
  def closed(_type, _event, _data), do: :keep_state_and_data
end

defmodule Argus.Test.Fixtures.NoEnterCallsStatem do
  @moduledoc """
  StoppingEnterStatem's `closed` without state enter calls: gen_statem
  never calls `closed(:enter, ...)`, so a call reaches the catch-all.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: :state_functions

  @impl true
  def init(_args), do: {:ok, :open, %{}}

  def open({:call, from}, :close, data), do: {:next_state, :closed, data, [{:reply, from, :ok}]}
  def open({:call, from}, _request, _data), do: {:keep_state_and_data, [{:reply, from, :open}]}

  def closed(:enter, _old, data), do: {:stop, :normal, data}
  def closed({:call, from}, :status, _data), do: {:keep_state_and_data, [{:reply, from, :closed}]}
  def closed(_type, _event, _data), do: :keep_state_and_data
end

defmodule Argus.Test.Fixtures.KeyEnterStatem do
  @moduledoc """
  `:closed` stops on entry only when its data holds an error: entered
  without one, it stays, and an unexpected call reaches its catch-all.
  """
  @behaviour :gen_statem

  @impl true
  def callback_mode, do: [:state_functions, :state_enter]

  @impl true
  def init(_args), do: {:ok, :closed, %{}}

  def closed(:enter, _old, %{error: reason} = data), do: {:stop, reason, data}
  def closed(:enter, _old, _data), do: :keep_state_and_data

  def closed({:call, from}, :status, _data),
    do: {:keep_state_and_data, [{:reply, from, :closed}]}

  def closed(_type, _event, _data), do: :keep_state_and_data
end

defmodule Argus.Test.Fixtures.StructEnterStatem do
  @moduledoc """
  erlang_quic's quic_h3_connection `closing`: the enter clause that
  stops names the machine's own struct, which its data always is.
  """
  @behaviour :gen_statem

  defstruct conn: nil

  @impl true
  def callback_mode, do: [:state_functions, :state_enter]

  @impl true
  def init(_args), do: {:ok, :open, %__MODULE__{}}

  def open(:enter, _old, _data), do: :keep_state_and_data

  def open({:call, from}, _request, data),
    do: {:next_state, :closing, data, [{:reply, from, :ok}]}

  def closing(:enter, _old, %__MODULE__{conn: conn}) do
    send(self(), {:closed, conn})
    {:stop, :normal}
  end

  def closing({:call, from}, :status, _data),
    do: {:keep_state_and_data, [{:reply, from, :closing}]}

  def closing(_type, _event, _data), do: :keep_state_and_data
end
