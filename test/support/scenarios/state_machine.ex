defmodule Argus.Test.Scenarios.StateMachine do
  @moduledoc """
  Scenario classes of the state machine analysis: a state no
  transition leads to, and a state entered from another that nothing
  leaves and that never stops.
  """

  @behaviour Argus.Test.Scenarios.Class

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
      # triple, the tuple with actions, or a helper that builds it and
      # nothing more, or builds it beside work of its own.
      transition: [:next_state, :with_actions, :helper, :helper_works],
      init: [:plain, :with_actions],
      # Each state keeps the events it has no clause for, or has no
      # clause for them: with none, and every transition a helper's,
      # the helper's callers are all that says there is a graph.
      rest: [:kept, :unhandled],
      # The repair: a transition to the state, or the state removed.
      # Or a machine of which the state cannot be said unreached: a
      # target computed, in a transition or handed to a helper, a
      # helper any caller may hand a state, a first state `init/1`
      # computes.
      repair: [
        :transition,
        :removed,
        :computed_target,
        :computed_handed,
        :open_helper,
        :computed_init
      ]
    ]
  end

  def shapes(:state_terminal) do
    [
      mode: [:atom, :enter],
      # How the terminal state stays: by `keep_state`, by
      # `keep_state_and_data`, or by a transition to itself.
      keeps: [:keep_state, :keep_state_and_data, :to_itself],
      # The repair: a stop, in each of its spellings, or a way out: a
      # transition to another state, to a state computed there or
      # handed to a helper, or whatever code out of view answers.
      repair: [
        :stop_tuple,
        :stop,
        :stop_and_reply,
        :leaves,
        :computed_target,
        :computed_handed,
        :out_of_view
      ]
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
        _helper -> "move(:#{state}, data)"
      end
    end

    helper =
      if Scenarios.helper?(k.transition),
        do: Scenarios.helper(k.transition, "move(state, data)", "{:next_state, state, data}"),
        else: ""

    repair = if planted?, do: nil, else: k.repair

    init =
      case {repair, k.init} do
        {:computed_init, :plain} ->
          "{:ok, arg.first, arg}"

        {:computed_init, :with_actions} ->
          "{:ok, arg.first, arg, [{:state_timeout, 1_000, :late}]}"

        {_repair, :plain} ->
          "{:ok, :idle, arg}"

        {_repair, :with_actions} ->
          "{:ok, :idle, arg, [{:state_timeout, 1_000, :late}]}"
      end

    {fail, hop} =
      case repair do
        :transition ->
          {"  def busy(:cast, :fail, data), do: #{to.(:lost)}\n", ""}

        :computed_target ->
          {"  def busy(:cast, :fail, data), do: {:next_state, data.next, data}\n", ""}

        :computed_handed ->
          {"  def busy(:cast, :fail, data), do: hop(data.next, data)\n",
           "  defp hop(state, data), do: {:next_state, state, data}\n"}

        :open_helper ->
          {"  def busy(:cast, :fail, data), do: hop(:idle, data)\n",
           "  def hop(state, data), do: {:next_state, state, data}\n"}

        _other ->
          {"", ""}
      end

    rest = fn state ->
      if k.rest == :kept,
        do: "  def #{state}(_type, _event, _data), do: :keep_state_and_data\n",
        else: ""
    end

    lost =
      if repair == :removed do
        ""
      else
        enter(k, :lost) <>
          "  def lost(:cast, :back, data), do: #{to.(:idle)}\n" <> rest.(:lost)
      end

    head(k) <>
      "  def init(arg), do: #{init}\n" <>
      enter(k, :idle) <>
      "  def idle(:cast, :go, data) do\n#{Scenarios.pre(k)}    #{to.(:busy)}\n  end\n" <>
      rest.(:idle) <>
      enter(k, :busy) <>
      "  def busy(:cast, :done, data), do: #{to.(:idle)}\n" <>
      fail <>
      rest.(:busy) <>
      lost <>
      helper <>
      hop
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

        k.repair == :computed_target ->
          "  def closed(:cast, :again, data), do: {:next_state, data.next, data}\n"

        k.repair == :computed_handed ->
          "  def closed(:cast, :again, data), do: hop(data.next, data)\n"

        k.repair == :out_of_view ->
          "  def closed(:cast, :again, data), do: ScenarioLibrary.Machine.resume(data)\n"
      end

    hop =
      if not planted? and k.repair == :computed_handed,
        do: "  defp hop(state, data), do: {:next_state, state, data}\n",
        else: ""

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
      "  def closed(_type, _event, #{data}), do: #{keeps}\n" <>
      hop
  end

  defp head(%{mode: mode}) do
    callback_mode =
      case mode do
        :atom -> ":state_functions"
        :enter -> "[:state_functions, :state_enter]"
      end

    "  @behaviour :gen_statem\n  @compile {:no_warn_undefined, ScenarioLibrary.Machine}\n" <>
      "  def callback_mode, do: #{callback_mode}\n"
  end

  defp enter(%{mode: :atom}, _state), do: ""

  defp enter(%{mode: :enter}, state),
    do: "  def #{state}(:enter, _old, _data), do: :keep_state_and_data\n"
end
