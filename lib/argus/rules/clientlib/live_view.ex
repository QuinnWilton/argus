defmodule Argus.Rules.Clientlib.LiveView do
  @moduledoc """
  LiveView lifecycle and subscriptions. `static_render_callback` identifies callbacks
  that also run before connection in the HTTP process. `connected_guarded` identifies
  calls restricted to the connected phase.
  Subscriptions include PubSub, pg, endpoint APIs, and dynamic endpoint calls;
  `subscription_call` records matching removals. `in_endpoint` attributes endpoint
  internals to the caller's subscription. Requires `Argus.Rules.Clientlib.Imports` and
  `Argus.Rules.Clientlib.Behaviours`.
  """

  use Herbrand.Rules

  relation static_render_callback(mod: module_name, func: func_id)

  rule static_render_callback(m, f) do
    behaves_as(m, "Phoenix.LiveView")
    function_def(func: f, mod: m, name: "mount", arity: 3)
  end

  rule static_render_callback(m, f) do
    behaves_as(m, "Phoenix.LiveView")
    callback_function(m, "handle_params", f)
  end

  rule static_render_callback(m, f) do
    behaves_as(m, "Phoenix.LiveComponent")
    function_def(func: f, mod: m, name: "mount", arity: 1)
  end

  rule static_render_callback(m, f) do
    behaves_as(m, "Phoenix.LiveComponent")
    function_def(func: f, mod: m, name: "update", arity: 2)
  end

  rule static_render_callback(m, f) do
    function_def(func: f, mod: m, name: "on_mount", arity: 4, exported: 1)
  end

  relation endpoint_module(mod: module_name), private: true, inline: true

  rule endpoint_module(m), do: function_def(mod: m, name: "__sockets__", arity: 0)

  relation in_endpoint(func: func_id)

  rule in_endpoint(f) do
    endpoint_module(m)
    function_def(func: f, mod: m)
  end

  @doc """
  The call at `site` in `func` subscribes (`op` "subscribe") or undoes a
  subscription ("unsubscribe").
  """
  relation subscription_call(site: instr_id, func: func_id, operation: pubsub_op)

  rule subscription_call(id, f, op) do
    pubsub_call(id: id, func: f, operation: op, via: "pubsub")
  end

  rule subscription_call(id, f, op), do: pubsub_call(id: id, func: f, operation: op, via: "apply")

  rule subscription_call(id, f, op) do
    pubsub_call(id: id, func: f, operation: op, via: m)
    endpoint_module(m)
  end
end
