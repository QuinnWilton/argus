defmodule Argus.Test.Fixtures.Kinds.LatePair do
  @moduledoc """
  A server that subscribes and then waits, for a second, for a pair of
  any tag. An event that arrives after the wait is left for
  `handle_info/2`: a clause for any pair takes it, and a callback with
  clauses for other messages alone crashes on it.
  """

  defmodule TakesAnyPair do
    @moduledoc "Quiet: `handle_info/2` has a clause for a pair of any tag."
    use GenServer
    @compile {:no_warn_undefined, [Phoenix.PubSub]}

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_call(:next, _from, state) do
      Phoenix.PubSub.subscribe(:kinds_late_bus, "events")

      answer =
        receive do
          {_topic, payload} -> payload
        after
          1_000 -> :timeout
        end

      {:reply, answer, state}
    end

    @impl true
    def handle_info({_topic, _payload}, state), do: {:noreply, state}
  end

  defmodule TakesTicksAlone do
    @moduledoc "Reported: `handle_info/2` has a clause for `:tick` and nothing else."
    use GenServer
    @compile {:no_warn_undefined, [Phoenix.PubSub]}

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(arg), do: {:ok, arg}

    @impl true
    def handle_call(:next, _from, state) do
      Phoenix.PubSub.subscribe(:kinds_late_bus, "events")

      answer =
        receive do
          {_topic, payload} -> payload
        after
          1_000 -> :timeout
        end

      {:reply, answer, state}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, state}
  end

  defmodule MachineTakesAnyPair do
    @moduledoc "Quiet: the state machine's one state takes an `:info` that is a pair of any tag."
    @behaviour :gen_statem
    @compile {:no_warn_undefined, [Phoenix.PubSub]}

    def start_link(arg), do: :gen_statem.start_link(__MODULE__, arg, [])

    @impl true
    def callback_mode, do: :state_functions

    @impl true
    def init(arg), do: {:ok, :idle, arg}

    def idle({:call, from}, :next, data) do
      Phoenix.PubSub.subscribe(:kinds_late_bus, "events")

      answer =
        receive do
          {_topic, payload} -> payload
        after
          1_000 -> :timeout
        end

      {:keep_state, data, [{:reply, from, answer}]}
    end

    def idle(:info, {_topic, _payload}, data), do: {:keep_state, data}
  end

  defmodule MachineTakesTicksAlone do
    @moduledoc "Reported: the state takes the `:info` `:tick` and no other."
    @behaviour :gen_statem
    @compile {:no_warn_undefined, [Phoenix.PubSub]}

    def start_link(arg), do: :gen_statem.start_link(__MODULE__, arg, [])

    @impl true
    def callback_mode, do: :state_functions

    @impl true
    def init(arg), do: {:ok, :idle, arg}

    def idle({:call, from}, :next, data) do
      Phoenix.PubSub.subscribe(:kinds_late_bus, "events")

      answer =
        receive do
          {_topic, payload} -> payload
        after
          1_000 -> :timeout
        end

      {:keep_state, data, [{:reply, from, answer}]}
    end

    def idle(:info, :tick, data), do: {:keep_state, data}
  end
end
