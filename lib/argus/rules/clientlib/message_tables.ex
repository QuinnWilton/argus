defmodule Argus.Rules.Clientlib.MessageTables do
  @moduledoc """
  The calls that put a message in a mailbox, now or later, and the
  calls that subscribe a process to messages, as facts: what the
  host's walks of a mailbox's writers read
  (`Argus.Extractors.ErrorHandling`, `Argus.Extractors.ClauseCall`,
  `Argus.Extractors.LiveView`).

  The host's views are generated from the facts here when argus is
  compiled (`Argus.MessageTable`), and a fact a package adds does not
  reach them.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both. A position is 0-based.
  """

  use Herbrand.Rules, library: true

  @doc """
  A call that sends a message or arms a timer that will: the argument
  holding the message, the process it goes to (the one an argument
  names, or the calling process), and how it is delivered: `send` now,
  `timer` later as the message itself, `timeout` later inside
  `{:timeout, ref, message}` (`:erlang.start_timer/3,4`).
  """
  relation message_send_api(
             mod: symbol,
             name: symbol,
             arity: number,
             message: number,
             target: process_arg,
             delivery: symbol
           )

  facts message_send_api: [
          {":erlang", "send", 2, 1, {:arg, 0}, "send"},
          {":erlang", "send", 3, 1, {:arg, 0}, "send"},
          {"Process", "send_after", 3, 1, {:arg, 0}, "timer"},
          {"Process", "send_after", 4, 1, {:arg, 0}, "timer"},
          {":erlang", "send_after", 3, 2, {:arg, 1}, "timer"},
          {":erlang", "send_after", 4, 2, {:arg, 1}, "timer"},
          {":erlang", "start_timer", 3, 2, {:arg, 1}, "timeout"},
          {":erlang", "start_timer", 4, 2, {:arg, 1}, "timeout"},
          {":timer", "send_after", 2, 1, {:self}, "timer"},
          {":timer", "send_after", 3, 2, {:arg, 1}, "timer"},
          {":timer", "send_interval", 2, 1, {:self}, "timer"},
          {":timer", "send_interval", 3, 2, {:arg, 1}, "timer"}
        ]

  @doc "A call that cancels a timer: its message may be in the mailbox already."
  relation timer_cancel_api(mod: symbol, name: symbol, arity: number)

  facts timer_cancel_api: [
          {"Process", "cancel_timer", 1},
          {"Process", "cancel_timer", 2},
          {":erlang", "cancel_timer", 1},
          {":erlang", "cancel_timer", 2},
          {":erlang", "cancel_timer", 3}
        ]

  @doc """
  A call that subscribes the calling process to messages others
  publish (`subscribe`), or undoes it (`unsubscribe`): a topic of
  `Phoenix.PubSub`, a process group, a `Registry` key, an event
  manager's handler.
  """
  relation pubsub_api(mod: symbol, name: symbol, arity: number, operation: symbol)

  facts pubsub_api: [
          {"Phoenix.PubSub", "subscribe", 2, "subscribe"},
          {"Phoenix.PubSub", "subscribe", 3, "subscribe"},
          {"Phoenix.PubSub", "unsubscribe", 2, "unsubscribe"},
          {":pg", "join", 2, "subscribe"},
          {":pg", "join", 3, "subscribe"},
          {":pg", "leave", 2, "unsubscribe"},
          {":pg", "leave", 3, "unsubscribe"},
          {"Registry", "register", 3, "subscribe"},
          {":pg2", "join", 2, "subscribe"},
          {":gen_event", "add_handler", 3, "subscribe"}
        ]

  @doc """
  A call of `pubsub_api` that a reader does not read: the walk of a
  LiveView's subscriptions (`live_view`) held `Phoenix.PubSub`'s and
  `:pg`'s calls and not these, with nothing to say why.
  """
  relation pubsub_uncounted(reader: symbol, mod: symbol, name: symbol, arity: number)

  facts pubsub_uncounted: [
          {"live_view", "Registry", "register", 3},
          {"live_view", ":pg2", "join", 2},
          {"live_view", ":gen_event", "add_handler", 3}
        ]

  @doc """
  A function of a Phoenix endpoint, by name and arity, that subscribes
  the caller to a topic or undoes it: `Endpoint.subscribe/1,2`,
  `Endpoint.unsubscribe/1`, in whichever module is the endpoint.
  """
  relation endpoint_subscription(name: symbol, arity: number, operation: symbol)

  facts endpoint_subscription: [
          {"subscribe", 1, "subscribe"},
          {"subscribe", 2, "subscribe"},
          {"unsubscribe", 1, "unsubscribe"}
        ]

  @doc """
  A call that asks whether a LiveView's socket is connected, or that
  answers only on a connected one.
  """
  relation live_view_ask_api(mod: symbol, name: symbol, arity: number)

  facts live_view_ask_api: [
          {"Phoenix.LiveView", "connected?", 1},
          {"Phoenix.LiveView", "get_connect_params", 1}
        ]
end
