defmodule Argus.Test.Fixtures.Kinds.SelfMessage do
  @moduledoc """
  Where a server's messages to itself come from, and whether a clause
  that takes one can run again. Distilled from aprs.me, whose LiveViews
  re-arm their timers from helpers and whose broadcasts go out through a
  task wrapper around a wrapper of `Phoenix.PubSub.broadcast/3`, and
  from Anubis's session server.
  """

  defmodule RearmsInCatchAll do
    @moduledoc """
    A helper called from a clause that takes any message arms `:tick`:
    whichever message arrived, the callback may have sent it.
    """
    use GenServer

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_info(_message, state) do
      rearm()
      {:noreply, state}
    end

    defp rearm, do: Process.send_after(self(), :tick, 1_000)
  end

  defmodule RearmsInClause do
    @moduledoc "The same helper called from the clause that takes `:tick`: that clause sent it."
    use GenServer

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_info(:tick, state) do
      rearm()
      {:noreply, state}
    end

    def handle_info(:stop, state), do: {:stop, :normal, state}

    defp rearm, do: Process.send_after(self(), :tick, 1_000)
  end

  defmodule RearmsInClosure do
    @moduledoc "A closure the clause that takes `:sweep` hands to `Enum` arms `:expire`."
    use GenServer

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_info(:sweep, items) do
      Enum.each(items, fn item -> Process.send_after(self(), {:expire, item}, 1_000) end)
      {:noreply, items}
    end

    def handle_info({:expire, item}, items), do: {:noreply, List.delete(items, item)}
  end

  defmodule CastsWhatItWasSent do
    @moduledoc "A cast to itself of a request it was handed: any `handle_cast/2` clause may take it."
    use GenServer

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_info({:retry, request}, state) do
      GenServer.cast(self(), request)
      {:noreply, state}
    end

    @impl true
    def handle_cast(:flush, state), do: {:noreply, flush(state)}
    def handle_cast(:reset, _state), do: {:noreply, flush([])}

    defp flush(state), do: Application.get_env(:argus_fixture, :flushed, state)
  end

  defmodule CastsFlush do
    @moduledoc "The same cast with the request spelled: the clause for `:flush` takes it."
    use GenServer

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_info({:retry, _request}, state) do
      GenServer.cast(self(), :flush)
      {:noreply, state}
    end

    @impl true
    def handle_cast(:flush, state), do: {:noreply, flush(state)}
    def handle_cast(:reset, _state), do: {:noreply, flush([])}

    defp flush(state), do: Application.get_env(:argus_fixture, :flushed, state)
  end

  defmodule Bus do
    @moduledoc "A wrapper of the broadcast, and a wrapper of that one that goes through a task."
    @compile {:no_warn_undefined, [Phoenix.PubSub]}

    def broadcast(topic, message), do: Phoenix.PubSub.broadcast(:fixture_pubsub, topic, message)

    def relay(topic, message), do: broadcast(topic, message)

    def broadcast_async(topic, message) do
      Task.start(fn -> broadcast(topic, message) end)
    end
  end

  defmodule Announcer do
    @moduledoc "Publishes `:reload` through both wrappers."
    alias Argus.Test.Fixtures.Kinds.SelfMessage.Bus

    def announce, do: Bus.relay("config", :reload)
  end

  defmodule AsyncAnnouncer do
    @moduledoc "Publishes `:rebuild` through the wrapper that broadcasts from a task."
    alias Argus.Test.Fixtures.Kinds.SelfMessage.Bus

    def announce, do: Bus.broadcast_async("config", :rebuild)
  end

  defmodule LoadsOnce do
    @moduledoc "init/1 sends `:warm` once and nothing else does: the clause runs once."
    use GenServer

    @impl true
    def init(arg) do
      send(self(), :warm)
      {:ok, arg}
    end

    @impl true
    def handle_info(:warm, state), do: {:noreply, load(state)}

    defp load(state), do: Application.get_env(:argus_fixture, :cache, state)
  end

  defmodule LoadsOnBroadcast do
    @moduledoc """
    The same server for `:reload`, which the announcer also publishes:
    the clause runs each time another process broadcasts.
    """
    use GenServer

    @impl true
    def init(arg) do
      send(self(), :reload)
      {:ok, arg}
    end

    @impl true
    def handle_info(:reload, state), do: {:noreply, load(state)}

    defp load(state), do: Application.get_env(:argus_fixture, :cache, state)
  end

  defmodule LoadsOnTaskBroadcast do
    @moduledoc """
    The same server for `:rebuild`, which reaches the broadcast through
    a closure a task runs, as aprs.me's broadcasts do.
    """
    use GenServer

    @impl true
    def init(arg) do
      send(self(), :rebuild)
      {:ok, arg}
    end

    @impl true
    def handle_info(:rebuild, state), do: {:noreply, load(state)}

    defp load(state), do: Application.get_env(:argus_fixture, :cache, state)
  end

  defmodule ArmsTaggedTuple do
    @moduledoc "A helper arms the message it is handed: a tuple its caller tags `:poll`."
    use GenServer

    @impl true
    def init(source) do
      arm({:poll, source})
      {:ok, source}
    end

    @impl true
    def handle_info({:poll, _source}, state), do: {:noreply, state}

    # The yield keeps the helper a function of its own: a helper that only
    # arms is read at its callers, where the message is spelled.
    defp arm(message) do
      timer = Process.send_after(self(), message, 1_000)
      :erlang.yield()
      timer
    end
  end

  defmodule ArmsWhatItComputes do
    @moduledoc "The same helper handed a message its caller computes: one of any tag."
    use GenServer

    @impl true
    def init(source) do
      arm(next(source))
      {:ok, source}
    end

    @impl true
    def handle_info(_message, state), do: {:noreply, state}

    defp next(source), do: {source, :erlang.unique_integer()}
    # The yield keeps the helper a function of its own: a helper that only
    # arms is read at its callers, where the message is spelled.
    defp arm(message) do
      timer = Process.send_after(self(), message, 1_000)
      :erlang.yield()
      timer
    end
  end

  defmodule ArmsFifthArgument do
    @moduledoc """
    A helper whose message is its fifth parameter, past the positions a
    call's arguments are read at: one of any tag, whatever is spelled.
    """
    use GenServer

    @impl true
    def init(source) do
      arm(source, :low, 1_000, [], :poll)
      {:ok, source}
    end

    @impl true
    def handle_info(_message, state) do
      arm(state, :high, 10, [], :sweep)
      {:noreply, state}
    end

    # The yield keeps the helper a function of its own: a helper that only
    # arms is read at its callers, where the message is spelled.
    defp arm(_source, _priority, delay, _options, message) do
      timer = Process.send_after(self(), message, delay)
      :erlang.yield()
      timer
    end
  end

  defmodule HandsEventOn do
    @moduledoc """
    A state machine whose `handle_event/4` answers a ping and hands any
    other event, its type and its content, to the function of the same
    name in another module: that function is where its clauses are.
    """
    @behaviour :gen_statem

    alias Argus.Test.Fixtures.Kinds.SelfMessage.HandsEventOn.Events

    @impl true
    def callback_mode, do: :handle_event_function

    @impl true
    def init(_arg), do: {:ok, :idle, %{}}

    @impl true
    def handle_event({:call, from}, :ping, _state, data),
      do: {:keep_state, data, [{:reply, from, :pong}]}

    def handle_event(type, content, state, data),
      do: Events.handle_event(type, content, state, data)

    defmodule Events do
      @moduledoc "The clauses `HandsEventOn` hands its events to."
      def handle_event(:cast, :start, :idle, data),
        do: {:keep_state, data, [{:next_event, :internal, :go}]}

      def handle_event(:internal, :go, :idle, data), do: {:next_state, :busy, data}
      def handle_event(_type, _content, _state, data), do: {:keep_state, data}
    end
  end

  defmodule HandsContentOn do
    @moduledoc """
    Beside it: the content alone is handed on, to a function of another
    name. The clauses stay `handle_event/4`'s.
    """
    @behaviour :gen_statem

    alias Argus.Test.Fixtures.Kinds.SelfMessage.HandsContentOn.Events

    @impl true
    def callback_mode, do: :handle_event_function

    @impl true
    def init(_arg), do: {:ok, :idle, %{}}

    @impl true
    def handle_event({:call, from}, :ping, _state, data),
      do: {:keep_state, data, [{:reply, from, :pong}]}

    def handle_event(_type, content, state, data), do: Events.on(content, state, data)

    defmodule Events do
      @moduledoc "What `HandsContentOn` does with an event's content."
      def on(:start, :idle, data), do: {:keep_state, data, [{:next_event, :internal, :go}]}
      def on(:go, :idle, data), do: {:next_state, :busy, data}
      def on(_content, _state, data), do: {:keep_state, data}
    end
  end
end
