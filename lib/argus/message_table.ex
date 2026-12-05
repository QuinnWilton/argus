defmodule Argus.MessageTable do
  @moduledoc false

  # What host code asks of the tables of calls that write a mailbox
  # (`Argus.Rules.Clientlib.MessageTables`, with the task starts of
  # `Argus.Rules.Clientlib.StartTables` and
  # `Argus.Rules.Clientlib.RunsElsewhere`): each function answers the
  # view of the facts one walk reads.
  #
  # The views are computed from the tables' facts when argus is
  # compiled.

  alias Argus.Rules.Clientlib
  alias Argus.Tables

  sends = Tables.by_call(Clientlib.MessageTables, "message_send_api")
  pubsub = Tables.by_call(Clientlib.MessageTables, "pubsub_api")
  uncounted = Tables.rows(Clientlib.MessageTables)["pubsub_uncounted"]

  links =
    Map.new(Tables.rows(Clientlib.RunsElsewhere)["task_start_api"], fn [mod, func, link] ->
      {{Tables.module(mod), String.to_atom(func)}, link}
    end)

  @typedoc """
  What a mailbox writer writes: a subscription's messages, a cancelled
  timer's, a task's reply (linked or not), a timer's message — with
  the arguments holding the message and naming its process, `:self`
  for the caller, where the message is delivered as it was given.
  """
  @type writer ::
          String.t() | {String.t(), non_neg_integer(), non_neg_integer() | :self}

  @doc """
  The calls after which a message arrives in the caller's mailbox, or
  may be there already: a timer (`message_send_api`'s rows that are no
  plain send), a cancel (`timer_cancel_api`), a subscription
  (`pubsub_api`'s `subscribe` rows), and a task whose reply the caller
  receives (`spawn_api`'s rows that answer a task, linked or not as
  `task_start_api` says).
  """
  @spec mailbox_writers() :: %{mfa() => writer()}
  def mailbox_writers do
    unquote(
      Macro.escape(
        Map.new(
          for(
            {call, [message, target, "timer"]} <- sends,
            do:
              {call,
               {"timer", message,
                case target do
                  {:self} -> :self
                  {:arg, target} -> target
                end}}
          ) ++
            for({call, [_message, _target, "timeout"]} <- sends, do: {call, "timer"}) ++
            for(
              call <- Tables.calls(Clientlib.MessageTables, "timer_cancel_api"),
              do: {call, "cancel"}
            ) ++
            for({call, ["subscribe"]} <- pubsub, do: {call, "pubsub"}) ++
            for {{mod, name, _arity} = call, ["spawn", "task", _runs, _arg]} <-
                  Tables.by_call(Clientlib.StartTables, "spawn_api") do
              {call,
               if(Map.fetch!(links, {mod, name}) == "linked", do: "task", else: "task_nolink")}
            end
        )
      )
    )
  end

  @doc """
  The calls that send a message or arm a timer that will
  (`message_send_api`): the argument holding the message.
  """
  @spec message_arguments() :: %{mfa() => non_neg_integer()}
  def message_arguments do
    unquote(
      Macro.escape(
        Map.new(sends, fn {call, [message, _target, _delivery]} -> {call, message} end)
      )
    )
  end

  @doc """
  The subscriptions and their undoing a LiveView's walk reads
  (`pubsub_api`, but for the calls `pubsub_uncounted` takes out), each
  with its operation.
  """
  @spec live_view_pubsub() :: %{mfa() => String.t()}
  def live_view_pubsub do
    unquote(
      Macro.escape(
        for {{mod, name, arity} = call, [operation]} <- pubsub,
            ["live_view", inspect(mod), Atom.to_string(name), arity] not in uncounted,
            into: %{},
            do: {call, operation}
      )
    )
  end

  @doc """
  The functions of a Phoenix endpoint that subscribe or undo it
  (`endpoint_subscription`), by name and arity, each with its
  operation.
  """
  @spec endpoint_subscriptions() :: %{{atom(), arity()} => String.t()}
  def endpoint_subscriptions do
    unquote(
      Macro.escape(
        Map.new(
          Tables.rows(Clientlib.MessageTables)["endpoint_subscription"],
          fn [name, arity, operation] -> {{String.to_atom(name), arity}, operation} end
        )
      )
    )
  end

  @doc "The calls that ask whether a LiveView's socket is connected (`live_view_ask_api`)."
  @spec live_view_asks() :: [mfa()]
  def live_view_asks,
    do: unquote(Macro.escape(Tables.calls(Clientlib.MessageTables, "live_view_ask_api")))
end
