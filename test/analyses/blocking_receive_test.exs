defmodule Argus.Analyses.BlockingReceiveTest do
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Analyses.Blocking
  alias Argus.Test.Batch
  alias Argus.Test.Fixtures.CallbackReceive
  alias Argus.Test.Memo
  alias Argus.Test.Rows

  # Every test reads its fixtures' rows from one solve of them all
  # (`Argus.Test.Batch`; ARGUS_VERIFY_BATCH=1 checks each slice against
  # a solve of its own).
  @batched [
    CallbackReceive.BlockingInCallback,
    CallbackReceive.BoundedInCallback,
    CallbackReceive.StatemBlockingInInit,
    CallbackReceive.ReceiveInEach,
    CallbackReceive.BlockingInHelper,
    CallbackReceive.SpawnedReceive,
    CallbackReceive.TimerFlush,
    CallbackReceive.TimerFlushArmed,
    CallbackReceive.TimerFlushAfterZero,
    CallbackReceive.PollThenCancel,
    CallbackReceive.CancelThenBoundedWait,
    CallbackReceive.CancelThenWait,
    CallbackReceive.PlainProcess,
    CallbackReceive.AwaitsOwnDown,
    CallbackReceive.AwaitsDoneOrDown,
    CallbackReceive.AwaitsReplyOrDown,
    CallbackReceive.KillsAfterGrace,
    CallbackReceive.AwaitsAnotherDown,
    CallbackReceive.AwaitsNormalDown,
    CallbackReceive.DemonitorsThenAwaits,
    CallbackReceive.AwaitsLinkedExit,
    CallbackReceive.AwaitsUntrappedExit,
    CallbackReceive.ClearsThenAwaitsExit,
    CallbackReceive.TrapsOnlyAroundStart,
    CallbackReceive.TrapsInHelper,
    CallbackReceive.TrapsBeforeWaitInCallback,
    CallbackReceive.InfinityFromCallback,
    CallbackReceive.FiniteFromCallback,
    CallbackReceive.InfinityFromOneClause,
    CallbackReceive.InfinityUntilPortExits,
    CallbackReceive.InfinityOnInitPort,
    CallbackReceive.WrappedServer,
    CallbackReceive.JoinsInClient,
    CallbackReceive.StatemStateReceive
  ]

  # Every batched fixture in one solve: a suppression written too broadly
  # silences a real bug here, beside every shape it suppresses, and the
  # tests reading the batch fail.
  setup_all do
    %{batch: Batch.solve(:blocking, [@batched])}
  end

  # A set that shares a module with another test's is about what the
  # modules do together: it is solved on its own (`:alone`), and the
  # batch holds only disjoint sets.
  defp solve(:alone, modules), do: Memo.analyze(modules, :blocking)
  defp solve(%{batch: batch}, modules), do: Batch.analyze(batch, modules)

  defp run(source, modules) do
    assert {:ok, results} = solve(source, modules)

    {Rows.where(results, :blocking, "receive_in_callback",
       bounded: "false",
       timeout: "none",
       drop: [:bounded, :timeout]
     ),
     Rows.where(results, :blocking, "receive_in_callback",
       bounded: "true",
       drop: [:bounded, :timeout]
     )}
  end

  # The receives a :DOWN bounds, beside the blocking and timed ones.
  defp run_down(source, modules) do
    {blocking, bounded} = run(source, modules)
    assert {:ok, results} = solve(source, modules)

    {blocking, bounded,
     Rows.where(results, :blocking, "receive_in_callback",
       bounded: "down",
       timeout: "none",
       drop: [:bounded, :timeout]
     )}
  end

  # Every receive in a callback as {function, callback, bounded, timeout}.
  defp receives(source, modules) do
    assert {:ok, results} = solve(source, modules)

    for [func, callback, bounded, timeout] <-
          Rows.where(results, :blocking, "receive_in_callback",
            drop: [:id, :behaviour, :proximity]
          ),
        do: {short(func), short(callback), bounded, timeout}
  end

  defp short(func), do: func |> String.split(":") |> List.last()

  describe "detection" do
    test "a blocking receive in a callback is reported", ctx do
      {blocking, bounded} = run(ctx, [CallbackReceive.BlockingInCallback])

      assert [[_id, func, callback, "GenServer", "direct"]] = blocking
      assert func =~ "handle_call/3"
      assert callback =~ "handle_call/3"
      assert bounded == []
    end

    test "a bounded receive is reported separately, not as blocking", ctx do
      {blocking, bounded} = run(ctx, [CallbackReceive.BoundedInCallback])

      assert blocking == []
      assert [[_id, func, _cb, "GenServer", "direct"]] = bounded
      assert func =~ "handle_cast/2"
    end

    test "an Erlang-spelled behaviour is a callback loop too", ctx do
      # `@behaviour :gen_statem` inspects as ":gen_statem"; matching the
      # declared string against "GenStateMachine" found nothing.
      {blocking, _} = run(ctx, [CallbackReceive.StatemBlockingInInit])

      assert [[_id, func, callback, "GenStateMachine", "direct"]] = blocking
      assert func =~ "StatemBlockingInInit:terminate/3"
      assert callback =~ "terminate/3"
    end

    test "a blocking receive in init/1 is startup's finding, reported there once", ctx do
      {blocking, _} = run(ctx, [CallbackReceive.StatemBlockingInInit])
      refute Enum.any?(blocking, fn [_, func | _] -> func =~ "init/1" end)

      {:ok, startup} = Memo.analyze([CallbackReceive.StatemBlockingInInit], :startup)
      assert [[_mod, "receive", func, _site, "", "0"]] = startup["unbounded_effect_in_init"]
      assert func =~ "StatemBlockingInInit:init/1"
    end

    test "a receive in a closure handed to Enum.each is the callback's own", ctx do
      {blocking, _} = run(ctx, [CallbackReceive.ReceiveInEach])

      assert [[_id, func, callback, "GenServer", "helper"]] = blocking
      assert func =~ "-handle_call/3-fun-0-"
      assert callback =~ "handle_call/3"
    end

    test "a receive one call from the callback is reported as a helper", ctx do
      {blocking, _} = run(ctx, [CallbackReceive.BlockingInHelper])

      assert [[_id, func, callback, "GenServer", "helper"]] = blocking
      assert func =~ "wait_for_it/1"
      assert callback =~ "handle_info/2"
    end
  end

  describe "suppressions" do
    # Both of these contain a blocking receive and neither is a bug. They
    # are the reason this analysis is worth trusting: without them its
    # entire output on a real project was two false positives.

    test "a receive inside a spawned closure runs elsewhere and is not reported", ctx do
      {blocking, bounded} = run(ctx, [CallbackReceive.SpawnedReceive])

      assert blocking == [], "attributed a spawned process's receive to its parent callback"
      assert bounded == []
    end

    test "the cancel_timer flush idiom is not reported", ctx do
      {blocking, _} = run(ctx, [CallbackReceive.TimerFlush])

      assert blocking == [],
             "flagged the documented flush idiom, where cancel_timer/1 returning " <>
               "false guarantees the message is already in the mailbox"
    end

    test "the flush idiom in the module that arms the timer is not reported", ctx do
      {blocking, _} = run(ctx, [CallbackReceive.TimerFlushArmed])
      assert blocking == []
    end

    test "the zero-timeout flush after a cancel is not reported as a bounded receive", ctx do
      {blocking, bounded} = run(ctx, [CallbackReceive.TimerFlushAfterZero])
      assert blocking == []
      assert bounded == [], "flagged `receive :tick -> :ok after 0 -> :ok end` after a cancel"
    end

    test "a zero-timeout receive before the cancel is no flush of it", ctx do
      {blocking, bounded} = run(ctx, [CallbackReceive.PollThenCancel])
      assert blocking == []
      assert [[_id, func, _cb, "GenServer", "direct"]] = bounded
      assert func =~ "PollThenCancel:handle_cast/2"
    end

    test "a bounded receive after a cancel that waits for something else is still reported",
         ctx do
      {blocking, bounded} = run(ctx, [CallbackReceive.CancelThenBoundedWait])
      assert blocking == []
      assert [[_id, func, _cb, "GenServer", "direct"]] = bounded
      assert func =~ "CancelThenBoundedWait:handle_cast/2"
    end

    test "a cancel does not excuse a receive that waits for something no timer sends", ctx do
      {blocking, _} = run(ctx, [CallbackReceive.CancelThenWait])
      assert [[_id, func, _cb, "GenServer", "direct"]] = blocking
      assert func =~ "CancelThenWait:handle_call/3"
    end

    test "a blocking receive outside any OTP behaviour is not reported", ctx do
      {blocking, bounded} = run(ctx, [CallbackReceive.PlainProcess])

      assert blocking == []
      assert bounded == []
    end
  end

  describe "a receive its peer's exit ends" do
    # The runtime sends that :DOWN once the process exits, or at once if
    # it was already gone: the wait cannot outlast the monitored process.
    test "is bounded by the monitored process, not reported as blocking", ctx do
      # AwaitsAnotherDown pins a ref its server's state holds, as
      # startup's AwaitsHandedDown pins one handed in (down_bounded,
      # clientlib/receive.dl); AwaitsLinkedExit pins a linked worker's
      # :EXIT in a server that traps exits.
      for {mod, callback} <- [
            {CallbackReceive.AwaitsOwnDown, "terminate/2"},
            {CallbackReceive.AwaitsDoneOrDown, "terminate/2"},
            {CallbackReceive.AwaitsReplyOrDown, "handle_call/3"},
            {CallbackReceive.AwaitsAnotherDown, "handle_call/3"},
            {CallbackReceive.AwaitsLinkedExit, "handle_call/3"},
            {CallbackReceive.TrapsInHelper, "handle_call/3"},
            {CallbackReceive.TrapsBeforeWaitInCallback, "handle_call/3"}
          ] do
        {blocking, bounded, down} = run_down(ctx, [mod])

        assert blocking == [], "#{inspect(mod)} reported as a blocking receive"
        assert bounded == []
        assert [[_id, _func, cb, "GenServer", _proximity]] = down
        assert cb =~ callback
      end
    end

    test "a grace period, then a kill and a wait: one timed receive, one bounded by the :DOWN",
         ctx do
      {blocking, bounded, down} = run_down(ctx, [CallbackReceive.KillsAfterGrace])

      assert blocking == []
      assert [[timed, _, _, "GenServer", "direct"]] = bounded
      assert [[waited, _, _, "GenServer", "direct"]] = down
      assert timed != waited
    end

    # An :EXIT ends the wait only while the process traps exits
    # (trapping_at): a server that clears the flag before it waits, or
    # whose init/1 traps only around a start, waits on nothing that comes.
    test "a pinned reason, a demonitor first or an untrapped :EXIT still blocks", ctx do
      for mod <- [
            CallbackReceive.AwaitsNormalDown,
            CallbackReceive.DemonitorsThenAwaits,
            CallbackReceive.AwaitsUntrappedExit,
            CallbackReceive.ClearsThenAwaitsExit,
            CallbackReceive.TrapsOnlyAroundStart
          ] do
        {blocking, _bounded, down} = run_down(ctx, [mod])

        assert [[_id, func, _cb, "GenServer", "direct"]] = blocking, inspect(mod)
        assert func =~ "handle_call/3"
        assert down == []
      end
    end

    @tag flowlog: false
    test "the finding says what bounds the wait, not that it has a timeout" do
      attrs =
        Blocking.finding(:receive_in_callback, [
          "M:terminate/2#9",
          "M:terminate/2",
          "M:terminate/2",
          "GenServer",
          "direct",
          "down",
          "none"
        ])

      # Bounded by its peer, as startup's "init/1 waits on another process"
      # is: :info.
      assert attrs.severity == :info
      assert attrs.title == "Receive inside an OTP callback"
      assert attrs.detail =~ "takes the exit of the process it waits on"
      refute attrs.detail =~ "has a timeout"
    end
  end

  describe "a timeout the callback passes" do
    # blocking.dl, waits_without_timeout: an `after` whose timeout is a
    # parameter (receive_timeout_param) the callback fills with :infinity.
    test "a helper's `after` handed :infinity has no timeout", ctx do
      assert receives(ctx, [CallbackReceive.InfinityFromCallback]) == [
               {"request/2", "handle_call/3", "false", "caller"}
             ]
    end

    test "the same helper handed a finite timeout is timed", ctx do
      assert receives(ctx, [CallbackReceive.FiniteFromCallback]) == [
               {"request/2", "handle_call/3", "true", "after"}
             ]
    end

    test "one clause passing :infinity makes the callback's wait untimed, once", ctx do
      # init/1 passes 30_000 and handle_call/3's other clause 30_000 too:
      # one finding, the untimed one, not a timed one beside it.
      assert receives(ctx, [CallbackReceive.InfinityFromOneClause]) == [
               {"request/2", "handle_call/3", "false", "caller"}
             ]
    end

    test "an untimed wait on a port's reply or :EXIT lasts no longer than the port", ctx do
      assert receives(ctx, [CallbackReceive.InfinityUntilPortExits]) == [
               {"run/3", "handle_call/3", "down", "caller"}
             ]
    end

    test "a port init/1 opened is a link the bound does not see", ctx do
      assert receives(ctx, [CallbackReceive.InfinityOnInitPort]) == [
               {"request/3", "handle_call/3", "false", "caller"}
             ]
    end

    @tag flowlog: false
    test "the finding says the callback passes :infinity, not that it has a timeout" do
      attrs =
        Blocking.finding(:receive_in_callback, [
          "M:request/2#9",
          "M:request/2",
          "M:handle_call/3",
          "GenServer",
          "helper",
          "false",
          "caller"
        ])

      assert attrs.severity == :warning
      assert attrs.detail =~ "passes `:infinity` there"
      refute attrs.detail =~ "no `after`"
    end

    @tag flowlog: false
    test "a timed receive no longer claims it cannot hang" do
      attrs =
        Blocking.finding(:receive_in_callback, [
          "M:request/2#9",
          "M:request/2",
          "M:handle_call/3",
          "GenServer",
          "helper",
          "true",
          "after"
        ])

      refute attrs.detail =~ "cannot hang"
    end
  end

  describe "whose callbacks run on the server's stack" do
    test "a server under a behaviour the table does not list", ctx do
      {blocking, _bounded} = run(ctx, [CallbackReceive.WrappedServer])

      assert [[_id, func, _cb, "Argus.Test.Fixtures.CallbackReceive.Wrapper", "direct"]] =
               blocking

      assert func =~ "WrappedServer:handle_info/2"
    end

    test "a gen_statem's state function", ctx do
      {blocking, _bounded} = run(ctx, [CallbackReceive.StatemStateReceive])

      assert [[_id, func, cb, "GenStateMachine", "direct"]] = blocking
      assert func =~ "StatemStateReceive:connected/3"
      assert cb == func
    end

    test "a GenServer's client function named like a channel callback runs in its caller",
         ctx do
      assert run(ctx, [CallbackReceive.JoinsInClient]) == {[], []}
    end
  end

  describe "the suppressions are not blanket" do
  end

  describe "receive_start facts" do
    @tag flowlog: false
    test "blocking is decided by following the fail label, on real OTP code" do
      # gen_server's own loop uses wait_timeout; timer's interval loop uses
      # a bare wait. If this ever collapses to one value the analysis
      # silently becomes "every receive".
      {:ok, facts} = Argus.Pipeline.extract([:gen_server, :timer])
      facts = Argus.Test.Facts.decode(facts)
      rows = Map.get(facts, :receive_start, [])

      blocking = for [_id, caller, "1", _fail] <- rows, do: caller
      bounded = for [_id, caller, "0", _fail] <- rows, do: caller

      assert blocking != []
      assert bounded != []
      assert Enum.any?(blocking, &String.contains?(&1, ":timer:"))
      assert Enum.any?(bounded, &String.contains?(&1, ":gen_server:"))
    end
  end

  describe "the anchor" do
    @tag flowlog: false
    test "every placement anchors at the receive keyword, not the function's first clause" do
      # A receive's loop_rec carries no line, so the bytecode puts it on
      # the function head, which for a multi-clause function is another
      # clause's (sentry-elixir's Scheduler.wait_for_active/1: line 506,
      # `do: state`, against the receive at 509). The source fragment moves
      # a consumer holding the source to the receive itself.
      for bounded <- ["false", "true", "down"] do
        attrs =
          Blocking.finding(:receive_in_callback, [
            "M:wait/1#9",
            "M:wait/1",
            "M:handle_call/3",
            "GenServer",
            "direct",
            bounded,
            "none"
          ])

        assert {attrs.at_source, attrs.to_block} == {"receive", :receive}, bounded
      end
    end
  end
end
