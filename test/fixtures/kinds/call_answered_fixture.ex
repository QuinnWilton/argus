defmodule Argus.Test.Fixtures.Kinds.CallAnswered do
  @moduledoc """
  A `gen_statem` in `handle_event_function` mode whose states are
  tuples: which of its `{:call, from}` clauses leave the caller
  waiting, and where the one that does is placed (issue 18).
  """

  defmodule AnswersWhileDraining do
    @moduledoc """
    The reported shape: a clause that takes any call in a draining
    state and answers it in an action list, before clauses for that
    state's `:internal` events. Every call is answered.
    """
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: [:handle_event_function, :state_enter]

    @impl true
    def init(_args), do: {:ok, :running, %{pending: []}}

    @impl true
    def handle_event(:enter, _old, {:draining, _reason}, _data),
      do: {:keep_state_and_data, [{:next_event, :internal, :drain_event}]}

    def handle_event(:enter, _old, _state, _data), do: :keep_state_and_data

    def handle_event({:call, from}, {:drain, reason}, :running, data),
      do: {:next_state, {:draining, reason}, data, [{:reply, from, :ok}]}

    def handle_event({:call, from}, _event, {:draining, reason}, _data) do
      {:keep_state_and_data, [{:reply, from, {:error, reason}}]}
    end

    def handle_event(:internal, :drain_event, {:draining, reason}, %{pending: []}) do
      {:stop, {:shutdown, reason}}
    end

    def handle_event(:internal, :drain_event, {:draining, _reason}, _data) do
      :keep_state_and_data
    end

    def handle_event(:internal, {:done, job}, {:draining, _reason}, data) do
      {:keep_state, %{data | pending: List.delete(data.pending, job)},
       [{:next_event, :internal, :drain_event}]}
    end
  end

  defmodule SilentWhileDraining do
    @moduledoc """
    The same machine with the draining clause returning without a
    reply: a caller in that state waits for good.
    """
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :handle_event_function

    @impl true
    def init(_args), do: {:ok, :running, %{pending: []}}

    @impl true
    def handle_event({:call, from}, {:drain, reason}, :running, data),
      do: {:next_state, {:draining, reason}, data, [{:reply, from, :ok}]}

    def handle_event({:call, _from}, _event, {:draining, _reason}, _data) do
      :keep_state_and_data
    end

    def handle_event(:internal, :drain_event, {:draining, reason}, %{pending: []}) do
      {:stop, {:shutdown, reason}}
    end

    def handle_event(:internal, :drain_event, {:draining, _reason}, _data) do
      :keep_state_and_data
    end
  end

  defmodule FallsToCatchAll do
    @moduledoc """
    The draining clause answers and is the callback's first clause; the
    last clause takes every other event, a call in another state among
    them, and answers nothing. That last clause is the one reported,
    and the first is not where the finding is placed.
    """
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :handle_event_function

    @impl true
    def init(_args), do: {:ok, :running, %{}}

    @impl true
    def handle_event({:call, from}, _event, {:draining, reason}, _data) do
      {:keep_state_and_data, [{:reply, from, {:error, reason}}]}
    end

    def handle_event(:internal, :drain_event, {:draining, reason}, _data) do
      {:stop, {:shutdown, reason}}
    end

    def handle_event(:cast, {:drain, reason}, :running, data) do
      {:next_state, {:draining, reason}, data}
    end

    def handle_event(_type, _event, _state, _data) do
      :keep_state_and_data
    end
  end

  defmodule AnswersFromClosure do
    @moduledoc """
    The reply is sent by a process the clause spawns, whose fun
    captures `from`: the call is answered.
    """
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :handle_event_function

    @impl true
    def init(_args), do: {:ok, :running, %{}}

    @impl true
    def handle_event({:call, from}, {:work, input}, :running, _data) do
      spawn(fn -> :gen_statem.reply(from, input * 2) end)
      :keep_state_and_data
    end

    def handle_event(:info, _message, _state, _data), do: :keep_state_and_data
  end

  defmodule ClosureWithoutFrom do
    @moduledoc """
    The spawned fun captures the input and not `from`: nothing can
    answer the call.
    """
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :handle_event_function

    @impl true
    def init(_args), do: {:ok, :running, %{}}

    @impl true
    def handle_event({:call, _from}, {:work, input}, :running, _data) do
      spawn(fn -> send(:collector, input * 2) end)
      :keep_state_and_data
    end

    def handle_event(:info, _message, _state, _data), do: :keep_state_and_data
  end

  defmodule AnswersByFun do
    @moduledoc "`from` is handed to a fun the data holds, which answers."
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :handle_event_function

    @impl true
    def init(_args), do: {:ok, :running, %{answer: &:gen_statem.reply/2}}

    @impl true
    def handle_event({:call, from}, {:work, input}, :running, %{answer: answer}) do
      answer.(from, input)
      :keep_state_and_data
    end

    def handle_event(:info, _message, _state, _data), do: :keep_state_and_data
  end

  defmodule FunWithoutFrom do
    @moduledoc "The fun the data holds is handed the input alone."
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :handle_event_function

    @impl true
    def init(_args), do: {:ok, :running, %{note: &IO.inspect/1}}

    @impl true
    def handle_event({:call, _from}, {:work, input}, :running, %{note: note}) do
      note.(input)
      :keep_state_and_data
    end

    def handle_event(:info, _message, _state, _data), do: :keep_state_and_data
  end
end
