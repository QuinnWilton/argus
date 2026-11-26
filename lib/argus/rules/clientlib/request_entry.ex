defmodule Argus.Rules.Clientlib.RequestEntry do
  @moduledoc """
  External data entry points. unsafe_input tracks their data to unsafe operations and
  unbounded process creation; `Argus.Rules.Clientlib.Concurrency` treats reachable functions as
  possible concurrent work. Requires `Argus.Rules.Clientlib.Imports` and
  `Argus.Rules.Clientlib.Behaviours`.
  """

  use Herbrand.Rules

  # Callbacks receiving externally controlled data. Preserve kind in findings to identify
  # the entry surface reaching the sink.

  relation request_entry(func: func_id, kind: symbol)

  # Plug.call/2 receives the conn. A Phoenix controller is a Plug too, but
  # its call/2 reaches its actions only through an apply (below).
  rule request_entry(func, "plug") do
    behaves_as(mod, "Plug")
    function_def(func: func, mod: mod, name: "call", arity: 2)
  end

  @doc """
  Phoenix controller actions are dynamically dispatched and lack ordinary call edges.
  Treat every exported arity-2 controller function as a request entry, covering actions
  and function plugs. Do not require visible routes because the router may be outside
  the program.
  """
  relation phoenix_controller(mod: module_name), private: true

  rule phoenix_controller(mod) do
    behaves_as(mod, "Plug")
    function_def(mod: mod, name: "phoenix_controller_pipeline", arity: 2)
  end

  rule request_entry(func, "controller") do
    phoenix_controller(mod)
    function_def(func: func, mod: mod, name: name, arity: 2, exported: 1)
    name != "call"
    name != "action"
    name != "phoenix_controller_pipeline"
  end

  # LiveView: mount/3 takes params, handle_params/3 takes the query string,
  # handle_event/3 takes whatever the client's JS pushed.
  rule request_entry(func, "live_view") do
    behaves_as(mod, "Phoenix.LiveView")
    function_def(func: func, mod: mod, name: name, arity: arity)
    arity = 3
    (name = "mount") or (name = "handle_params") or (name = "handle_event")
  end

  rule request_entry(func, "live_component") do
    behaves_as(mod, "Phoenix.LiveComponent")
    function_def(func: func, mod: mod, name: "handle_event", arity: 3)
  end

  # Channels are the websocket surface: handle_in/3 is raw client payload.
  rule request_entry(func, "channel") do
    behaves_as(mod, "Phoenix.Channel")
    function_def(func: func, mod: mod, name: "handle_in", arity: 3)
  end

  # Socket data supplied to ThousandIsland handlers, and WebSocket frame payloads
  # supplied to WebSock handlers.
  rule request_entry(func, "socket") do
    behaves_as(mod, "ThousandIsland.Handler")
    function_def(func: func, mod: mod, name: "handle_data", arity: 3)
  end

  rule request_entry(func, "websocket") do
    behaves_as(mod, "WebSock")
    function_def(func: func, mod: mod, name: "handle_in", arity: 2)
  end

  # A module implementing the `acceptor` behaviour (the acceptor_pool framework) takes
  # over a socket the pool accepted and, after `gen_server:enter_loop`, receives the
  # peer's bytes as `{tcp|ssl, _, Data}` in its handle_info/2. The pool opens the socket,
  # not this module, so socket_active never names it; the behaviour is the witness. On an
  # unauthenticated plane those bytes are attacker-controlled, so handle_info/2 is a
  # socket data entry, like a direct-open handler's.
  rule request_entry(func, "acceptor_socket") do
    behaves_as(mod, b)
    (b = ":acceptor") or (b = "acceptor")
    function_def(func: func, mod: mod, name: "handle_info", arity: 2)
  end

  # A process that opens a raw TCP/UDP/SSL socket in an active mode receives the peer's
  # bytes in its handle_info/2. That entry reads socket_active, so it lives in
  # Argus.Rules.Clientlib.RequestSocket, included only by analyses that register the argument
  # extractors.

  # Treat background-job arguments as potentially untrusted: user-facing code may enqueue
  # them through storage.
  rule request_entry(func, "oban_job") do
    behaves_as(mod, "Oban.Worker")
    function_def(func: func, mod: mod, name: "perform", arity: 1)
  end

  # Broadway producers receive externally supplied queue or topic messages, which
  # processors may handle concurrently.
  rule request_entry(func, "broadway") do
    behaves_as(mod, "Broadway")
    function_def(func: func, mod: mod, name: name, arity: arity)
    ((name = "handle_message") and (arity = 3)) or ((name = "handle_batch") and (arity = 4))
  end

  # Identify only parameters carrying external data. Exclude application-owned LiveView
  # sockets, Plug options and endpoint-signed mount sessions.

  relation request_param(func: func_id, pos: number)

  # The conn: params, headers, body, cookies, path.
  rule request_param(func, 0), do: request_entry(func, "plug")

  # A controller action's conn and params.
  rule request_param(func, 0), do: request_entry(func, "controller")
  rule request_param(func, 1), do: request_entry(func, "controller")

  # handle_event/3: the event name and the pushed params.
  rule request_param(func, 0) do
    request_entry(func, "live_view")
    function_def(func: func, name: "handle_event", arity: 3)
  end

  rule request_param(func, 1) do
    request_entry(func, "live_view")
    function_def(func: func, name: "handle_event", arity: 3)
  end

  # handle_params/3: the params and the uri.
  rule request_param(func, 0) do
    request_entry(func, "live_view")
    callback_function(callback: "handle_params", func: func)
  end

  rule request_param(func, 1) do
    request_entry(func, "live_view")
    callback_function(callback: "handle_params", func: func)
  end

  # mount/3: the params. The session (position 1) is server-written.
  rule request_param(func, 0) do
    request_entry(func, "live_view")
    function_def(func: func, name: "mount", arity: 3)
  end

  # A component's event name and params; a channel's event and payload.
  rule request_param(func, 0), do: request_entry(func, "live_component")
  rule request_param(func, 1), do: request_entry(func, "live_component")
  rule request_param(func, 0), do: request_entry(func, "channel")
  rule request_param(func, 1), do: request_entry(func, "channel")

  # The bytes read off the socket; the frame, `{payload, opcode: op}`.
  rule request_param(func, 0), do: request_entry(func, "socket")
  rule request_param(func, 0), do: request_entry(func, "websocket")

  # The `{tcp|ssl, _, Data}` message delivered to an acceptor handler's handle_info/2;
  # the body destructures the peer's bytes out and the flow walk follows them.
  rule request_param(func, 0), do: request_entry(func, "acceptor_socket")

  # The job: its args round-tripped through storage from user-facing code.
  rule request_param(func, 0), do: request_entry(func, "oban_job")

  # The message, or the batch of messages; the processor name and context
  # are the pipeline's own.
  rule request_param(func, 1), do: request_entry(func, "broadway")
end
