defmodule Argus.Rules.Clientlib.Runs do
  @moduledoc """
  Classify code by execution frequency within a process incarnation. Used for
  restart-state loss, repeated monitors, timers, and subscriptions. See
  docs/design/analysis-model.md#startup-and-repeated-execution.
  A clause is once-only when all its message producers are startup or other once-only
  code. Unknown, external, cyclic, or repeated producers make it repeatable. Once means
  bounded by startup work, possibly once per startup item or monitor.
  `once_code` is work that may run during a supervised child's startup, including its
  continuation chain and gated sites. `once_step` gives the phase's direct call
  anchors. `once_clause`, `once_clause_site`, and `gated_once_site` prove restricted
  repetition; `once_site` combines the site forms.
  `again_root` identifies repeatable callbacks, state handlers, receive loops, and
  external APIs. `again_code` follows their same-process calls and repeatable clause
  sites. Shared helpers can be both once and again code.
  External callers and cross-process one-time messages may be classified as repeatable.
  Requires `Argus.Rules.Clientlib.Imports` and `Argus.Rules.Clientlib.Otp`.
  """

  use Herbrand.Rules

  # What a clause runs for: a cast, an info message, a continue, an async result, or the
  # process's own internal step.
  type run_kind :: one_of("async", "cast", "continue", "info", "internal")

  # What makes a message: a clause function's own code, the start of the
  # process, or code that may run any number of times.
  type step_from :: from(func: func_id) | again() | start()

  @doc """
  Clause-aware callbacks: info and cast by message tag, continue by continuation tag,
  LiveView async by task name, and gen_statem internal events by combined type/content.
  Other statem event types are external inputs.
  """
  relation clause_callback(mod: module_name, func: func_id, kind: run_kind)

  rule clause_callback(m, h, "info") do
    otp_callback(func: h, mod: m, callback: "handle_info")
    callback_function(m, "handle_info", h)
  end

  rule clause_callback(m, h, "cast") do
    otp_callback(func: h, mod: m, callback: "handle_cast")
    callback_function(m, "handle_cast", h)
  end

  rule clause_callback(m, h, "continue") do
    otp_callback(func: h, mod: m, callback: "handle_continue")
    callback_function(m, "handle_continue", h)
  end

  rule clause_callback(m, h, "async") do
    otp_callback(func: h, mod: m, callback: "handle_async")
    callback_function(m, "handle_async", h)
  end

  rule clause_callback(m, h, "internal"), do: statem_event_clause(mod: m, func: h)

  @doc """
  clause_fn identifies message-dispatch functions for mod: its callback or a helper
  receiving the whole message through hands_on.
  """
  relation clause_fn(mod: module_name, func: func_id, kind: run_kind), private: true

  rule clause_fn(m, h, k), do: clause_callback(m, h, k)
  rule clause_fn(m, g, k), do: hands_on(mod: m, callee: g, kind: k)

  @doc """
  hands_on forwards the whole message as the first argument to a same-name, same-arity
  callback, including defdelegate wrappers.
  """
  relation hands_on(
             mod: module_name,
             func: func_id,
             callee: func_id,
             site: instr_id,
             kind: run_kind
           )

  rule hands_on(mod: m, func: h, callee: g, site: c, kind: k) do
    clause_fn(m, h, k)
    k != "internal"
    call_instr(h, g, c)
    not runs_elsewhere(h, g)
    call_arg_forward(caller: h, callee: g, arg_pos: 0, forward_pos: 0)
    function_def(func: h, name: n, arity: a)
    function_def(func: g, name: n, arity: a)
  end

  # A gen_statem's event is its first two arguments: both handed on.
  rule hands_on(mod: m, func: h, callee: g, site: c, kind: "internal") do
    clause_fn(m, h, "internal")
    call_instr(h, g, c)
    not runs_elsewhere(h, g)
    call_arg_forward(caller: h, callee: g, arg_pos: 0, forward_pos: 0)
    call_arg_forward(caller: h, callee: g, arg_pos: 1, forward_pos: 1)
    function_def(func: h, name: n, arity: a)
    function_def(func: g, name: n, arity: a)
  end

  @doc """
  A tagged clause in mod's process, identified by an attributed call, return or
  inserted event.
  """
  relation clause_node(mod: module_name, func: func_id, kind: run_kind, tag: symbol),
    private: true

  rule clause_node(mod: m, func: h, kind: k, tag: t) do
    clause_fn(m, h, k)
    k != "internal"
    message_site_clause(func: h, tag: t)
  end

  # A gen_statem's clause for :internal events: of one content
  # (`:internal :connect`, clause_event), or of any (`:internal`).
  rule clause_node(mod: m, func: h, kind: "internal", tag: ":internal") do
    clause_fn(m, h, "internal")
    message_site_clause(func: h, tag: ":internal")
  end

  rule clause_node(mod: m, func: h, kind: "internal", tag: t) do
    clause_fn(m, h, "internal")
    message_site_clause(func: h, tag: t)
    clause_event(func: h, tag: t, type: ":internal")
  end

  relation node_tag(kind: run_kind, tag: symbol), private: true, inline: true

  rule node_tag(k, t), do: clause_node(kind: k, tag: t)

  @doc """
  The clause an instruction of a clause function is in: a call's
  (clause_call), a return's (continue_return, timeout_return), an
  inserted event's (statem_insert).
  """
  relation message_site_clause(site: instr_id, func: func_id, tag: symbol), private: true

  rule message_site_clause(s, h, t), do: clause_call(s, h, t)

  rule message_site_clause(s, h, t), do: continue_return(id: s, func: h, clause: {:tag, t})
  rule message_site_clause(s, h, t), do: idle_timeout_return(s, h, {:tag, t})
  rule message_site_clause(s, h, t), do: statem_insert(id: s, func: h, clause: {:tag, t})

  @doc """
  self_message(site, func, kind, tag) identifies a message sent to func's own process;
  `any()` means any tag. Attribute each producer to the start callbacks, clauses and roots
  that reach it on the same stack.
  """
  relation self_message(site: symbol, func: func_id, kind: run_kind, tag: clause_tag)

  # A send to self(): the atom, or the tuple tagged by it.
  rule self_message(site: id, func: f, kind: "info", tag: {:tag, t}) do
    process_send_var(id: id, func: f, message: msg, source: {:self})
    sent_tag(msg, t)
    node_tag("info", t)
  end

  rule self_message(site: id, func: f, kind: "info", tag: {:any}) do
    process_send_var(id: id, func: f, message: {:dynamic}, source: {:self})
  end

  @doc "The tag a sent message is told apart by: the atom, or a tagged tuple's first element."
  relation sent_tag(message: message, tag: symbol), private: true

  rule sent_tag({:atom, t}, t), do: process_send_var(message: {:atom, t})
  rule sent_tag({:tagged, t}, t), do: process_send_var(message: {:tagged, t})

  # A one-shot timer armed for the process (an interval is below).
  rule self_message(site: id, func: f, kind: "info", tag: {:tag, t}) do
    timer_arm(id: id, func: f, target: "self")
    not interval_arm(id)
    timer_tag(id: id, tag: t)
  end

  rule self_message(site: id, func: f, kind: "info", tag: {:any}) do
    timer_arm(id: id, func: f, target: "self", message: m)
    not interval_arm(id)
    m != {:param, _}
    not timer_tag(id: id)
  end

  rule self_message(site: id, func: f, kind: "info", tag: {:tag, ":timeout"}) do
    start_timer_arm(id, f, "self")
  end

  @doc """
  Resolve a timer's message parameter at its callers, using literal atoms or tuples
  with literal tags. Propagate through callers that forward their own parameters.
  """
  relation self_arms_param(func: func_id, pos: number), private: true

  rule self_arms_param(f, k), do: timer_arm(func: f, target: "self", message: {:param, k})

  rule self_arms_param(f, j) do
    self_arms_param(g, k)
    call_arg_forward(caller: f, callee: g, arg_pos: k, forward_pos: j)
  end

  rule self_message(site: c, func: f, kind: "info", tag: {:tag, t}) do
    self_arms_param(g, k)
    call_instr(f, g, c)
    call_arg(caller: f, callee: g, arg_pos: k, value: t)
    t != "dynamic"
  end

  rule self_message(site: c, func: f, kind: "info", tag: {:tag, t}) do
    self_arms_param(g, k)
    call_instr(f, g, c)
    call_arg_tuple(caller: f, callee: g, arg_pos: k, index: 0, value: {:literal, t})
  end

  rule self_message(site: c, func: f, kind: "info", tag: {:any}) do
    self_arms_param(g, k)
    call_instr(f, g, c)
    call_arg(caller: f, callee: g, arg_pos: k, value: "dynamic")
    not call_arg_tuple(caller: f, callee: g, arg_pos: k, index: 0, value: {:literal, _})
  end

  rule self_message(site: c, func: f, kind: "info", tag: {:any}) do
    self_arms_param(g, k)
    call_instr(f, g, c)
    not call_arg(caller: f, callee: g, arg_pos: k)
    not call_arg_forward(caller: f, callee: g, arg_pos: k)
  end

  # A monitor's :DOWN, and that of a task the process starts and does not
  # await (Task.async unawaited, Task.Supervisor.async_nolink).
  rule self_message(site: id, func: f, kind: "info", tag: {:tag, ":DOWN"}) do
    monitor_call(id: id, func: f)
  end

  rule self_message(site: id, func: f, kind: "info", tag: {:tag, ":DOWN"}) do
    mailbox_writer(id, f, "task")
  end

  rule self_message(site: id, func: f, kind: "info", tag: {:tag, ":DOWN"}) do
    mailbox_writer(id, f, "task_nolink")
  end

  # Idle timeouts returned by callbacks, directly or through returned helper results. Do
  # not interpret arbitrary helper tuples as callback returns.
  rule self_message(site: id, func: f, kind: "info", tag: {:tag, ":timeout"}) do
    idle_timeout_return(site: id, func: f)
    callback_result(f)
  end

  @doc """
  A return that arms gen_server's idle timeout. timeout_return reads every
  {:ok, _, X} a function returns as {ok, State, Timeout}, its module unseen; a
  gen_statem's {ok, State, Data} and a gen_event handler's {ok, Reply, State}
  have the same shape, and neither behaviour has an idle timeout.
  """
  relation idle_timeout_return(site: instr_id, func: func_id, tag: clause_tag), private: true

  rule idle_timeout_return(s, h, t) do
    timeout_return(s, h, t)
    function_def(func: h, mod: m)
    not behaves_as(m, "GenStateMachine")
    not behaves_as(m, "GenEvent")
  end

  relation callback_result(func: func_id), private: true

  rule callback_result(f), do: otp_callback(func: f)

  rule callback_result(g) do
    callback_result(f)
    returns_call(f, g)
  end

  # A cast to self().
  rule self_message(site: id, func: f, kind: "cast", tag: {:tag, t}) do
    process_call_var(id: id, func: f, api_kind: "cast", source: {:self})
    call_tag(id: id, caller: f, kind: "cast", tag: t)
  end

  rule self_message(site: id, func: f, kind: "cast", tag: {:any}) do
    process_call_var(id: id, func: f, api_kind: "cast", source: {:self})
    not call_tag(id: id, caller: f, kind: "cast")
  end

  # A return that continues to handle_continue/2.
  rule self_message(site: id, func: f, kind: "continue", tag: t) do
    continue_return(id: id, func: f, tag: t)
  end

  # Inserted gen_statem events by type and content. Unknown types or contents may match
  # any compatible event clause.
  rule self_message(site: id, func: f, kind: "internal", tag: {:tag, t}) do
    statem_insert(id: id, func: f, type: {:tag, ":internal"}, content: {:tag, c})
    t = ":internal " <> c
  end

  rule self_message(site: id, func: f, kind: "internal", tag: {:tag, ":internal"}) do
    statem_insert(id: id, func: f, type: {:tag, ":internal"}, content: {:any})
  end

  rule self_message(site: id, func: f, kind: "internal", tag: {:tag, ":internal"}) do
    statem_insert(id: id, func: f, type: {:any})
  end

  @doc "The :internal events an insert spells the content of."
  relation internal_event(tag: symbol), private: true

  rule internal_event(":internal " <> c) do
    statem_insert(type: {:tag, ":internal"}, content: {:tag, c})
  end

  # LiveView start_async/3,4 delivers results to handle_async/3 for the task's name.
  # Facts omit the call site, so a start in a clause function is attributed to every
  # clause in that function.
  rule self_message(site: site, func: f, kind: "async", tag: {:tag, t}) do
    func_text(f, site)
    call_arg(caller: f, callee: g, arg_pos: 1, value: t)
    t != "dynamic"
    g = {:mfa, m, "start_async", a}
    matches?(m, "Phoenix.(LiveView|LiveComponent)(.Async)?")
    (a = 3) or (a = 4)
  end

  rule self_message(site: site, func: f, kind: "async", tag: {:any}) do
    func_text(f, site)
    call_arg(caller: f, callee: g, arg_pos: 1, value: "dynamic")
    g = {:mfa, m, "start_async", a}
    matches?(m, "Phoenix.(LiveView|LiveComponent)(.Async)?")
    (a = 3) or (a = 4)
  end

  # A same-module clause-function call dispatches its first argument as a message on the
  # caller's stack. Exclude whole-message forwarding already covered by hands_on.
  rule self_message(site: c, func: f, kind: k, tag: {:tag, t}) do
    clause_fn(func: h, kind: k)
    call_instr(f, h, c)
    not hands_on(func: f, callee: h, site: c)
    function_def(func: f, mod: fm)
    function_def(func: h, mod: fm)

    call_arg(caller: f, callee: h, arg_pos: 0, value: t) or
      call_arg_tuple(caller: f, callee: h, arg_pos: 0, index: 0, value: {:literal, t})

    t != "dynamic"
  end

  rule self_message(site: c, func: f, kind: k, tag: {:any}) do
    clause_fn(func: h, kind: k)
    call_instr(f, h, c)
    not hands_on(func: f, callee: h, site: c)
    function_def(func: f, mod: fm)
    function_def(func: h, mod: fm)
    not call_arg_tuple(caller: f, callee: h, arg_pos: 0, index: 0, value: {:literal, _})

    call_arg(caller: f, callee: h, arg_pos: 0, value: "dynamic") or
      not call_arg(caller: f, callee: h, arg_pos: 0)
  end

  @doc """
  outside_message(kind, tag) identifies possible messages from another process: sends,
  one-shot timers, casts to non-self targets, intervals and Phoenix.PubSub broadcasts.
  """
  relation outside_message(kind: run_kind, tag: symbol), private: true

  rule outside_message("info", t) do
    process_send_var(message: msg, source: src)
    src != {:self}
    sent_tag(msg, t)
    node_tag("info", t)
  end

  rule outside_message("info", t) do
    timer_arm(id: id, target: "other")
    timer_tag(id: id, tag: t)
  end

  rule outside_message("cast", t) do
    call_tag(id: id, caller: f, kind: "cast", tag: t)
    not process_call_var(id: id, func: f, api_kind: "cast", source: {:self})
  end

  @doc """
  Interval timers produce repeated messages wherever they are armed. An interval
  targeting self contributes repeated_message; one targeting another process
  contributes outside_message.
  """
  relation interval_arm(site: instr_id), private: true

  rule interval_arm(id) do
    timer_arm(id: id, func: f)
    arms_interval(f)
  end

  @doc """
  If a function calls :timer.send_interval/2,3, conservatively classify all its timer
  arms as repeated, including nearby one-shot timers.
  """
  relation arms_interval(func: func_id), private: true

  rule arms_interval(f) do
    call_arg(caller: f, callee: g)
    g = {:mfa, ":timer", "send_interval", a}
    (a = 2) or (a = 3)
  end

  relation repeated_message(site: instr_id, func: func_id, tag: clause_tag),
    private: true,
    prefer: [by: [:site]]

  rule repeated_message(id, f, {:tag, t}) do
    interval_arm(id)
    timer_arm(id: id, func: f, target: "self")
    timer_tag(id: id, tag: t)
  end

  rule repeated_message(id, f, {:any}), tier: 1 do
    interval_arm(id)
    timer_arm(id: id, func: f, target: "self")
  end

  @doc """
  Phoenix.PubSub delivers broadcast messages to subscribers through library code absent
  from the program's facts. Resolve literal messages and parameters forwarded through
  wrappers.
  """
  relation publishes_param(func: func_id, pos: number), private: true

  rule publishes_param(f, k) do
    call_arg_forward(caller: f, callee: g, forward_pos: k)
    g = {:mfa, "Phoenix.PubSub", n, a}
    matches?(n, "(local_|direct_)?broadcast(_from)?!?")
    a >= 3
    a <= 5
  end

  rule publishes_param(f, k) do
    publishes_param(g, gk)
    call_arg_forward(caller: f, callee: g, arg_pos: gk, forward_pos: k)
  end

  # A closure that publishes a variable it captured publishes its
  # maker's parameter: a broadcast made from a task the wrapper starts.
  rule publishes_param(f, k) do
    publishes_param(c, ck)
    closure_param_origin(closure: c, param: ck, holder: f, holder_param: k)
  end

  relation published(tag: symbol)

  rule published(t) do
    call_arg(callee: g, value: t) or
      call_arg_tuple(callee: g, index: 0, value: {:literal, t})

    g = {:mfa, "Phoenix.PubSub", n, a}
    matches?(n, "(local_|direct_)?broadcast(_from)?!?")
    a >= 3
    a <= 5
  end

  rule published(t) do
    publishes_param(f, k)

    call_arg(callee: f, arg_pos: k, value: t) or
      call_arg_tuple(callee: f, arg_pos: k, index: 0, value: {:literal, t})
  end

  rule outside_message("info", t) do
    published(t)
    node_tag("info", t)
  end

  @doc """
  A call of a clause function from another module, other than a
  hand-on: its clauses run in whatever process that caller runs in.
  """
  relation called_from_outside(func: func_id), private: true

  rule called_from_outside(h) do
    clause_fn(func: h)
    call_instr(f, h, c)
    not hands_on(func: f, callee: h, site: c)
    function_def(func: f, mod: fm)
    function_def(func: h, mod: hm)
    fm != hm
  end

  # ── Where each producer runs ─────────────────────────────────────────
  #
  # The functions that reach a producer on their own stack.
  instance message_reach = Backward[target: func_id], edge: own_stack_edge

  rule message_reach.seed(p, p), do: self_message(func: p)
  rule message_reach.seed(p, p), do: repeated_message(func: p)

  @doc """
  A message producer for mod, kind, and tag. `from` identifies a clause function, start
  phase, or repeatable root; `part` identifies its clause, with `any()` for unrestricted
  sites and for a start phase or a root, which is no clause's. A producer whose process is not known is in `produced_somewhere`.
  """
  relation produced(
             from: step_from,
             part: clause_tag,
             mod: module_name,
             kind: run_kind,
             tag: clause_tag
           )

  rule produced(from: {:from, h}, part: {:tag, t}, mod: m, kind: k, tag: tag) do
    clause_fn(mod: m, func: h)
    self_message(site: s, func: h, kind: k, tag: tag)
    message_site_clause(s, h, t)
  end

  rule produced(from: {:from, h}, part: {:any}, mod: m, kind: k, tag: tag) do
    clause_fn(mod: m, func: h)
    self_message(site: s, func: h, kind: k, tag: tag)
    not message_site_clause(site: s, func: h)
  end

  rule produced(from: {:from, h}, part: {:tag, t}, mod: m, kind: k, tag: tag) do
    clause_fn(mod: m, func: h)
    call_instr(h, g, c)
    not runs_elsewhere(h, g)
    not hands_on(mod: m, func: h, callee: g, site: c)
    clause_call(c, h, t)
    message_reach.reaches(g, p)
    self_message(func: p, kind: k, tag: tag)
  end

  rule produced(from: {:from, h}, part: {:any}, mod: m, kind: k, tag: tag) do
    clause_fn(mod: m, func: h)
    call_instr(h, g, c)
    not runs_elsewhere(h, g)
    not hands_on(mod: m, func: h, callee: g, site: c)
    not clause_call(id: c, func: h)
    message_reach.reaches(g, p)
    self_message(func: p, kind: k, tag: tag)
  end

  rule produced(from: {:from, h}, part: {:tag, t}, mod: m, kind: k, tag: tag) do
    clause_fn(mod: m, func: h)
    fun_handed(id: c, caller: h, callee: g)
    not runs_elsewhere(h, g)
    clause_call(c, h, t)
    message_reach.reaches(g, p)
    self_message(func: p, kind: k, tag: tag)
  end

  rule produced(from: {:from, h}, part: {:any}, mod: m, kind: k, tag: tag) do
    clause_fn(mod: m, func: h)
    call_edge(h, g)
    not runs_elsewhere(h, g)
    not call_instr(func: h, callee: g)
    message_reach.reaches(g, p)
    self_message(func: p, kind: k, tag: tag)
  end

  rule produced(from: {:start}, part: {:any}, mod: m, kind: k, tag: tag) do
    start_callback(m, s)
    message_reach.reaches(s, p)
    self_message(func: p, kind: k, tag: tag)
  end

  rule produced(from: {:again}, part: {:any}, mod: m, kind: k, tag: tag) do
    again_whole(r, m)
    message_reach.reaches(r, p)
    self_message(func: p, kind: k, tag: tag)
  end

  # An interval timer's message, in the process whose code arms it.
  rule produced(from: {:again}, part: {:any}, mod: m, kind: "info", tag: tag) do
    runs_in(m, p)
    repeated_message(func: p, tag: tag)
  end

  relation runs_in(mod: module_name, func: func_id), private: true

  rule runs_in(m, p) do
    start_callback(m, s)
    message_reach.reaches(s, p)
  end

  rule runs_in(m, p) do
    clause_fn(mod: m, func: h)
    message_reach.reaches(h, p)
  end

  rule runs_in(m, p) do
    again_whole(r, m)
    message_reach.reaches(r, p)
  end

  @doc """
  A producer no root the program knows reaches (a fun made to run
  elsewhere or later): its process is not known.
  """
  relation rooted(func: func_id)

  rule rooted(p) do
    start_callback(func: s)
    message_reach.reaches(s, p)
  end

  rule rooted(p) do
    clause_fn(func: h)
    message_reach.reaches(h, p)
  end

  rule rooted(p) do
    again_whole(func: r)
    message_reach.reaches(r, p)
  end

  rule rooted(p) do
    again_somewhere(r)
    message_reach.reaches(r, p)
  end

  @doc """
  A message produced again and again in a process whose module is not known: by
  a producer nothing roots, or under a repeatable root that runs in whatever
  process calls it. It has no module to be a row of `produced`.
  """
  relation produced_somewhere(kind: run_kind, tag: clause_tag), private: true

  rule produced_somewhere(k, tag) do
    self_message(func: p, kind: k, tag: tag)
    not rooted(p)
  end

  rule produced_somewhere(k, tag) do
    again_somewhere(r)
    message_reach.reaches(r, p)
    self_message(func: p, kind: k, tag: tag)
  end

  # An interval timer's message, armed under such a root.
  rule produced_somewhere("info", tag) do
    again_somewhere(r)
    message_reach.reaches(r, p)
    repeated_message(func: p, tag: tag)
  end

  @doc """
  Repeatable function roots whose process module is known: callbacks without
  per-clause tracking, and exports called only from outside the program.
  """
  relation again_whole(func: func_id, mod: module_name), private: true

  rule again_whole(e, m) do
    again_root(e, "callback") or again_root(e, "state")
    function_def(func: e, mod: m)
    not clause_fn(func: e)
  end

  # An export called only from outside may implement an unlisted behaviour callback.
  # Associate it with its own module's clauses even when its execution stack is unknown.
  rule again_whole(e, m) do
    again_root(e, "api")
    function_def(func: e, mod: m)
  end

  @doc """
  Repeatable function roots that run in a process whose module is not known:
  receive loops, and exports called only from outside the program.
  """
  relation again_somewhere(func: func_id), private: true

  rule again_somewhere(e), do: again_root(e, "loop") or again_root(e, "api")

  @doc """
  Code outside visible process-stack reach can still run through an unresolved apply,
  fun call, or protocol dispatch. A process with no such opaque call is restricted to
  visible call-graph work.
  """
  relation opaque_call(func: func_id), private: true

  rule opaque_call(f) do
    dynamic_call(id: id, caller: f)
    not resolved_apply(id: id, caller: f)
  end

  rule opaque_call(f) do
    dispatch_call(id: id, caller: f)
    not resolved_apply(id: id, caller: f)
  end

  rule opaque_call(f), do: protocol_dispatch(caller: f)

  instance opaque_reach = BackwardSet, edge: own_stack_edge, seed: opaque_call

  relation opaque_stack(mod: module_name), private: true

  rule opaque_stack(m) do
    start_callback(m, s)
    opaque_reach.reaches(s)
  end

  rule opaque_stack(m) do
    clause_fn(mod: m, func: h)
    opaque_reach.reaches(h)
  end

  rule opaque_stack(m) do
    again_whole(r, m)
    opaque_reach.reaches(r)
  end

  # Once clauses

  @doc """
  enters(from, part, mod, func, tag): what runs at (from, part) makes a
  message clause (func, tag) takes in mod's process.
  """
  relation enters(
             from: step_from,
             part: clause_tag,
             mod: module_name,
             func: func_id,
             tag: symbol
           )

  rule enters(from: a, part: b, mod: m, func: h, tag: t) do
    clause_node(mod: m, func: h, kind: k, tag: t)
    produced(from: a, part: b, mod: m, kind: k, tag: {:tag, t})
  end

  rule enters(from: a, part: b, mod: m, func: h, tag: t) do
    clause_node(mod: m, func: h, kind: k, tag: t)
    produced(from: a, part: b, mod: m, kind: k, tag: {:any})
  end

  # Unknown-content internal events may enter any internal clause. Catch-all internal
  # clauses accept every content.
  rule enters(from: a, part: b, mod: m, func: h, tag: t) do
    clause_node(mod: m, func: h, kind: "internal", tag: t)
    clause_event(func: h, tag: t, type: ":internal")
    produced(from: a, part: b, mod: m, kind: "internal", tag: {:tag, ":internal"})
  end

  rule enters(from: a, part: b, mod: m, func: h, tag: ":internal") do
    clause_node(mod: m, func: h, kind: "internal", tag: ":internal")
    produced(from: a, part: b, mod: m, kind: "internal", tag: {:tag, p})
    internal_event(p)
  end

  rule enters(from: {:again}, part: {:any}, mod: m, func: h, tag: t) do
    clause_node(mod: m, func: h, kind: k, tag: t)

    produced_somewhere(k, {:tag, t}) or produced_somewhere(k, {:any})

    opaque_stack(m)
  end

  @doc """
  A known producer emits the clause's tag. Unknown-tag producers may also deliver
  runtime or library messages absent from the facts.
  """
  relation entered(mod: module_name, func: func_id, tag: symbol)

  rule entered(m, h, t) do
    clause_node(mod: m, func: h, kind: k, tag: t)
    produced(mod: m, kind: k, tag: {:tag, t})
  end

  rule entered(m, h, t) do
    clause_node(mod: m, func: h, kind: "internal", tag: t)
    clause_event(func: h, tag: t, type: ":internal")
    produced(mod: m, kind: "internal", tag: {:tag, ":internal"})
  end

  rule entered(m, h, ":internal") do
    clause_node(mod: m, func: h, kind: "internal", tag: ":internal")
    produced(mod: m, kind: "internal", tag: {:tag, p})
    internal_event(p)
  end

  @doc """
  A clause repeats when its messages come from external or repeatable producers,
  repeatable clause parts, or a producer cycle. Derive this by positive fixpoint; do
  not assume once-only execution to prove it.
  """
  relation runs_again(mod: module_name, func: func_id, tag: symbol)

  rule runs_again(m, h, t) do
    clause_node(mod: m, func: h, kind: k, tag: t)
    outside_message(k, t)
  end

  rule runs_again(m, h, t) do
    clause_node(mod: m, func: h, tag: t)
    called_from_outside(h)
  end

  rule runs_again(m, h, t), do: enters(from: {:again}, mod: m, func: h, tag: t)

  rule runs_again(m, h, t) do
    enters(from: {:from, a}, part: b, mod: m, func: h, tag: t)
    again_part(m, a, b)
  end

  rule runs_again(m, h, t) do
    enters_path(from: h, part: {:tag, t}, mod: m, func: h, tag: t)
  end

  @doc """
  Potentially repeated clause-function work: unclassified sites, externally driven
  clauses, clauses with no known tag producer, and clauses with repeated producers.
  """
  relation again_part(mod: module_name, func: func_id, part: clause_tag), private: true

  rule again_part(m, h, {:any}), do: clause_fn(mod: m, func: h)

  rule again_part(m, h, {:tag, t}) do
    produced(from: {:from, h}, part: {:tag, t}, mod: m)
    clause_fn(mod: m, func: h)
    not clause_node(mod: m, func: h, tag: t)
  end

  rule again_part(m, h, {:tag, t}) do
    clause_node(mod: m, func: h, tag: t)
    not entered(m, h, t)
  end

  rule again_part(m, h, {:tag, t}), do: runs_again(m, h, t)

  @doc "The clauses a clause's producers lead to, through the clauses between."
  relation enters_path(
             from: func_id,
             part: clause_tag,
             mod: module_name,
             func: func_id,
             tag: symbol
           ),
           private: true

  rule enters_path(from: a, part: b, mod: m, func: h, tag: t) do
    enters(from: {:from, a}, part: b, mod: m, func: h, tag: t)
    clause_fn(mod: m, func: a)
  end

  rule enters_path(from: a, part: b, mod: m, func: h, tag: t) do
    enters_path(from: a, part: b, mod: m, func: g, tag: u)
    enters(from: {:from, g}, part: {:tag, u}, mod: m, func: h, tag: t)
  end

  relation runs_again_somewhere(func: func_id, tag: symbol), private: true

  rule runs_again_somewhere(h, t), do: runs_again(func: h, tag: t)

  @doc """
  once_clause(func, tag): some producer spells what the clause takes, and
  in every process that runs func nothing makes it run again.
  """
  relation once_clause(func: func_id, tag: symbol)

  rule once_clause(h, t) do
    entered(m, h, t)
    clause_node(mod: m, func: h, tag: t)
    not runs_again_somewhere(h, t)
  end

  @doc "A site of a clause function every clause of which it is in runs once."
  relation once_clause_site(site: instr_id, func: func_id), private: true

  rule once_clause_site(s, h) do
    once_clause(h, t)
    clause_call(s, h, t)
    not again_tag_site(s, h)
  end

  relation again_tag_site(site: instr_id, func: func_id), private: true

  rule again_tag_site(s, h) do
    clause_fn(func: h)
    clause_call(s, h, t)
    not once_clause(h, t)
  end

  # State-gated once-only sites
  #
  # Require all paths to test a state field against a finite atom set, every completion
  # after the site to leave that set or end the process, and no handler/code_change
  # return to reopen it or return unknown state. Init may establish the initial value.
  # Direct program calls to the handler invalidate the proof because they can supply
  # arbitrary state. Unrecognized callback return shapes count as unknown state.

  @doc "A return may reopen the gate by setting its field to an accepted or unknown value."
  relation gate_reopened(site: instr_id, func: func_id, key: symbol), private: true

  rule gate_reopened(s, f, k) do
    state_gate(site: s, func: f, key: k, value: v)
    function_def(func: f, mod: m)
    state_setter(m, c)
    state_return(func: c, key: k, value: v)
  end

  rule gate_reopened(s, f, k) do
    state_gate(site: s, func: f, key: k)
    function_def(func: f, mod: m)
    state_setter(m, c)
    state_return(func: c, key: k, value: "dynamic")
  end

  relation gated_once_site(site: instr_id, func: func_id), private: true

  rule gated_once_site(s, f) do
    state_gate(site: s, func: f, key: k)
    gate_closed(s, f, k)
    function_def(func: f, mod: m)
    state_setter(m, f)
    not call_edge(callee: f)
    not gate_reopened(s, f, k)
  end

  @doc """
  A site that runs at most once per incarnation: in a clause that runs
  once, or behind a gate its run closes.
  """
  relation once_site(site: instr_id, func: func_id)

  rule once_site(s, f), do: once_clause_site(s, f)
  rule once_site(s, f), do: gated_once_site(s, f)

  @doc """
  Every call to this handler helper is gated. Exclude it from the handler's
  unrestricted repeated reachability.
  """
  relation gated_edge(func: func_id, callee: func_id), private: true

  rule gated_edge(f, g) do
    gated_once_site(c, f)
    call_instr(f, g, c)
    not open_edge(f, g)
  end

  rule gated_edge(f, g) do
    gated_once_site(c, f)
    fun_handed(id: c, caller: f, callee: g)
    not open_edge(f, g)
  end

  relation open_edge(func: func_id, callee: func_id), private: true

  rule open_edge(f, g) do
    gated_once_site(func: f)
    call_instr(f, g, c)
    not gated_once_site(c, f)
  end

  rule open_edge(f, g) do
    gated_once_site(func: f)
    fun_handed(id: c, caller: f, callee: g)
    not gated_once_site(c, f)
  end

  rule open_edge(f, g) do
    gated_once_site(func: f)
    call_edge(f, g)
    not call_instr(func: f, callee: g)
    not fun_handed(caller: f, callee: g)
  end

  @doc """
  Startup code

  `once_code` means code that may execute during startup, including init's entire
  continuation chain even if later callbacks schedule it again. Message-driven clauses
  qualify only when once-only. Use the stricter `once_clause` to prove that a clause
  cannot repeat.
  """
  relation start_clause(mod: module_name, func: func_id, tag: symbol), private: true

  rule start_clause(m, h, t) do
    once_clause(h, t)
    clause_node(mod: m, func: h, tag: t)
  end

  rule start_clause(m, h, t) do
    clause_node(mod: m, func: h, kind: "continue", tag: t)
    enters(from: {:start}, mod: m, func: h, tag: t)
  end

  rule start_clause(m, h, t) do
    clause_node(mod: m, func: h, kind: "continue", tag: t)
    enters(from: {:from, a}, part: {:tag, b}, mod: m, func: h, tag: t)
    start_clause(m, a, b)
  end

  @doc """
  The handler site runs once: it belongs to a once-only clause or is behind a state
  gate that its own execution closes.
  """
  relation once_phase_site(mod: module_name, func: func_id, site: instr_id)

  rule once_phase_site(m, h, s) do
    start_clause(m, h, t)
    clause_call(s, h, t)
  end

  rule once_phase_site(m, h, s) do
    gated_once_site(s, h)
    function_def(func: h, mod: m)
  end

  @doc """
  Direct calls made at startup-phase level, in start callbacks or once-phase sites.
  These anchor findings in the initiating module even when the request occurs in a
  helper or another module's API.
  """
  relation once_step(mod: module_name, func: func_id, site: instr_id, callee: func_id)

  rule once_step(mod: m, func: s, site: c, callee: g) do
    start_callback(m, s)
    child_subtree(mod: m)
    call_instr(s, g, c)
    not side_call(s, g)
  end

  rule once_step(mod: m, func: s, site: c, callee: g) do
    start_callback(m, s)
    child_subtree(mod: m)
    fun_handed(id: c, caller: s, callee: g)
    not runs_elsewhere(s, g)
    not side_call(s, g)
  end

  rule once_step(mod: m, func: h, site: c, callee: g) do
    child_subtree(mod: m)
    once_phase_site(m, h, c)
    call_instr(h, g, c)
    not runs_elsewhere(h, g)
    not side_call(h, g)
  end

  rule once_step(mod: m, func: h, site: c, callee: g) do
    child_subtree(mod: m)
    once_phase_site(m, h, c)
    fun_handed(id: c, caller: h, callee: g)
    not runs_elsewhere(h, g)
  end

  # A start callback's own steps are on its walk already; rooting them
  # too keeps once_code what the steps reach.
  instance once_reach = Forward[root: symbol]

  rule once_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule once_reach.root(m, s) do
    start_callback(m, s)
    child_subtree(mod: m)
  end

  rule once_reach.root(m, g), do: once_step(mod: m, callee: g)

  relation once_code(mod: symbol, func: func_id)

  rule once_code(m, g), do: once_reach.reaches(m, g)

  @doc "── Code that runs again ─────────────────────────────────────────────"
  relation again_root(func: func_id, how: symbol)

  rule again_root(e, "callback") do
    otp_callback(func: e, mod: m, callback: n)
    function_def(func: e, mod: m, name: n, arity: a)
    runs_again_callback(n, a)
  end

  # handle_continue/2 runs once when continued from init/1, or repeatedly from handlers.
  # Classify individual continuation tags with once_clause.
  rule again_root(e, "callback"), do: clause_callback(func: e, kind: "continue")

  rule again_root(e, "callback") do
    otp_callback(func: e, mod: m, callback: n, behaviour: "GenEvent")
    function_def(func: e, mod: m, name: n, arity: 2)
    (n = "handle_event") or (n = "handle_call")
  end

  rule again_root(f, "state"), do: statem_event_clause(func: f)

  rule again_root(f, "loop") do
    receives(f)
    call_edge(f, g)
    not runs_elsewhere(f, g)
    loop_back.reaches(g, f)
  end

  # An externally called repeatable API: no visible caller, runtime callback role,
  # process start, supervisor start, or library-generated ownership. External users may
  # invoke it on every use.
  rule again_root(f, "api") do
    api_export(f)
    not call_edge(callee: f)
    not process_entry(func: f)
    not library_written(f)
    not child_start(f)
    not process_start(runs: {:function, f})
  end

  @doc """
  A supervised module's start_link/N runs once per child start through its child spec,
  even without a visible call-graph edge.
  """
  relation child_start(func: func_id), private: true

  rule child_start(f) do
    child_subtree(mod: m)
    function_def(func: f, mod: m, name: "start_link")
  end

  # A receive loop's way back to itself, on its own stack.
  instance loop_back = Backward[target: func_id], edge: own_stack_edge

  rule loop_back.seed(f, f), do: receives(f)

  # Reach from repeatable roots and clause sites not proven once-only. Do not enter
  # another clause function through ordinary call propagation; classify its clauses from
  # their message producers.
  instance again_reach = ForwardSet

  rule again_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
    not gated_edge(f, g)
    not clause_fn(func: g)
  end

  rule again_reach.root(f) do
    again_root(func: f)
    not clause_fn(func: f)
  end

  rule again_reach.root(g) do
    clause_fn(func: h)
    call_instr(h, g, c)
    not runs_elsewhere(h, g)
    not side_call(h, g)
    not hands_on(func: h, callee: g, site: c)
    not once_site(c, h)
  end

  rule again_reach.root(g) do
    clause_fn(func: h)
    fun_handed(id: c, caller: h, callee: g)
    not runs_elsewhere(h, g)
    not once_site(c, h)
  end

  rule again_reach.root(g) do
    clause_fn(func: h)
    call_edge(h, g)
    not runs_elsewhere(h, g)
    not side_call(h, g)
    not call_instr(func: h, callee: g)
    not fun_handed(caller: h, callee: g)
  end

  relation again_code(func: func_id)

  rule again_code(f), do: again_reach.reaches(f)
  rule again_code(h), do: clause_fn(func: h)
end
