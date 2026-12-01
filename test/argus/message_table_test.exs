defmodule Argus.MessageTableTest do
  @moduledoc """
  The host's views of the calls that write a mailbox
  (`Argus.MessageTable`) are the facts of
  `Argus.Rules.Clientlib.MessageTables` and of the task starts the
  other tables state.
  """

  use ExUnit.Case, async: true

  alias Argus.MessageTable
  alias Argus.Rules.Clientlib
  alias Argus.Tables

  test "a timer writes its message where it is delivered as given, and a plain send writes none" do
    writers = MessageTable.mailbox_writers()

    for {call, [message, target, delivery]} <-
          Tables.by_call(Clientlib.MessageTables, "message_send_api") do
      case delivery do
        "send" ->
          refute Map.has_key?(writers, call)

        "timeout" ->
          assert writers[call] == "timer"

        "timer" ->
          target =
            case target do
              {:self} -> :self
              {:arg, target} -> target
            end

          assert writers[call] == {"timer", message, target}
      end

      assert MessageTable.message_arguments()[call] == message
    end
  end

  test "a task whose reply the caller receives is a spawn that answers a task" do
    writers = MessageTable.mailbox_writers()
    tasks = for {call, kind} when kind in ["task", "task_nolink"] <- writers, do: call

    spawns =
      for {call, ["spawn", "task", _runs, _arg]} <-
            Tables.by_call(Clientlib.StartTables, "spawn_api"),
          do: call

    assert Enum.sort(tasks) == Enum.sort(spawns)
    assert writers[{Task.Supervisor, :async_nolink, 3}] == "task_nolink"
    assert writers[{Task, :async, 1}] == "task"
  end

  test "a subscription writes the mailbox, and a LiveView's walk reads all but the ones taken out" do
    writers = MessageTable.mailbox_writers()
    live = MessageTable.live_view_pubsub()

    for {call, [operation]} <- Tables.by_call(Clientlib.MessageTables, "pubsub_api") do
      assert Map.has_key?(writers, call) == (operation == "subscribe")
    end

    out =
      for ["live_view" | call] <- Tables.rows(Clientlib.MessageTables)["pubsub_uncounted"],
          do: Tables.call(call)

    assert Enum.sort(out) == [
             {Registry, :register, 3},
             {:gen_event, :add_handler, 3},
             {:pg2, :join, 2}
           ]

    assert Enum.sort(Map.keys(live) ++ out) ==
             Enum.sort(Tables.calls(Clientlib.MessageTables, "pubsub_api"))

    assert live[{:pg, :leave, 2}] == "unsubscribe"
    assert MessageTable.endpoint_subscriptions()[{:subscribe, 2}] == "subscribe"
    assert {Phoenix.LiveView, :connected?, 1} in MessageTable.live_view_asks()
  end
end
