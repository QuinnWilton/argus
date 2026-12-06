defmodule Argus.Test.Scenarios.Timers do
  @moduledoc """
  Scenario classes of the mailbox analysis's timers, beside the cancel
  and the loop `Argus.Test.Scenarios` writes itself: a loop that keeps
  its reference and is armed again over it, by each way a second arm is
  made safe; a state machine's timeout whose event no clause takes; and
  a timer cancelled without a flush both where the program runs and
  where only its tests do.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [:loop_rearmed_kept, :timeout_unhandled, :cancel_test_only]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:loop_rearmed_kept) do
    [
      # What the cast's clause takes: an atom, by which the clause is
      # known, or a map, by which it is not.
      request: [:atom, :map],
      # The repair. A cancel before the second arm: in the cast's
      # clause, in the function that arms for the loop alone, or in a
      # helper of the cast's own that arms. Or a second arm made only
      # while no reference is held: tested in the cast's clause, in the
      # helper it calls, or in the function that arms, two calls down.
      repair: [
        :cancel,
        :cancel_in_arm,
        :cancel_in_restart,
        :gate_callback,
        :gate_helper,
        :gate_arm_below
      ],
      arm: [:process_send_after, :erlang_send_after]
    ]
  end

  def shapes(:timeout_unhandled) do
    [
      # The timeout armed: an event timeout, a named one, a state's.
      timeout: [:event, :generic, :state],
      # The repair: a clause for the timeout's event type, or one that
      # takes an event of any type.
      repair: [:clause, :any_type]
    ]
  end

  def shapes(:cancel_test_only) do
    [
      # How the other cancel is one only the tests take: in a clause
      # only test support requests, or in a function only it reaches.
      test_site: [:requested, :reached],
      arm: [:process_send_after, :erlang_send_after]
    ]
  end

  @doc """
  Whether the knobs are a shape of their class. A clause that takes a
  map is asked of the repair that reads which clause a site is in.
  """
  @spec shape?(Scenarios.knobs()) :: boolean()
  def shape?(%{class: :loop_rearmed_kept} = k),
    do: Map.get(k, :request, :atom) == :atom or Map.get(k, :repair, :cancel) == :cancel

  def shape?(_knobs), do: true

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :loop_rearmed_kept, repair: repair}) do
    %{
      analysis: :mailbox,
      kind: "timer_loop_rearmed",
      family: "timer_loop_rearmed",
      function: {:handle_cast, 2},
      # A repair that cancels the stored timer does not take the message
      # it may already have sent.
      also:
        if(repair in [:cancel, :cancel_in_arm, :cancel_in_restart],
          do: [repaired: "timer_cancel_without_flush"],
          else: []
        )
    }
  end

  def expectation(%{class: :timeout_unhandled}) do
    %{
      analysis: :mailbox,
      kind: "unhandled_timeout",
      family: "unhandled_timeout",
      function: {:handle_event, 4}
    }
  end

  # Where the program itself cancels: the test-only cancel is in a
  # function whose name sorts before it.
  def expectation(%{class: :cancel_test_only}) do
    %{
      analysis: :mailbox,
      kind: "timer_cancel_without_flush",
      family: "timer_cancel_without_flush",
      function: {:handle_cast, 2}
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  # A periodic loop that keeps its reference under `:timer`, and a cast
  # that arms the loop's message again over it.
  def body(%{class: :loop_rearmed_kept} = k, planted?, _tag) do
    arm = timer_arm(k.arm)
    repaired? = not planted?
    put = "Map.put(state, :timer, #{arm})"
    plain_arm = "  defp arm(state), do: #{put}\n"

    request =
      case k.request do
        :atom -> ":reset"
        :map -> "%{reset: _}"
      end

    # What the cast's clause does after the noise, the loop's clause,
    # the state `init/1` answers, and the functions under them.
    {cast, tick, init, helpers} =
      case k.repair do
        :cancel ->
          cancel =
            if repaired?,
              do: "    if state.timer, do: Process.cancel_timer(state.timer)\n",
              else: ""

          {cancel <> "    {:noreply, arm(state)}\n", "arm(state)", "arm(%{timer: nil})",
           plain_arm}

        # The cast arms in its own clause: the function that arms for
        # the loop is not the one that holds the second arm, and its
        # cancel is the loop's alone.
        :cancel_in_arm ->
          arming =
            if repaired?,
              do:
                "  defp arm(state) do\n" <>
                  "    if state.timer, do: Process.cancel_timer(state.timer)\n    #{put}\n  end\n",
              else: plain_arm

          # The loop's clause reaches it through `again/1`: a helper the
          # clause calls that itself cancels is read as the clause's own
          # cancel, by another rule.
          {"    {:noreply, #{put}}\n", "again(state)", "arm(%{timer: nil})",
           "  defp again(state) do\n    :erlang.yield()\n    arm(state)\n  end\n" <> arming}

        # The loop arms in its own clause: the helper that arms for the
        # cast is not the loop's arming function.
        :cancel_in_restart ->
          restart =
            if repaired?,
              do:
                "  defp restart(state) do\n    Process.cancel_timer(state.timer)\n" <>
                  "    #{put}\n  end\n",
              else: "  defp restart(state), do: #{put}\n"

          {"    {:noreply, restart(state)}\n", "%{state | timer: #{arm}}", "%{timer: #{arm}}",
           restart}

        :gate_callback ->
          gated =
            if repaired?,
              do:
                "    case state.timer do\n      nil -> {:noreply, arm(state)}\n" <>
                  "      _ref -> {:noreply, state}\n    end\n",
              else: "    {:noreply, arm(state)}\n"

          {gated, "arm(state)", "arm(%{timer: nil})", plain_arm}

        :gate_helper ->
          ensure =
            if repaired?,
              do:
                "  defp ensure(%{timer: nil} = state), do: arm(state)\n" <>
                  "  defp ensure(state), do: state\n",
              else: "  defp ensure(state), do: arm(state)\n"

          {"    {:noreply, ensure(state)}\n", "arm(state)", "arm(%{timer: nil})",
           ensure <> plain_arm}

        # The loop arms in its own clause, on every path: an arm behind
        # the test would be no loop's.
        :gate_arm_below ->
          rearm =
            if repaired?,
              do:
                "  defp rearm(%{timer: nil} = state), do: #{put}\n" <>
                  "  defp rearm(state), do: state\n",
              else: "  defp rearm(state), do: #{put}\n"

          {"    {:noreply, kick(state)}\n", "%{state | timer: #{arm}}", "%{timer: #{arm}}",
           "  defp kick(state) do\n    :erlang.yield()\n    rearm(state)\n  end\n" <> rearm}
      end

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)\n" <>
      "  def init(_arg), do: {:ok, #{init}}\n" <>
      Scenarios.cast_clauses(
        k,
        "  def handle_cast(#{request}, state) do\n#{Scenarios.pre(k)}#{cast}  end\n"
      ) <>
      "  def handle_info(:tick, state), do: {:noreply, #{tick}}\n" <>
      helpers
  end

  # A state machine that arms a timeout in a cast's clause and takes
  # `:timeout` as a message, which is no event a timeout delivers.
  def body(%{class: :timeout_unhandled} = k, planted?, _tag) do
    {action, type} =
      case k.timeout do
        :event -> {"{:timeout, 1000, nil}", ":timeout"}
        :generic -> {"{{:timeout, :backoff}, 1000, nil}", "{:timeout, :backoff}"}
        :state -> {"{:state_timeout, 1000, nil}", ":state_timeout"}
      end

    pinged = "{:keep_state, Map.put(data, :pinged, true)}"

    {taken, any} =
      cond do
        planted? ->
          {"  def handle_event(:info, :timeout, :connected, data), do: #{pinged}\n", ""}

        k.repair == :clause ->
          {"  def handle_event(#{type}, nil, :connected, data), do: #{pinged}\n", ""}

        true ->
          {"", "  def handle_event(_type, _content, _state, data), do: #{pinged}\n"}
      end

    "  @behaviour :gen_statem\n" <>
      "  def start_link(arg), do: :gen_statem.start_link(__MODULE__, arg, [])\n" <>
      "  def callback_mode, do: :handle_event_function\n" <>
      "  def init(_args), do: {:ok, :connected, %{}}\n" <>
      "  def handle_event(:cast, :activity, :connected, data) do\n" <>
      Scenarios.pre(k) <>
      "    {:keep_state, data, [#{action}]}\n  end\n" <>
      taken <>
      "  def handle_event(:info, _msg, :connected, _data), do: :keep_state_and_data\n" <>
      any
  end

  # A buffer whose timer is cancelled and armed again where every insert
  # may, and where only test support does: by a request only it sends,
  # or in a function only it reaches. The finding is the program's
  # cancel's. The request's name is the module's own: a request is put
  # down to its clause by name across the whole program.
  def body(%{class: :cancel_test_only} = k, planted?, tag) do
    arm = timer_arm(k.arm)
    request = ":flush_#{tag}"

    flush =
      if planted?,
        do: "",
        else: "    receive do\n      :tick -> :ok\n    after\n      0 -> :ok\n    end\n"

    cancel = "    Process.cancel_timer(state.timer)\n" <> flush

    {api, test_only, drained} =
      case k.test_site do
        :requested ->
          {"  def flush(server), do: GenServer.call(server, #{request})\n",
           "  def handle_call(#{request}, _from, state) do\n#{cancel}" <>
             "    {:reply, :ok, %{state | rows: [], timer: #{arm}}}\n  end\n",
           "@server.flush(server)"}

        :reached ->
          {"", "  def bounce(state) do\n#{cancel}    %{state | timer: #{arm}}\n  end\n",
           ":sys.replace_state(server, &@server.bounce/1)"}
      end

    "  use GenServer\n" <>
      "  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)\n" <>
      "  def insert(server, row), do: GenServer.cast(server, {:insert, row})\n" <>
      api <>
      "  def init(_arg), do: {:ok, %{rows: [], timer: #{arm}}}\n" <>
      Scenarios.cast_clauses(
        k,
        "  def handle_cast({:insert, row}, state) do\n#{Scenarios.pre(k)}#{cancel}" <>
          "    {:noreply, %{state | rows: [row | state.rows], timer: #{arm}}}\n  end\n"
      ) <>
      test_only <>
      "  def handle_info(:tick, state), do: {:noreply, %{state | rows: [], timer: #{arm}}}\n" <>
      "  defmodule TestSupport do\n" <>
      "    @moduledoc false\n" <>
      "    @server __MODULE__ |> Module.split() |> Enum.drop(-1) |> Module.concat()\n" <>
      "    def drain(server) do\n" <>
      "      ExUnit.Callbacks.on_exit(fn -> :ok end)\n" <>
      "      #{drained}\n    end\n  end\n"
  end

  defp timer_arm(:process_send_after), do: "Process.send_after(self(), :tick, 1_000)"
  defp timer_arm(:erlang_send_after), do: ":erlang.send_after(1_000, self(), :tick)"
end
