defmodule Argus.Rules.Analyses.Mailbox.UnhandledInfo do
  @moduledoc """
  Messages from a known source that no handler of the receiving server takes.
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Mailbox.Shared

  # What a server does with a message no clause names.
  type fallback :: one_of("catch_all", "crash", "default", "state_crash")

  @doc """
  Messages without a server handler

  Require a known source: a send, self-timer, monitor, active socket, node
  subscription, port, uncollected task, or late reply after a timed receive. Check
  literal atoms, tagged tuples, and recognized runtime shapes.
  `fallback = crash`: handle_info has clauses but none matches.
  `catch_all`: a catch-all only logs or ignores the message.
  `default`: GenServer's default handler logs and drops it.
  `state_crash`: no gen_statem callback accepts the :info message.
  Exclude forwarding catch-alls, compatible shape-only clauses, matching selective
  receives, and locally collected or flushed monitors. :DOWN handlers must accept every
  reason. A missing catch-all without a known message is not reported.
  """
  relation unhandled_info(
             mod: module_name,
             func: func_id,
             site: instr_id,
             message: message,
             source: symbol,
             server: module_name,
             handler: func_id,
             fallback: fallback
           )

  output unhandled_info

  @doc """
  No handle_info/2 clause or same-process receive accepts the message. It either
  crashes the server or is dropped by a catch-all.
  """
  relation unhandled_message(
             server: module_name,
             site: instr_id,
             message: message,
             source: symbol,
             handler: func_id,
             fallback: fallback
           ),
           private: true

  rule unhandled_message(
         server: server,
         site: site,
         message: message,
         source: source,
         handler: handler,
         fallback: fallback
       ) do
    sent_to_server(server: {:mod, server}, site: site, message: message, source: source)
    runs_gen_server(server)
    info_fallback(mod: server, message: message, handler: handler, fallback: fallback)
    fallback_judged(source, fallback)
    not taken_at(handler, site, message)
    not server_receives(server, message)
  end

  @doc """
  A trapping server handles some EXIT messages but lacks a clause accepting every exit
  reason from a linked process.
  """
  relation unhandled_exit(
             server: module_name,
             link: instr_id,
             message: message,
             handler: func_id
           ),
           private: true

  rule unhandled_exit(server: server, link: link, message: message, handler: handler) do
    trapped_exit(server: {:mod, server}, link: link, message: message)
    runs_gen_server(server)
    partial_handle_info(server, handler)
    takes_some_exits(handler)
    not taken_at(handler, link, message)
  end

  @doc """
  A timed receive can leave a late message for handle_info, which crashes if no clause
  accepts it. The original receive cannot suppress this finding.
  """
  relation late_message_unhandled(
             server: module_name,
             receive: instr_id,
             message: message,
             handler: func_id
           ),
           private: true

  rule late_message_unhandled(server: server, receive: recv, message: message, handler: handler) do
    left_by_timed_receive(server: {:mod, server}, receive: recv, message: message)
    runs_gen_server(server)
    partial_handle_info(server, handler)
    not taken_at(handler, recv, message)
  end

  @doc """
  A timer's tag is recognized, but its message shape matches no clause head. For
  example, {:tick, 1, :slow} does not match {:tick, n}.
  """
  relation timer_shape_unhandled(
             server: module_name,
             arm: instr_id,
             message: message,
             handler: func_id,
             fallback: fallback
           ),
           private: true

  rule timer_shape_unhandled(
         server: server,
         arm: arm,
         message: message,
         handler: handler,
         fallback: fallback
       ) do
    timer_to_itself(server: {:mod, server}, arm: arm, message: message)
    runs_gen_server(server)
    info_fallback(mod: server, message: message, handler: handler, fallback: fallback)
    info_taken(handler, message)
    timer_refused(handler, arm)
    not server_receives(server, message)
  end

  @doc """
  A gen_statem is sent a message no callback of the machine takes, and a
  state function with no :info catch-all crashes on it (below).
  """
  relation statem_message_unhandled(
             machine: module_name,
             site: instr_id,
             message: message,
             callback: func_id
           ),
           private: true

  rule statem_message_unhandled(
         machine: machine,
         site: site,
         message: message,
         callback: callback
       ) do
    sent_to_server(server: {:mod, machine}, site: site, message: message)
    statem_info_partial(machine, callback)
    not statem_takes(machine, message)
    not server_receives(machine, message)
  end

  @doc """
  A timed receive in gen_statem expires; its eventual reply becomes an unhandled :info
  event.
  """
  relation statem_late_message_unhandled(
             machine: module_name,
             receive: instr_id,
             message: message,
             callback: func_id
           ),
           private: true

  rule statem_late_message_unhandled(
         machine: machine,
         receive: recv,
         message: message,
         callback: callback
       ) do
    left_by_timed_receive(server: {:mod, machine}, receive: recv, message: message)
    statem_info_partial(machine, callback)
    not statem_takes(machine, message)
  end

  rule unhandled_info(
         mod: mod,
         func: f,
         site: id,
         message: msg,
         source: source,
         server: m,
         handler: h,
         fallback: fallback
       ) do
    unhandled_message(
      server: m,
      site: id,
      message: msg,
      source: source,
      handler: h,
      fallback: fallback
    )

    sent_to_server(server: {:mod, m}, func: f, site: id, message: msg, source: source)
    function_def(func: f, mod: mod)
  end

  rule unhandled_info(
         mod: mod,
         func: f,
         site: id,
         message: msg,
         source: "exit",
         server: m,
         handler: h,
         fallback: "crash"
       ) do
    unhandled_exit(server: m, link: id, message: msg, handler: h)
    trapped_exit(server: {:mod, m}, func: f, link: id, message: msg)
    function_def(func: f, mod: mod)
  end

  rule unhandled_info(
         mod: mod,
         func: g,
         site: r,
         message: msg,
         source: "late",
         server: m,
         handler: h,
         fallback: "crash"
       ) do
    late_message_unhandled(server: m, receive: r, message: msg, handler: h)
    left_by_timed_receive(server: {:mod, m}, func: g, receive: r, message: msg)
    function_def(func: g, mod: mod)
  end

  rule unhandled_info(
         mod: mod,
         func: f,
         site: id,
         message: msg,
         source: "timer",
         server: m,
         handler: h,
         fallback: fallback
       ) do
    timer_shape_unhandled(server: m, arm: id, message: msg, handler: h, fallback: fallback)
    timer_to_itself(server: {:mod, m}, func: f, arm: id, message: msg)
    function_def(func: f, mod: mod)
  end

  rule unhandled_info(
         mod: mod,
         func: f,
         site: id,
         message: msg,
         source: source,
         server: m,
         handler: h,
         fallback: "state_crash"
       ) do
    statem_message_unhandled(machine: m, site: id, message: msg, callback: h)
    sent_to_server(server: {:mod, m}, func: f, site: id, message: msg, source: source)
    function_def(func: f, mod: mod)
  end

  rule unhandled_info(
         mod: mod,
         func: g,
         site: r,
         message: msg,
         source: "late",
         server: m,
         handler: h,
         fallback: "state_crash"
       ) do
    statem_late_message_unhandled(machine: m, receive: r, message: msg, callback: h)
    left_by_timed_receive(server: {:mod, m}, func: g, receive: r, message: msg)
    function_def(func: g, mod: mod)
  end

  @doc """
  `func` sends `server` `message` at `site` (info_message, below), from
  any source but a timed receive's leftover.
  """
  relation sent_to_server(
             server: module,
             func: func_id,
             site: instr_id,
             message: message,
             source: symbol
           ),
           private: true

  rule sent_to_server(server: m, func: f, site: id, message: msg, source: source) do
    info_message(server: m, func: f, site: id, message: msg, source: source)
    source != "late"
  end

  @doc """
  What a timed receive at `recv` in `func` leaves behind for `server`
  (info_message's source "late").
  """
  relation left_by_timed_receive(
             server: module,
             func: func_id,
             receive: instr_id,
             message: message
           ), inline: true, private: true

  rule left_by_timed_receive(server: m, func: g, receive: r, message: msg) do
    info_message(server: m, func: g, site: r, message: msg, source: "late")
  end

  @doc """
  The exit of a process `func` links to at `link`, in a server that
  traps exits (info_message's source "exit").
  """
  relation trapped_exit(server: module, func: func_id, link: instr_id, message: message),
    inline: true,
    private: true

  rule trapped_exit(server: m, func: f, link: id, message: msg) do
    info_message(server: m, func: f, site: id, message: msg, source: "exit")
  end

  @doc """
  A timer `func` arms at `arm` for the server it runs in (info_message's
  source "timer").
  """
  relation timer_to_itself(server: module, func: func_id, arm: instr_id, message: message),
    inline: true,
    private: true

  rule timer_to_itself(server: m, func: f, arm: id, message: msg) do
    info_message(server: m, func: f, site: id, message: msg, source: "timer")
  end

  @doc """
  The server takes its messages in handle_info/2: a gen_server-like
  behaviour's, not a gen_statem's.
  """
  relation runs_gen_server(server: module_name), private: true

  rule runs_gen_server(m) do
    gen_server_like(m)
    not statem_process(m)
  end

  @doc """
  A message a server is sent, and where it comes from: `func` sends it
  at `site`, to a server running `server`'s callbacks.
  """
  relation info_message(
             server: module,
             func: func_id,
             site: instr_id,
             message: message,
             source: symbol
           ),
           private: true

  rule info_message(server: m, func: f, site: id, message: msg, source: "send") do
    send_target(id: id, func: f, message: msg, process: p)
    msg != {:dynamic}
    not send_envelope(id)
    not approximated_process(p)
    server_process(p, m)
  end

  # A target only the selective stage's field-insensitive pass resolves (approximated_process)
  # is one of the processes its source reaches anywhere: a server among
  # them is sent the message only when every target is one of that
  # module's servers, as a send to a registered name of its own resolves.
  rule info_message(server: m, func: f, site: id, message: msg, source: "send") do
    send_target(id: id, func: f, message: msg, process: p)
    msg != {:dynamic}
    not send_envelope(id)
    approximated_process(p)
    server_process(p, m)
    not sends_elsewhere(id, m)
  end

  @doc "The send at `id` may reach a process that is not one of `mod`'s servers."
  relation sends_elsewhere(id: instr_id, mod: module), private: true

  rule sends_elsewhere(id, m) do
    send_target(id: id, func: f, process: p)
    server_process(p, m)
    send_target(id: id, func: f, process: q)
    not server_process(q, m)
  end

  # Timers and monitors created on a server callback's stack deliver messages to that
  # server, even when created in another module. See RunsInServer.
  instance info_reach = RunsInServer

  rule info_reach.seed(f) do
    timer_arm(id: id, func: f, target: "self")
    timer_tag(id: id)
  end

  rule info_reach.seed(f), do: start_timer_arm(func: f, target: "self")
  rule info_reach.seed(f), do: monitor_call(func: f)
  rule info_reach.seed(f), do: socket_activation(func: f)
  rule info_reach.seed(f), do: socket_opened(func: f)
  rule info_reach.seed(f), do: node_events(func: f)
  rule info_reach.seed(f), do: port_opened(func: f)
  rule info_reach.seed(f), do: mailbox_writer(func: f, kind: "task_nolink")
  rule info_reach.seed(f), do: starts_linked_task(func: f)
  rule info_reach.seed(f), do: late_wait(func: f)
  rule info_reach.seed(f), do: link_site(func: f)

  relation runs_in_server(mod: module_name, func: func_id), inline: true

  rule runs_in_server(m, f), do: info_reach.runs(m, f)

  # Analyze atom messages and tuples with atom tags. A literal atom is the atom, and a
  # literal tuple keeps its spelling; a constructed tuple is known by its tag, as
  # process_send_var's is.
  rule info_message(server: {:mod, m}, func: f, site: id, message: msg, source: "timer") do
    armed_for_itself(id, f, msg)
    runs_in_server(m, f)
  end

  @doc "The message a timer `func` arms at `id` for its own process sends, where it has a tag."
  relation armed_for_itself(id: instr_id, func: func_id, message: message), private: true

  rule armed_for_itself(id, f, {:atom, name}) do
    timer_arm(id: id, func: f, target: "self", message: {:literal, _})
    timer_tag(id, name, 0)
  end

  rule armed_for_itself(id, f, {:literal, lit}) do
    timer_arm(id: id, func: f, target: "self", message: {:literal, lit})
    timer_tag(id: id, arity: size)
    size > 0
  end

  rule armed_for_itself(id, f, {:tagged, tag}) do
    timer_arm(id: id, func: f, target: "self", message: {:dynamic})
    timer_tag(id: id, tag: tag)
  end

  # A self-directed start_timer sends `{:timeout, ref, msg}`, which an atom :timeout
  # handler does not match. Exclude timers whose messages are consumed by a local wait
  # and cancellation/flush protocol.
  rule info_message(
         server: {:mod, m},
         func: f,
         site: id,
         message: {:tagged, ":timeout"},
         source: "timer"
       ) do
    start_timer_arm(id, f, "self")
    runs_in_server(m, f)
    not receive_reach.reaches(f)
  end

  # A monitor its own function waits on, in a receive or behind a
  # demonitor with :flush, is consumed where it is taken.
  instance receive_reach = BackwardSet

  rule receive_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule receive_reach.seed(f), do: receive_pattern(func: f)

  rule info_message(
         server: {:mod, m},
         func: f,
         site: id,
         message: {:tagged, ":DOWN"},
         source: "monitor"
       ) do
    monitor_call(id: id, func: f)
    monitor_type(id, t)
    sends_down(t)
    runs_in_server(m, f)
    not receive_reach.reaches(f)
    not flush.reaches(f)
    not retagged(id)
  end

  # A monitor taken with `tag: t` sends `{t, ref, type, object, reason}`, which a :DOWN
  # clause does not take and a clause for `t` does.
  rule info_message(
         server: {:mod, m},
         func: f,
         site: id,
         message: {:tagged, tag},
         source: "monitor"
       ) do
    monitor_call(id: id, func: f)
    monitor_option(id: id, option: "tag", value: tag)
    monitor_type(id, t)
    sends_down(t)
    runs_in_server(m, f)
    not receive_reach.reaches(f)
    not flush.reaches(f)
  end

  @doc """
  The monitor's end does not arrive as a `:DOWN`, or may not: it was taken with a
  `tag`, or with options that are unknown (`monitor_option`).
  """
  relation retagged(id: instr_id), private: true

  rule retagged(id), do: monitor_option(id: id, option: "tag")
  rule retagged(id), do: monitor_option(id: id, option: "unknown")

  @doc """
  Process and port monitors send DOWN. Treat unknown monitor types as potentially
  either; :time_offset monitors instead send CHANGE.
  """
  relation sends_down(type: symbol), private: true

  facts sends_down: [{"process"}, {"port"}, {"dynamic"}]

  @doc """
  The :DOWN the runtime sends for the monitor at `id`, and the monitor's
  type: a monitor's own, or, for an async_nolink task, a process's.
  """
  relation down_type_at(id: instr_id, type: symbol), private: true

  rule down_type_at(id, t) do
    info_message(site: id, message: {:tagged, ":DOWN"}, source: "monitor")
    monitor_type(id, t)
  end

  rule down_type_at(id, "process") do
    info_message(site: id, message: {:tagged, ":DOWN"}, source: "task")
  end

  @doc """
  The handler accepts every reason for this monitor's :DOWN, for its type or any type.
  Reference, object, and state restrictions are allowed; reason restrictions leave
  messages unhandled. Unknown monitor types are treated as process monitors.
  """
  relation down_taken(handler: func_id, id: instr_id), private: true

  rule down_taken(h, id) do
    down_type_at(id, t)
    callback_takes_down(h, "handle_info", t)
  end

  rule down_taken(h, id) do
    down_type_at(id: id)
    callback_takes_down(h, "handle_info", "any")
  end

  rule down_taken(h, id) do
    down_type_at(id, "dynamic")
    callback_takes_down(h, "handle_info", "process")
  end

  # async_nolink messages
  #
  # An uncollected Task.Supervisor.async_nolink produces `{ref, result}` and then :DOWN,
  # or only :DOWN on failure. Tasks the program collects are excluded. Library-generated
  # starts belong to that library's protocol; handwritten starts remain checked even with
  # a library-generated handler.
  rule info_message(server: {:mod, m}, func: f, site: id, message: {:pinned}, source: "task") do
    mailbox_writer(id, f, "task_nolink")
    runs_in_server(m, f)
    not library_written(f)
    not nolink_settled(id)
  end

  rule info_message(
         server: {:mod, m},
         func: f,
         site: id,
         message: {:tagged, ":DOWN"},
         source: "task"
       ) do
    mailbox_writer(id, f, "task_nolink")
    runs_in_server(m, f)
    not library_written(f)
    not nolink_settled(id)
  end

  @doc """
  The program collects the task the async_nolink at `id` starts — wherever the
  await, yield, shutdown or ignore is, so long as it is handed this task — or its
  handle goes where value flow cannot follow (`Argus.Rules.Clientlib.TaskHandles`): its reply
  and :DOWN are not known to reach handle_info/2.
  """
  relation nolink_settled(id: instr_id), private: true

  rule nolink_settled(id) do
    process_start(id: id, process: p)
    task_handled(process: p)
  end

  rule nolink_settled(id) do
    process_start(id: id, process: p)
    task_escapes(p)
  end

  # Messages arriving after timed receives
  #
  # A spawned reply or subscription event may arrive after the receive times out, or fail
  # its selective pattern and remain queued. Check the receive's message shape against
  # the server handler. Exclude after-0 polls and gen calls using deactivated aliases.
  # Report crashes only; a catch-all may intentionally discard late replies.
  instance subscribe_reach = BackwardSet

  rule subscribe_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule subscribe_reach.seed(f), do: mailbox_writer(func: f, kind: "pubsub")

  relation late_wait(receive: instr_id, func: func_id, message: message), private: true

  rule late_wait(r, g, {:pinned}) do
    receive_start(id: r, caller: g, blocking: 0)
    receive_shape(r, g, {:pinned})
    spawn_call(caller: g)
  end

  rule late_wait(r, g, shape) do
    receive_start(id: r, caller: g, blocking: 0)
    receive_shape(r, g, shape)
    shape != {:any}
    subscribe_reach.reaches(g)
  end

  rule info_message(server: {:mod, m}, func: g, site: r, message: msg, source: "late") do
    late_wait(r, g, msg)
    runs_in_server(m, g)
  end

  # Partially handled trapped exits
  #
  # A server trapping exits receives :EXIT from links, linked starts, and ports created
  # on its stack. A handler must accept every reason or a compatible open tuple shape.
  # This rule checks handlers accepting some exits; Argus.Rules.Analyses.Shutdown reports handlers
  # with no :EXIT clause. Link sites come from Argus.Rules.Clientlib.Receive.

  rule info_message(
         server: {:mod, m},
         func: f,
         site: id,
         message: {:tagged, ":EXIT"},
         source: "exit"
       ) do
    link_site(id, f)
    runs_in_server(m, f)
    server_traps(m)
  end

  @doc """
  Node and port messages

  Literal true node-monitoring calls produce nodeup/nodedown events; false and computed
  flags do not establish a source. Open ports deliver `{port, {:data, data}}`. Exclude
  functions transferring the port or receiving its output locally.
  """
  relation node_events(id: instr_id, func: func_id, message: message), private: true

  rule node_events(id, f, {:tagged, ":nodeup"}) do
    remote_call(id: id, caller: f, mod: ":net_kernel", func: "monitor_nodes")

    call_arg(
      caller: f,
      callee: {:mfa, ":net_kernel", "monitor_nodes", 1},
      arg_pos: 0,
      value: "true"
    ) or
      call_arg(
        caller: f,
        callee: {:mfa, ":net_kernel", "monitor_nodes", 2},
        arg_pos: 0,
        value: "true"
      )
  end

  rule node_events(id, f, {:tagged, ":nodedown"}) do
    remote_call(id: id, caller: f, mod: ":net_kernel", func: "monitor_nodes")

    call_arg(
      caller: f,
      callee: {:mfa, ":net_kernel", "monitor_nodes", 1},
      arg_pos: 0,
      value: "true"
    ) or
      call_arg(
        caller: f,
        callee: {:mfa, ":net_kernel", "monitor_nodes", 2},
        arg_pos: 0,
        value: "true"
      )
  end

  rule node_events(id, f, {:tagged, ":nodedown"}) do
    remote_call(id: id, caller: f, mod: ":erlang", func: "monitor_node")

    call_arg(caller: f, callee: {:mfa, ":erlang", "monitor_node", 2}, arg_pos: 1, value: "true") or
      call_arg(caller: f, callee: {:mfa, ":erlang", "monitor_node", 3}, arg_pos: 1, value: "true")
  end

  rule node_events(id, f, {:tagged, ":nodedown"}) do
    remote_call(id: id, caller: f, mod: "Node", func: "monitor")

    call_arg(caller: f, callee: {:mfa, "Node", "monitor", 2}, arg_pos: 1, value: "true") or
      call_arg(caller: f, callee: {:mfa, "Node", "monitor", 3}, arg_pos: 1, value: "true")
  end

  rule info_message(server: {:mod, m}, func: f, site: id, message: msg, source: "node") do
    node_events(id, f, msg)
    runs_in_server(m, f)
  end

  # `Port.open/2` compiles to `:erlang.open_port/2`, and `Port.connect/2`,
  # called or captured, to `:erlang.port_connect/2`.
  relation port_opened(id: instr_id, func: func_id), inline: true, private: true

  rule port_opened(id, f) do
    remote_call(id: id, caller: f, mod: ":erlang", func: "open_port", arity: 2)
  end

  @doc """
  `func`, a function it calls in its process, or the function a closure of it is
  written in hands a port to another process.
  """
  relation hands_port_off(func: func_id), private: true

  rule hands_port_off(f), do: port_handoff.reaches(f)

  rule hands_port_off(f) do
    enclosing_function(f, owner)
    port_handoff.reaches(owner)
  end

  instance port_handoff = BackwardSet, edge: own_stack_edge

  rule port_handoff.seed(f) do
    remote_call(caller: f, mod: ":erlang", func: "port_connect", arity: 2)
  end

  rule port_handoff.seed(f),
    do: fun_handed(caller: f, callee: {:mfa, ":erlang", "port_connect", 2})

  rule info_message(
         server: {:mod, m},
         func: f,
         site: id,
         message: {:port_data},
         source: "port"
       ) do
    port_opened(id, f)
    runs_in_server(m, f)
    not hands_port_off(f)
    not receive_reach.reaches(f)
  end

  @doc """
  Active-socket close messages

  Active TCP and TLS sockets send tcp_closed and ssl_closed to their controlling
  process. Check literal active modes at connect/setopts sites, including options
  forwarded through wrappers. TLS setopts identifies TLS; inet or dynamic transport
  calls use the socket kinds connected by the process.
  Unknown options do not prove an active socket. Exclude ownership transfers and
  accepted sockets, which inherit listener options. A missing clause crashes; a logging
  catch-all can leave stale socket state.
  A function that connects, or sets options on, a socket of a known kind.
  """
  relation socket_opened(func: func_id, transport: symbol), private: true

  rule socket_opened(f, t) do
    socket_active(func: f, transport: t)
    (t = "tcp") or (t = "ssl")
  end

  @doc """
  `func`, a function it calls in its process (a helper), or the function a closure of
  it is written in hands a socket to another process.
  """
  relation hands_socket_off(func: func_id), private: true

  rule hands_socket_off(f), do: socket_handoff.reaches(f)

  rule hands_socket_off(f) do
    enclosing_function(f, owner)
    socket_handoff.reaches(owner)
  end

  instance socket_handoff = BackwardSet, edge: own_stack_edge

  rule socket_handoff.seed(f) do
    remote_call(caller: f, mod: ":gen_tcp", func: "controlling_process", arity: 2)
  end

  rule socket_handoff.seed(f) do
    remote_call(caller: f, mod: ":ssl", func: "controlling_process", arity: 2)
  end

  # Captured and handed to a call that runs it (`Enum.zip_with(sockets, pids, &...)`).
  rule socket_handoff.seed(f),
    do: fun_handed(caller: f, callee: {:mfa, ":gen_tcp", "controlling_process", 2})

  rule socket_handoff.seed(f),
    do: fun_handed(caller: f, callee: {:mfa, ":ssl", "controlling_process", 2})

  @doc "The kinds of socket a server's process connects."
  relation server_holds(server: module_name, transport: symbol), private: true

  rule server_holds(m, t) do
    socket_opened(f, t)
    runs_in_server(m, f)
  end

  relation socket_close(transport: symbol, message: message), private: true

  facts socket_close: [{"tcp", {:tagged, ":tcp_closed"}}, {"ssl", {:tagged, ":ssl_closed"}}]

  relation activation_close(func: func_id, site: instr_id, server: module_name, message: message),
    private: true

  rule activation_close(func: f, site: id, server: m, message: msg) do
    socket_activation(f, id, t)
    socket_close(t, msg)
    runs_in_server(m, f)
  end

  rule activation_close(func: f, site: id, server: m, message: msg) do
    socket_activation(f, id, "inet")
    runs_in_server(m, f)
    server_holds(m, "tcp")
    socket_close("tcp", msg)
  end

  rule activation_close(func: f, site: id, server: m, message: msg) do
    socket_activation(f, id, "any")
    runs_in_server(m, f)
    server_holds(m, t)
    socket_close(t, msg)
  end

  rule info_message(server: {:mod, m}, func: f, site: id, message: msg, source: "socket") do
    activation_close(func: f, site: id, server: m, message: msg)
    not hands_socket_off(f)
  end

  @doc """
  The tag a clause tells the message apart by: the atom itself, or a tagged tuple's
  first element. A timer's literal tuple is spelled whole, so its tag is the timer's
  (timer_tag).
  """
  relation tag_of(message: message, tag: symbol), private: true

  rule tag_of({:atom, tag}, tag), do: info_message(message: {:atom, tag})
  rule tag_of({:tagged, tag}, tag), do: info_message(message: {:tagged, tag})

  rule tag_of(msg, tag) do
    info_message(site: id, message: msg, source: "timer")
    msg = {:literal, _}
    timer_tag(id: id, tag: tag)
  end

  @doc """
  The message is a tuple, whatever is known of it: a clause that takes any tuple
  takes it.
  """
  relation tuple_sent(message: message), private: true

  rule tuple_sent(msg) do
    info_message(message: msg)

    (msg = {:tagged, _}) or (msg = {:literal, _}) or (msg = {:pinned}) or (msg = {:port_data}) or
      (msg = {:any_tuple})
  end

  @doc """
  A receive in the server's own code with a clause that could take the
  message: a clause for the message's own atom; one that takes any
  term; one for a tuple with the message's tag; or one for a tuple of
  no known first element, where the message is a tuple.

  A clause for another tag (`{:ack, ^ref}`) or for a tuple headed by a
  value held at run time (`{^ref, reply}`) takes no other message, so
  one hand-written wait for a reply does not answer for every message
  the server is sent.
  """
  relation server_receives(mod: module_name, message: message), private: true

  rule server_receives(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    server_side(m, g)
    receive_pattern(func: g, message: name)
    msg = {:atom, name}
  end

  rule server_receives(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    server_side(m, g)
    receive_shape(func: g, shape: {:any})
  end

  rule server_receives(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    server_side(m, g)
    receive_shape(func: g, shape: {:any_tuple})
    tuple_sent(msg)
  end

  # A clause's shape is the value a message of that shape has where it
  # was built.
  rule server_receives(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    server_side(m, g)
    receive_shape(func: g, shape: msg)
  end

  # A timer's literal tuple is spelled whole (`{:tag, 1}`): by its tag.
  rule server_receives(m, msg) do
    info_message(server: {:mod, m}, site: id, message: msg, source: "timer")
    timer_tag(id: id, tag: tag)
    server_side(m, g)
    receive_shape(func: g, shape: {:tagged, tag})
  end

  @doc "Where the message goes instead of a clause of its own."
  relation info_fallback(
             mod: module_name,
             message: message,
             handler: func_id,
             fallback: fallback
           ),
           private: true

  rule info_fallback(mod: m, message: msg, handler: h, fallback: "crash") do
    info_message(server: {:mod, m}, message: msg)
    partial_handle_info(m, h)
  end

  # A dropping catch-all is handwritten or wholly generated. First-clause macro metadata
  # alone cannot classify a mixed handler as generated.
  rule info_fallback(mod: m, message: msg, handler: h, fallback: "catch_all") do
    info_message(server: {:mod, m}, message: msg)
    callback_function(m, "handle_info", h)
    callback_drops(h, "handle_info")
    not macro_written(h)
  end

  rule info_fallback(mod: m, message: msg, handler: h, fallback: "default") do
    info_message(server: {:mod, m}, message: msg)
    callback_function(m, "handle_info", h)
    callback_drops(h, "handle_info")
    macro_written(h)
  end

  @doc """
  A clause may accept the message by comparing its tag or matching a compatible shape
  without a tag restriction.
  """
  relation info_taken(handler: func_id, message: message), private: true

  rule info_taken(h, msg) do
    info_fallback(message: msg, handler: h)
    tag_of(msg, tag)
    callback_tag(h, "handle_info", tag)
  end

  # A timer message matches a clause head directly. Literal tuple comparisons count even
  # when callback_tag records no atom comparison.
  rule info_taken(h, msg) do
    info_fallback(message: msg, handler: h)
    info_message(site: id, message: msg, source: "timer")
    timer_tag(id, tag, ar)
    callback_tag_shape(func: h, callback: "handle_info", tag: tag, arity: {:arity, ar})
  end

  rule info_taken(h, msg) do
    info_fallback(message: msg, handler: h)
    callback_open(func: h, callback: "handle_info", shape: "any")
  end

  # A port's output is told apart by the `{:data, data}` inside it: a clause
  # that compares :data anywhere may take it (`{^port, {:data, line}}`).
  rule info_taken(h, {:port_data}) do
    info_fallback(message: {:port_data}, handler: h)
    callback_tag(h, "handle_info", ":data")
  end

  rule info_taken(h, msg) do
    info_fallback(message: msg, handler: h)
    tuple_sent(msg)
    callback_open(func: h, callback: "handle_info", shape: "tuple")
  end

  @doc """
  Match monitor and task DOWN messages by a handler accepting every reason ("reason");
  match other messages by tag or shape ("tag").
  """
  relation taken_by(id: instr_id, message: message, how: symbol), private: true

  rule taken_by(id, msg, "reason") do
    down_type_at(id: id)
    info_message(site: id, message: msg)
    msg = {:tagged, ":DOWN"}
  end

  rule taken_by(id, {:tagged, ":EXIT"}, "exit") do
    info_message(site: id, message: {:tagged, ":EXIT"}, source: "exit")
  end

  rule taken_by(id, msg, "tag") do
    info_message(site: id, message: msg, source: source)

    (source = "send") or (source = "timer") or (source = "socket") or (source = "node") or
      (source = "port") or (source = "late")
  end

  rule taken_by(id, {:pinned}, "tag") do
    info_message(site: id, message: {:pinned}, source: "task")
  end

  # A monitor's end under a tag of its own is taken by a clause for that tag. Whether
  # the clause takes every reason is asked of a :DOWN clause only.
  rule taken_by(id, msg, "tag") do
    info_message(site: id, message: msg, source: "monitor")
    monitor_option(id: id, option: "tag")
  end

  @doc """
  The handler accepts the source's message: all-reason :DOWN handling or open tuples,
  matching tags/shapes for program messages, or reference-headed task replies.
  """
  relation taken_at(handler: func_id, id: instr_id, message: message), private: true

  rule taken_at(h, id, msg) do
    taken_by(id, msg, "reason")
    info_message(server: {:mod, m}, site: id, message: msg)
    info_fallback(mod: m, message: msg, handler: h)
    down_taken(h, id)
  end

  # An open clause takes a :DOWN only if it can hold five elements: a
  # task's `{ref, result} when is_reference(ref)` takes no :DOWN.
  rule taken_at(h, id, msg) do
    taken_by(id, msg, "reason")
    info_message(server: {:mod, m}, site: id, message: msg)
    info_fallback(mod: m, message: msg, handler: h)

    callback_open(func: h, callback: "handle_info", shape: "any") or
      callback_open(func: h, callback: "handle_info", shape: "tuple", arity: {:any_arity}) or
      callback_open(func: h, callback: "handle_info", shape: "tuple", arity: {:arity, 5})
  end

  rule taken_at(h, id, msg) do
    taken_by(id, msg, "tag")
    info_message(server: {:mod, m}, site: id, message: msg)
    info_fallback(mod: m, message: msg, handler: h)
    info_taken(h, msg)
  end

  # A trapped exit, by a clause for every reason of it, or an open clause
  # that can hold three elements.
  rule taken_at(h, id, msg) do
    taken_by(id, msg, "exit")
    info_message(server: {:mod, m}, site: id, message: msg)
    info_fallback(mod: m, message: msg, handler: h)

    callback_takes_exit(h, "handle_info") or
      callback_open(func: h, callback: "handle_info", shape: "any") or
      callback_open(func: h, callback: "handle_info", shape: "tuple", arity: {:any_arity}) or
      callback_open(func: h, callback: "handle_info", shape: "tuple", arity: {:arity, 3})
  end

  rule taken_at(h, id, {:pinned}) do
    taken_by(id, {:pinned}, "tag")
    info_message(server: {:mod, m}, site: id, message: {:pinned})
    info_fallback(mod: m, message: {:pinned}, handler: h)
    callback_ref_head(h, "handle_info")
  end

  @doc """
  Check crashes for ordinary sources; late replies and trapped exits have dedicated
  rules. Dropping/default handlers are checked only for sends, timers, monitors, and
  socket closes.
  """
  relation fallback_judged(source: symbol, fallback: fallback), private: true

  facts fallback_judged: [
          {"send", "crash"},
          {"timer", "crash"},
          {"monitor", "crash"},
          {"task", "crash"},
          {"node", "crash"},
          {"port", "crash"},
          {"socket", "crash"}
        ]

  facts fallback_judged: [
          {"send", "catch_all"},
          {"timer", "catch_all"},
          {"monitor", "catch_all"},
          {"socket", "catch_all"}
        ]

  facts fallback_judged: [
          {"send", "default"},
          {"timer", "default"},
          {"monitor", "default"},
          {"socket", "default"}
        ]

  @doc """
  The handler recognizes a timer tag only at incompatible shapes or arities. Exclude
  body-only tag comparisons and compatible shape-only clauses.
  """
  relation timer_refused(handler: func_id, id: instr_id), private: true

  rule timer_refused(h, id) do
    timer_tag(id, tag, ar)
    callback_tag_shape(func: h, callback: "handle_info", tag: tag)
    not callback_tag_shape(func: h, callback: "handle_info", tag: tag, arity: {:arity, ar})
    not callback_tag_shape(func: h, callback: "handle_info", tag: tag, arity: {:any_arity})
    not callback_open(func: h, callback: "handle_info")
  end

  @doc """
  Messages sent to gen_statem

  Check :info messages only when no callback accepts their tag or shape and no
  info/event catch-all covers them. A handler in any state suppresses the finding
  because sends may be state-specific. Dropping catch-alls are not classified for state
  machines.
  """
  relation statem_takes(mod: module_name, message: message), private: true

  rule statem_takes(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    tag_of(msg, tag)
    statem_info_tag(mod: m, tag: tag)
  end

  rule statem_takes(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    statem_info_open(mod: m, shape: "any")
  end

  rule statem_takes(m, {:port_data}) do
    info_message(server: {:mod, m}, message: {:port_data}, source: "port")
    statem_info_tag(mod: m, tag: ":data")
  end

  rule statem_takes(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    tuple_sent(msg)
    statem_info_open(mod: m, shape: "tuple")
  end

  @doc """
  A callback of the machine's that crashes on an :info it has no clause
  for: a state function, or handle_event/4.
  """
  relation statem_info_partial(mod: module_name, func: func_id), private: true

  rule statem_info_partial(m, h) do
    statem_process(m)
    statem_event_clause(mod: m, func: h)
    not statem_info_catchall(m, h)
    not statem_event_catchall(m, h)
  end
end
