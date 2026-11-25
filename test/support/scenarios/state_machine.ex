defmodule Argus.Test.Scenarios.StateMachine do
  @moduledoc """
  Scenario classes of the state machine analysis: a state no
  transition leads to, and a state entered from another that nothing
  leaves and that never stops.
  """

  alias Argus.Test.Scenarios

  @classes [:state_unreached, :state_terminal]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:state_unreached) do
    [
      # The callback mode: the bare atom, or a list with state enter
      # calls, which gives every state a clause for `:enter`.
      mode: [:atom, :enter],
      # How a transition is spelled, the repair's among them: the
      # triple, the tuple with actions, or a helper that builds it.
      transition: [:next_state, :with_actions, :helper],
      init: [:plain, :with_actions],
      # The repair: a transition to the state, or the state removed.
      repair: [:transition, :removed]
    ]
  end

  def shapes(:state_terminal) do
    [
      mode: [:atom, :enter],
      # How the terminal state stays: by `keep_state`, by
      # `keep_state_and_data`, or by a transition to itself.
      keeps: [:keep_state, :keep_state_and_data, :to_itself],
      # The repair: a stop, in each of its spellings, or a way out.
      repair: [:stop_tuple, :stop, :stop_and_reply, :leaves]
    ]
  end

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :state_unreached}) do
    %{
      analysis: :state_machine,
      kind: "unreachable_state",
      family: "unreachable_state",
      function: {:lost, 3}
    }
  end

  def expectation(%{class: :state_terminal}) do
    %{
      analysis: :state_machine,
      kind: "terminal_without_stop",
      family: "terminal_without_stop",
      function: {:closed, 3}
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(%{class: :state_unreached} = k, planted?, _tag) do
    to = fn state ->
      case k.transition do
        :next_state -> "{:next_state, :#{state}, data}"
        :with_actions -> "{:next_state, :#{state}, data, [{:state_timeout, 1_000, :late}]}"
        :helper -> "move(:#{state}, data)"
      end
    end

    helper =
      if k.transition == :helper,
        do: "  defp move(state, data), do: {:next_state, state, data}\n",
        else: ""

    init =
      case k.init do
        :plain -> "{:ok, :idle, arg}"
        :with_actions -> "{:ok, :idle, arg, [{:state_timeout, 1_000, :late}]}"
      end

    fail =
      if not planted? and k.repair == :transition,
        do: "  def busy(:cast, :fail, data), do: #{to.(:lost)}\n",
        else: ""

    lost =
      if not planted? and k.repair == :removed do
        ""
      else
        enter(k, :lost) <>
          "  def lost(:cast, :back, data), do: #{to.(:idle)}\n" <>
          "  def lost(_type, _event, _data), do: :keep_state_and_data\n"
      end

    head(k) <>
      "  def init(arg), do: #{init}\n" <>
      enter(k, :idle) <>
      "  def idle(:cast, :go, data) do\n#{Scenarios.pre(k)}    #{to.(:busy)}\n  end\n" <>
      "  def idle(_type, _event, _data), do: :keep_state_and_data\n" <>
      enter(k, :busy) <>
      "  def busy(:cast, :done, data), do: #{to.(:idle)}\n" <>
      fail <>
      "  def busy(_type, _event, _data), do: :keep_state_and_data\n" <>
      lost <>
      helper
  end

  def body(%{class: :state_terminal} = k, planted?, _tag) do
    keeps =
      case k.keeps do
        :keep_state -> "{:keep_state, data}"
        :keep_state_and_data -> ":keep_state_and_data"
        :to_itself -> "{:next_state, :closed, data}"
      end

    data = if k.keeps == :keep_state_and_data, do: "_data", else: "data"

    out =
      cond do
        planted? ->
          ""

        k.repair == :stop_tuple ->
          "  def closed(:cast, :quit, data), do: {:stop, :normal, data}\n"

        k.repair == :stop ->
          "  def closed(:cast, :quit, _data), do: :stop\n"

        k.repair == :stop_and_reply ->
          "  def closed({:call, from}, :quit, data),\n" <>
            "    do: {:stop_and_reply, :normal, [{:reply, from, :ok}], data}\n"

        k.repair == :leaves ->
          "  def closed(:cast, :again, data), do: {:next_state, :idle, data}\n"
      end

    head(k) <>
      "  def init(arg), do: {:ok, :idle, arg}\n" <>
      enter(k, :idle) <>
      "  def idle(:cast, :go, data) do\n#{Scenarios.pre(k)}    {:next_state, :busy, data}\n  end\n" <>
      "  def idle(_type, _event, _data), do: :keep_state_and_data\n" <>
      enter(k, :busy) <>
      "  def busy(:cast, :done, data), do: {:next_state, :closed, data}\n" <>
      "  def busy(:cast, :again, data), do: {:next_state, :idle, data}\n" <>
      "  def busy(_type, _event, _data), do: :keep_state_and_data\n" <>
      enter(k, :closed) <>
      out <>
      "  def closed(_type, _event, #{data}), do: #{keeps}\n"
  end

  defp head(%{mode: :atom}),
    do: "  @behaviour :gen_statem\n  def callback_mode, do: :state_functions\n"

  defp head(%{mode: :enter}),
    do: "  @behaviour :gen_statem\n  def callback_mode, do: [:state_functions, :state_enter]\n"

  defp enter(%{mode: :atom}, _state), do: ""

  defp enter(%{mode: :enter}, state),
    do: "  def #{state}(:enter, _old, _data), do: :keep_state_and_data\n"
end
