defmodule Argus.Test.Fixtures.Kinds.StatemTargets do
  @moduledoc """
  A state machine whose transitions a helper builds from the target its
  callers hand it, with a state `orphan` no call names. Where every
  target is a state's name, `orphan` is entered by nothing. Where one
  is not known (no state's name, a term that is no atom, the event's own,
  built by a helper from the data, or made by a function callers out of
  view may reach), any state may be entered and none is reported.
  """

  defmodule Known do
    @moduledoc "Reported: each call hands the helper a state's name, and none `orphan`."
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :state_functions

    @impl true
    def init(_args), do: {:ok, :follower, %{}}

    def follower(:cast, :timeout, data), do: next_state(:candidate, data)

    def candidate(:cast, :lost, data), do: next_state(:follower, data)

    def orphan(:cast, _event, data), do: {:keep_state, data}

    defp next_state(to, data), do: {:next_state, to, Map.put(data, :entered, to)}

    @impl true
    def terminate(_reason, _state, _data), do: :ok
  end

  defmodule NamesNoState do
    @moduledoc "Quiet: one call hands the helper an atom that names no state function."
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :state_functions

    @impl true
    def init(_args), do: {:ok, :follower, %{}}

    def follower(:cast, :timeout, data), do: next_state(:candidate, data)
    def follower(:cast, :retire, data), do: next_state(:retired, data)

    def candidate(:cast, :lost, data), do: next_state(:follower, data)

    def orphan(:cast, _event, data), do: {:keep_state, data}

    defp next_state(to, data), do: {:next_state, to, Map.put(data, :entered, to)}

    @impl true
    def terminate(_reason, _state, _data), do: :ok
  end

  defmodule HandsATerm do
    @moduledoc "Quiet: one call hands the helper a term that is no atom, which no state function is named by."
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :state_functions

    @impl true
    def init(_args), do: {:ok, :follower, %{}}

    def follower(:cast, :timeout, data), do: next_state(:candidate, data)
    def follower(:cast, :wait, data), do: next_state({:waiting, 1}, data)
    def candidate(:cast, :lost, data), do: next_state(:follower, data)

    def orphan(:cast, _event, data), do: {:keep_state, data}

    defp next_state(to, data), do: {:next_state, to, Map.put(data, :entered, to)}

    @impl true
    def terminate(_reason, _state, _data), do: :ok
  end

  defmodule EventNamesTarget do
    @moduledoc "Quiet: one call hands on the event, which the sender chooses."
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :state_functions

    @impl true
    def init(_args), do: {:ok, :follower, %{}}

    def follower(:cast, :timeout, data), do: next_state(:candidate, data)
    def follower(:info, event, data), do: next_state(event, data)

    def candidate(:cast, :lost, data), do: next_state(:follower, data)

    def orphan(:cast, _event, data), do: {:keep_state, data}

    defp next_state(to, data), do: {:next_state, to, Map.put(data, :entered, to)}

    @impl true
    def terminate(_reason, _state, _data), do: :ok
  end

  defmodule HelperReadsData do
    @moduledoc "Quiet: a second helper builds its transition from a field of the data."
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :state_functions

    @impl true
    def init(_args), do: {:ok, :follower, %{}}

    def follower(:cast, :timeout, data), do: next_state(:candidate, data)
    def follower(:cast, :resume, data), do: resume(data)

    def candidate(:cast, :lost, data), do: next_state(:follower, data)

    def orphan(:cast, _event, data), do: {:keep_state, data}

    defp resume(data), do: {:next_state, data.last, data}

    defp next_state(to, data), do: {:next_state, to, Map.put(data, :entered, to)}

    @impl true
    def terminate(_reason, _state, _data), do: :ok
  end

  defmodule EnteredFromOutside do
    @moduledoc "Quiet: an exported function nothing in view calls builds the way into `orphan`."
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :state_functions

    @impl true
    def init(_args), do: {:ok, :follower, %{}}

    def follower(:cast, :timeout, data), do: next_state(:candidate, data)

    def candidate(:cast, :lost, data), do: next_state(:follower, data)

    def orphan(:cast, _event, data), do: {:keep_state, data}

    def abandon(data), do: {:next_state, :orphan, data}

    defp next_state(to, data), do: {:next_state, to, Map.put(data, :entered, to)}

    @impl true
    def terminate(_reason, _state, _data), do: :ok
  end
end
