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
end
