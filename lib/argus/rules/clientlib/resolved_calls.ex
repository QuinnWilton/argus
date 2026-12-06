defmodule Argus.Rules.Clientlib.ResolvedCalls do
  @moduledoc """
  Infer unresolved same-module server targets from client-wrapper message tags. A
  wrapper sending a tag handled by its own module is attributed there; proxies sending
  only another server's tags are not. This supplements literal sync_call targets.
  Requires `Argus.Rules.Clientlib.Imports` and staged call_tag facts.
  """

  use Herbrand.Rules

  @doc """
  The wrapper's own module handles the tag it sends, so the target is that
  module.
  """
  relation self_directed_call(caller: func_id, callee_mod: module_name), private: true

  rule self_directed_call(caller, mod) do
    call_tag(caller: caller, kind: "call", tag: tag)
    function_def(func: caller, mod: mod)
    handle_call_function(mod, handler)
    callback_tag(handler, "handle_call", tag)
  end

  # A self-directed call is a sync dependency on the caller's own module.
  rule sync_dependency(caller, {:mod, mod}), do: self_directed_call(caller, mod)

  # The request it makes is the tag its own handler answers.
  rule sync_request_at(func: caller, site: {:at, id}, mod: {:mod, mod}, tag: {:tag, tag}) do
    call_tag(id: id, caller: caller, kind: "call", tag: tag)
    function_def(func: caller, mod: mod)
    handle_call_function(mod, handler)
    callback_tag(handler, "handle_call", tag)
  end
end
