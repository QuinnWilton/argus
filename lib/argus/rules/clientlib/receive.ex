defmodule Argus.Rules.Clientlib.Receive do
  @moduledoc """
  Receive-shape helpers. receive_start.blocking distinguishes receives without an after
  clause, which may wait forever for a message. Keep that encoding here so callers can
  query the relevant shape. Requires imports.dl.
  """

  use Herbrand.Rules

  relation receives(func: func_id)

  rule receives(func), do: receive_start(caller: func)

  @doc "No `after`: waits until the message arrives."
  relation blocking_receive(func: func_id), library: true

  rule blocking_receive(func), do: receive_start(caller: func, blocking: 1)

  @doc "With an `after`: can end without the message."
  relation timed_receive(func: func_id), library: true

  rule timed_receive(func), do: receive_start(caller: func, blocking: 0)

  @doc """
  Execution whose receives are not visible: function-value calls, apply, gen behaviour
  enter_loop calls, and MFA-based hibernation.
  """
  relation hides_receives(func: func_id)

  rule hides_receives(g), do: dynamic_call(caller: g)
  rule hides_receives(g), do: dispatch_call(caller: g)

  rule hides_receives(g) do
    remote_call(caller: g, mod: m, func: "enter_loop")
    (m = ":gen_server") or (m = ":gen_statem") or (m = ":gen_event")
  end

  rule hides_receives(g) do
    remote_call(caller: g, mod: m, func: "hibernate")
    (m = ":erlang") or (m = ":proc_lib")
  end

  @doc """
  A receive in the module has a clause for this literal message, or
  one that matches anything ("any").
  """
  relation receives_message(mod: symbol, message: symbol), library: true

  rule receives_message(mod, message) do
    receive_pattern(func: f, message: message)
    function_def(func: f, mod: mod)
  end

  @doc """
  Receives bounded by a peer's lifetime

  `down_bounded` accepts every reason from a locally created monitor or pinned monitor
  reference. Exclude possible preceding demonitor operations; incoming references are
  assumed to have active monitors.
  `exit_pinned` accepts every reason from a pinned linked process or port. Consumers
  must establish that the waiting process traps exits.
  These waits have no time bound: a live silent peer can hold them indefinitely.
  `monitor_released` separately checks collection on every return path.
  """
  relation down_bounded(receive: instr_id)

  rule down_bounded(id), do: receive_down(id: id)
  rule down_bounded(id), do: receive_signal(id: id, signal: "down")

  relation exit_pinned(receive: instr_id, func: func_id)

  rule exit_pinned(id, f) do
    receive_signal(id, f, "exit")
    links_in(f)
  end

  @doc """
  A call linking the current process to another process or port: link, spawn_link,
  start_link or port creation.
  """
  relation link_site(site: instr_id, func: func_id), inline: true

  rule link_site(id, f), do: spawn_call(id: id, caller: f, variant: "spawn_link")

  rule link_site(id, f) do
    remote_call(id: id, caller: f, mod: ":erlang", func: "link", arity: 1)
  end

  rule link_site(id, f) do
    remote_call(id: id, caller: f, mod: "Process", func: "link", arity: 1)
  end

  rule link_site(id, f) do
    remote_call(id: id, caller: f, mod: ":erlang", func: "open_port", arity: 2)
  end

  rule link_site(id, f), do: remote_call(id: id, caller: f, mod: "Port", func: "open", arity: 2)
  rule link_site(id, f), do: call_site(id: id, caller: f, callee_func: "start_link")

  @doc "The function makes a link its receive can be told of (link_site)."
  relation links_in(func: func_id)

  rule links_in(f), do: link_site(func: f)

  @doc """
  A monitor released on every returning path by a matching :DOWN clause, demonitor, or
  recognized same-module collection helper. Other receive clauses and timeout arms do
  not qualify. Flush is not required to release the monitor. Unlike `down_bounded`,
  this proves release on every exit, not eventual completion of one wait.
  """
  relation monitor_released(monitor: instr_id)

  rule monitor_released(m) do
    monitor_call(id: m, func: f)
    monitor_released_after(f, m)
  end
end
