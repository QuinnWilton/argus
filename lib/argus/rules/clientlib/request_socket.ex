defmodule Argus.Rules.Clientlib.RequestSocket do
  @moduledoc """
  Socket-handler request entries, scoped to analyses that extract socket
  facts. A process that opens a raw TCP/UDP/SSL socket in an active mode
  receives the peer's bytes as `{tcp|udp|ssl, _, Data}` messages delivered to
  its handle_info/2. That data is attacker-controlled on an unauthenticated
  plane (a plaintext cluster overlay, a UDP discovery port), so handle_info/2
  is a socket data entry, like a framework handler's.

  This rule reads socket_active, which stage 0 derives from the argument
  facts (Argus.Rules.Clientlib.SocketCalls), so it lives apart from
  `Argus.Rules.Clientlib.RequestEntry`: an analysis that includes it must register the
  argument extractors. Requires `Argus.Rules.Clientlib.RequestEntry` (which declares
  request_entry/request_param) and `Argus.Rules.Clientlib.SocketActivation`.
  """

  use Herbrand.Rules

  # The socket must be shown active (socket_activation), or its options built at run
  # time around a literal part asking for an active mode (`dynamic_active`): the program
  # asked for the peer's bytes as messages. Options built with no such part, or handed in
  # by a caller the program does not show, say nothing.
  rule request_entry(func, "raw_socket") do
    socket_activation(func: opener)
    function_def(func: opener, mod: mod)
    callback_function(mod, "handle_info", func)
  end

  rule request_entry(func, "raw_socket") do
    socket_active(func: opener, mode: {:says, "dynamic_active"})
    function_def(func: opener, mod: mod)
    callback_function(mod, "handle_info", func)
  end

  # The message delivered to handle_info/2; its `{tcp|udp|ssl, _, Data}` shape
  # carries the peer's bytes, which the body destructures out and the flow walk
  # follows.
  rule request_param(func, 0), do: request_entry(func, "raw_socket")
end
