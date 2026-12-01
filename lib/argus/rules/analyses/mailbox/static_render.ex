defmodule Argus.Rules.Analyses.Mailbox.StaticRender do
  @moduledoc """
  Registrations a LiveView callback makes while it may be running in the HTTP
  connection's process.
  """

  use Herbrand.Rules

  @doc """
  Registrations during static rendering

  A LiveView callback may run in the HTTP connection process before the connected
  mount. Subscriptions, self-timers, and monitors reached there can leave that process
  receiving LiveView messages. Report the registration site and entry callback unless
  every path is guarded by a successful connection check. `kind` is subscribe, timer,
  or monitor.
  """
  relation static_render_registration(
             mod: module_name,
             entry: func_id,
             func: func_id,
             site: instr_id,
             kind: symbol
           )

  output static_render_registration

  @doc """
  A callback reachable during static rendering registers for messages without a
  successful connected?/1 check, registering the HTTP connection's process.
  """
  relation registered_on_static_render(entry: func_id, registration: instr_id), private: true

  rule registered_on_static_render(entry, registration) do
    runs_on_static_render(entry)
    reaches_unconnected(entry, registration)
    registers_process(registration)
  end

  rule static_render_registration(mod: m, entry: e, func: f, site: id, kind: kind) do
    registered_on_static_render(e, id)
    static_render_callback(m, e)
    process_registration(id, f, kind)
  end

  @doc """
  The callback runs on the static render as well as the connected one
  (static_render_callback, `Argus.Rules.Clientlib.LiveView`).
  """
  relation runs_on_static_render(entry: func_id), inline: true, private: true

  rule runs_on_static_render(e), do: static_render_callback(func: e)

  @doc """
  The call at `registration` registers the process for later messages
  (process_registration).
  """
  relation registers_process(registration: instr_id), inline: true, private: true

  rule registers_process(id), do: process_registration(site: id)

  @doc """
  `entry` reaches the registration in its own process along calls not on
  a true arm of connected?/1 (render_reach).
  """
  relation reaches_unconnected(entry: func_id, registration: symbol), inline: true, private: true

  rule reaches_unconnected(e, id), do: render_reach.reaches(e, id)

  relation process_registration(site: instr_id, func: func_id, kind: symbol),
    inline: true,
    private: true

  rule process_registration(id, f, "subscribe"), do: mailbox_writer(id, f, "pubsub")
  rule process_registration(id, f, "subscribe"), do: subscription_call(id, f, "subscribe")
  rule process_registration(id, f, "timer"), do: timer_arm(id: id, func: f, target: "self")
  rule process_registration(id, f, "monitor"), do: monitor_call(id: id, func: f)

  # Trace registrations backward through same-process calls without successful connection
  # guards. Attribute endpoint-internal subscriptions to the caller's endpoint API site.
  instance render_reach = BackwardUnguardedSameProcess[target: symbol]

  rule render_reach.seed(f, id) do
    process_registration(site: id, func: f)
    not connected_guarded(id, f)
    not in_endpoint(f)
  end

  rule render_reach.guarded(id), do: connected_guarded(id: id)
end
