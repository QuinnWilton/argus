defmodule Argus.Rules.Analyses.Mailbox.StatemTimeouts do
  @moduledoc """
  gen_statem timeouts armed with no clause for the event they deliver.
  """

  use Herbrand.Rules

  @doc """
  Unhandled gen_statem timeouts

  An armed timeout produces its own event type, such as :timeout or :state_timeout, not
  :info. Report when no callback handles that type or accepts every type. The arming
  action is the witness.
  """
  relation unhandled_timeout(mod: module_name, state: symbol, kind: timeout_kind)
  output unhandled_timeout

  # The kinds of gen_statem timeout.
  type timeout_kind :: one_of("event_timeout", "generic_timeout", "state_timeout")

  @doc "A state arms a timeout whose event no clause of the machine takes."
  relation timeout_without_clause(mod: module_name, state: symbol, kind: timeout_kind),
    private: true

  rule timeout_without_clause(mod, state, kind) do
    arms_timeout(mod: mod, state: state, kind: kind, event_type: event_type)
    not statem_handles_event(mod, event_type)
  end

  rule unhandled_timeout(mod, state, kind), do: timeout_without_clause(mod, state, kind)

  @doc """
  Map an armed statem timeout to its delivered event type: timeout, state_timeout, or
  the tagged tuple `{:timeout, name}` for named timeouts.
  """
  relation arms_timeout(mod: module_name, state: symbol, kind: timeout_kind, event_type: symbol),
    inline: true,
    private: true

  rule arms_timeout(mod: mod, state: state, kind: "event_timeout", event_type: "timeout") do
    statem_timeout(mod: mod, state: state, type: "event_timeout")
  end

  rule arms_timeout(mod: mod, state: state, kind: "generic_timeout", event_type: "{timeout}") do
    statem_timeout(mod: mod, state: state, type: "generic")
  end

  rule arms_timeout(mod: mod, state: state, kind: "state_timeout", event_type: "state_timeout") do
    statem_timeout(mod: mod, state: state, type: "state_timeout")
  end

  @doc """
  Some callback of the machine has a clause for the event type, or
  accepts any type.
  """
  relation statem_handles_event(mod: module_name, event_type: symbol), private: true

  rule statem_handles_event(mod, type), do: statem_event_clause(mod: mod, event_type: type)
  rule statem_handles_event(mod, "timeout"), do: statem_event_catchall(mod: mod)
  rule statem_handles_event(mod, "state_timeout"), do: statem_event_catchall(mod: mod)
  rule statem_handles_event(mod, "{timeout}"), do: statem_event_catchall(mod: mod)
end
