defmodule Argus.Rules.Analyses.Mailbox.RepeatedSubscriptions do
  @moduledoc """
  Subscriptions a repeatable callback takes again on every run.
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Mailbox.Shared

  @doc """
  Repeated subscriptions

  A repeatable callback subscribing again can multiply PubSub deliveries or group
  memberships. Check the acquisition site without requiring a literal topic. An
  unsubscribe on the same callback's path is treated as a swap; one in another callback
  does not qualify. Exclude sites reachable only through once-per-incarnation clauses.
  """
  relation repeated_subscription(mod: module_name, entry: func_id, func: func_id, site: instr_id)
  output repeated_subscription

  @doc """
  A repeated callback subscribes on every run without unsubscribing, accumulating
  subscriptions.
  """
  relation subscribes_again(entry: func_id, subscription: instr_id), private: true

  rule subscribes_again(entry, subscription) do
    callback_runs_again(entry)
    reached_every_run(entry, subscription)
    subscribes(subscription)
    not entry_unsubscribes(entry)
  end

  rule repeated_subscription(mod: m, entry: e, func: f, site: id) do
    subscribes_again(e, id)
    function_def(func: e, mod: m)
    subscription_call(id, f, "subscribe")
  end

  @doc """
  A callback that runs again and again, whenever its request or message
  comes (again_root, `Argus.Rules.Clientlib.Runs`).
  """
  relation callback_runs_again(entry: func_id), inline: true, private: true

  rule callback_runs_again(e), do: again_root(e, "callback")

  @doc "The call at `subscription` subscribes (subscription_call)."
  relation subscribes(subscription: instr_id), private: true

  rule subscribes(id), do: subscription_call(site: id, operation: "subscribe")

  @doc """
  `entry` reaches the subscription on its own stack without crossing a once-only site
  or state-dependent call. See repeat_reach.
  """
  relation reached_every_run(entry: func_id, subscription: symbol), inline: true, private: true

  rule reached_every_run(e, id), do: repeat_reach.reaches(e, id)

  instance subscription_reach = Backward[target: symbol], edge: own_stack_edge

  rule subscription_reach.seed(f, id), do: subscription_call(site: id, func: f)

  relation entry_unsubscribes(entry: func_id), private: true

  rule entry_unsubscribes(e) do
    subscription_reach.reaches(e, id)
    subscription_call(site: id, operation: "unsubscribe")
  end

  # Trace subscriptions backward through same-process calls not restricted to once-only
  # sites. Attribute endpoint internals to the caller's subscription site.
  instance repeat_reach = BackwardUnguardedSameProcess[target: symbol]

  rule repeat_reach.seed(f, id) do
    subscription_call(id, f, "subscribe")
    not once_site(id, f)
    not subscription_decided(id)
    not in_endpoint(f)
  end

  rule repeat_reach.guarded(s), do: once_site(site: s)

  # A state-dependent subscription checks a callback's final state parameter, directly or
  # forwarded to a helper. Covers membership tests, stored-pid comparisons, and head
  # patterns.
  rule repeat_reach.guarded(s), do: subscription_decided(s)

  @doc """
  The subscription at `site` is decided by the callback's state, and by no test of a
  field against atoms. Such a test is a gate (state_gate), and a subscription behind one
  is held to the gate's own proof: it runs once where every way out closes the gate
  (once_site), and again where one hands the state back as it came. A monitor whose
  reference is dropped is not held so (state_decided alone excuses it): a gate another
  handler opens again is most often opened by that monitor's own `:DOWN`.
  """
  relation subscription_decided(site: instr_id), private: true

  rule subscription_decided(s) do
    state_decided(s)
    not state_gate(site: s)
  end
end
