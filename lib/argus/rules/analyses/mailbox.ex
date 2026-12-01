defmodule Argus.Rules.Analyses.Mailbox do
  @moduledoc """
  Mailbox protocol defects: messages with no matching handler, stale timers, repeated
  monitors, lost task results, and missing replies. Findings require a known message
  source or broken reply path; a missing handle_info catch-all alone is not a defect.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.ProcessStatem
  include Argus.Rules.Clientlib.Sends
  include Argus.Rules.Clientlib.Replies
  include Argus.Rules.Clientlib.TestCode
  include Argus.Rules.Clientlib.Vocabulary
  include Argus.Rules.Clientlib.Order
  include Argus.Rules.Clientlib.Trapping
  include Argus.Rules.Clientlib.TimerFlush
  include Argus.Rules.Clientlib.LiveView
  include Argus.Rules.Clientlib.Runs
  include Argus.Rules.Clientlib.Answers
  include Argus.Rules.Clientlib.Tooling
  include Argus.Rules.Clientlib.SocketActivation

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # Outputs
  # `monitor_leak`: repeated acquisition with a previous monitor still live, after an
  # incomplete wait (`wait`), removal of its record (`ended`), or an unguarded discarded
  # reference (`dropped`).
  # `task_result_defect`: a task never awaited, yielded while linked without exit
  # trapping, or linked to a library caller.
  # `reply_defect`: an unhandled self-directed call/cast tag, a deferred reply losing
  # `from`, or an unreplied statem call. Self-directed here means the module's server,
  # not necessarily the calling process.

  relation task_result_defect(func: func_id, site: instr_id, kind: symbol)
  output task_result_defect

  relation reply_defect(mod: module_name, func: func_id, site: where, kind: symbol, tag: symbol)
  output reply_defect

  # Cancelled timers with stale messages
  #
  # Cancellation does not remove an already delivered message. Rearming a timer with the
  # same bare message can make the stale message trigger the new action. Reference-tagged
  # messages and matching flushes avoid this ambiguity; teardown-only cancellations do
  # not rearm.
  # Pair arms and cancellations through the state key holding the reference, following
  # returned references and wrapper parameters. A flush must accept the armed message or
  # any message and run after cancellation on the relevant same-process path.

  @doc "The map key the ref armed in `a` ends up under."
  relation timer_key(arm: func_id, key: symbol)

  rule timer_key(a, key), do: timer_ref(func: a, flow: "stored", key: key)

  rule timer_key(a, key) do
    timer_ref(func: a, flow: "returned")
    returns_to_key(a, key)
  end

  relation returns_to_key(func: func_id, key: symbol)

  rule returns_to_key(f, key), do: timer_store(key: key, callee: f)

  rule returns_to_key(f, key) do
    returns_call(g, f)
    returns_to_key(g, key)
  end

  # What a server does with a message no clause names.
  type fallback :: one_of("catch_all", "crash", "default", "state_crash")

  @doc """
  A literal message in a timer targeting self, supplied directly or through a caller's
  argument.
  """
  relation armed_message(arm: func_id, message: symbol), inline: true

  rule armed_message(a, lit), do: armed_literal(func: a, target: "self", message: lit)

  @doc """
  The message associated with the timer reference stored under `key`. Resolve parameter
  messages through the calls that store the reference, keeping different keys distinct
  even when they share an arming helper. If the arming function stores the reference
  itself, use literals from its callers.
  """
  relation stored_message(key: symbol, arm: func_id, message: symbol)

  rule stored_message(key, a, lit) do
    timer_key(a, key)
    timer_arm(func: a, target: "self", message: "bare", literal: lit)
  end

  rule stored_message(key, a, lit) do
    timer_ref(func: a, flow: "stored", key: key)
    timer_arm(func: a, target: "self", message: "param")
    armed_message(a, lit)
  end

  rule stored_message(key, a, lit) do
    timer_ref(func: a, flow: "returned")
    timer_arm(func: a, target: "self", message: "param", param: pos)
    timer_store(f, key, callee)
    literal_toward(from: f, callee: callee, to: a, pos: p, literal: lit)
    p = to_string(pos)
  end

  @doc """
  The literals `from`'s call into `callee` hands parameter `pos` of `to`, the arming
  function: `callee` is `to` itself, or a wrapper returning what `to` returns, through
  any chain of such wrappers. A wrapper spells the literal, or hands on what `from`'s
  call handed it (the values stage's arg_value, whose literals are `from`'s own,
  through any of its callers). Callers' literals are kept apart: each stores a
  reference of its own.
  """
  relation literal_toward(
             from: func_id,
             callee: func_id,
             to: func_id,
             pos: symbol,
             literal: symbol
           )

  rule literal_toward(from: f, callee: a, to: a, pos: p, literal: lit) do
    timer_store(func: f, callee: a)
    arg_value(caller: f, callee: a, pos: p, value: lit)
  end

  rule literal_toward(from: f, callee: w, to: a, pos: p, literal: lit) do
    timer_store(func: f, callee: w)
    spelled_toward(func: w, to: a, pos: p, literal: lit)
  end

  rule literal_toward(from: f, callee: w, to: a, pos: p, literal: lit) do
    timer_store(func: f, callee: w)
    handed_toward(func: w, pos: wp, to: a, to_pos: p)
    arg_value(caller: f, callee: w, pos: wp, value: lit)
  end

  @doc """
  A wrapper returning what arming function `to` returns hands its own parameter `pos`
  on unchanged to `to`'s parameter `to_pos`.
  """
  relation handed_toward(func: func_id, pos: symbol, to: func_id, to_pos: symbol)

  rule handed_toward(func: w, pos: wp, to: a, to_pos: p) do
    timer_arm(func: a, target: "self", message: "param")
    returns_call(w, a)
    call_arg_var(caller: w, callee: a, arg_pos: p, via: "call", source: {:param, wp})
  end

  rule handed_toward(func: w, pos: wp, to: a, to_pos: p) do
    returns_call(w, x)
    call_arg_var(caller: w, callee: x, arg_pos: xp, via: "call", source: {:param, wp})
    handed_toward(func: x, pos: xp, to: a, to_pos: p)
  end

  @doc """
  A literal a wrapper returning what arming function `to` returns spells, itself or
  in a wrapper it returns, that reaches `to`'s parameter `pos`.
  """
  relation spelled_toward(func: func_id, to: func_id, pos: symbol, literal: symbol)

  rule spelled_toward(func: w, to: a, pos: p, literal: lit) do
    timer_arm(func: a, target: "self", message: "param")
    returns_call(w, a)
    param_origin(func: a, pos: p, caller: w, site: site, value: lit)
    call_instr(w, a, site)
  end

  rule spelled_toward(func: w, to: a, pos: p, literal: lit) do
    returns_call(w, x)
    param_origin(func: x, pos: xp, caller: w, site: site, value: lit)
    call_instr(w, x, site)
    handed_toward(func: x, pos: xp, to: a, to_pos: p)
  end

  rule spelled_toward(func: w, to: a, pos: p, literal: lit) do
    returns_call(w, x)
    spelled_toward(func: x, to: a, pos: p, literal: lit)
  end

  relation timer_cancel_without_flush(
             mod: module_name,
             cancel: func_id,
             arm: func_id,
             key: symbol,
             message: symbol,
             cancel_site: instr_id,
             arm_site: instr_id
           )

  output timer_cancel_without_flush

  @doc """
  The cancel_timer instruction reads its reference from key, directly or through a
  caller that passes the field value.
  """
  relation cancel_site(cancel: func_id, key: symbol, id: instr_id)

  rule cancel_site(c, key, id), do: timer_cancel(id: id, func: c, ref: {:field, key})

  rule cancel_site(c, key, id) do
    timer_cancel(id: id, func: c, ref: {:param, pos})
    param_field(c, p, key)
    p = to_string(pos)
  end

  @doc """
  Cancellations exempt from stale-message checks:
  - terminate/2 and exclusively called helpers, through at most one additional helper
  level. Uncalled helpers do not qualify.
  - handle_info clauses processing the timer's own literal message, which has already
  arrived.
  """
  relation terminate_helper(func: func_id)
  relation called_outside_terminate(func: func_id)

  rule called_outside_terminate(g) do
    call_edge(f, g)
    not terminate_callback(func: f)
  end

  rule terminate_helper(g) do
    call_edge(f, g)
    terminate_callback(func: f)
    not called_outside_terminate(g)
  end

  relation terminate_helper2(func: func_id)
  relation called_outside_terminate2(func: func_id)

  rule called_outside_terminate2(h) do
    call_edge(g, h)
    not terminate_callback(func: g)
    not terminate_helper(g)
  end

  rule terminate_helper2(h) do
    call_edge(g, h)
    terminate_callback(func: g) or terminate_helper(g)
    not called_outside_terminate2(h)
  end

  relation runs_only_on_the_way_out(func: func_id)

  rule runs_only_on_the_way_out(c), do: terminate_callback(func: c)
  rule runs_only_on_the_way_out(c), do: terminate_helper(c)
  rule runs_only_on_the_way_out(c), do: terminate_helper2(c)

  @doc """
  The cancel is in the handle_info/2 clause of the timer's own message:
  the message is the one being handled, not one left behind.
  """
  relation handles_that_message(cancel: instr_id, message: symbol), inline: true

  rule handles_that_message(cancel, msg), do: cancel_clause(id: cancel, message: msg)

  # ── A timer kept in a local ──

  @doc """
  A repeatable function cancels a locally retained timer without flushing its old
  message. `cancel` and `arm` identify the operations; output function columns identify
  their common owner.
  """
  relation local_cancel_without_flush(cancel: instr_id, arm: instr_id, message: symbol)

  rule local_cancel_without_flush(cancel, arm, message) do
    cancels_timer_kept_in_local(cancel, arm)
    carries_message(arm, message)
    not cancelled_in_init(cancel)
    not cancelled_on_the_way_out(cancel)
    not flushes_after_cancel(cancel, message)
  end

  @doc """
  Init cancels its local watchdog without flushing, and handle_info accepts its
  message. A previously delivered message can trigger the handler after init returns.
  """
  relation init_cancel_without_flush(cancel: instr_id, arm: instr_id, message: symbol)

  rule init_cancel_without_flush(cancel, arm, message) do
    cancels_timer_kept_in_local(cancel, arm)
    carries_message(arm, message)
    cancelled_in_init(cancel)
    server_has_clause_for(cancel, message)
    not flushes_after_cancel(cancel, message)
  end

  rule timer_cancel_without_flush(
         mod: mod,
         cancel: func,
         arm: func,
         key: "",
         message: message,
         cancel_site: cancel,
         arm_site: arm
       ) do
    local_cancel_without_flush(cancel, arm, message)
    timer_cancel(id: cancel, func: func)
    in_module(func, mod)
  end

  rule timer_cancel_without_flush(
         mod: mod,
         cancel: func,
         arm: func,
         key: "",
         message: message,
         cancel_site: cancel,
         arm_site: arm
       ) do
    init_cancel_without_flush(cancel, arm, message)
    timer_cancel(id: cancel, func: func)
    in_module(func, mod)
  end

  @doc """
  Pair a local cancellation with the exact arming site supplying its reference.
  Handling the same message is not an exemption: this timer was armed after the current
  message arrived.
  """
  relation cancels_timer_kept_in_local(cancel: instr_id, arm: instr_id)

  rule cancels_timer_kept_in_local(cancel, arm) do
    timer_cancel(id: cancel, func: c, ref: {:local, arm})
    timer_arm(id: arm, func: c, target: "self")
  end

  @doc """
  The timer armed at `arm` carries the literal `message` (armed_literal,
  `Argus.Rules.Clientlib.TimerFlush`).
  """
  relation carries_message(arm: instr_id, message: symbol), inline: true

  rule carries_message(arm, lit), do: armed_literal(site: arm, target: "self", message: lit)

  @doc """
  init/1 runs once, so its cancelled watchdog cannot affect another init run. Its
  message is handled or dropped normally after initialization.
  """
  relation cancelled_in_init(cancel: instr_id)

  rule cancelled_in_init(cancel) do
    timer_cancel(id: cancel, func: c)
    is_init(c)
  end

  @doc """
  The module of the cancel has a handle_info/2 whose clauses compare the
  message (callback_tag).
  """
  relation server_has_clause_for(cancel: instr_id, message: symbol)

  rule server_has_clause_for(cancel, message) do
    timer_cancel(id: cancel, func: c)
    in_module(c, mod)
    callback_function(mod, "handle_info", h)
    callback_tag(h, "handle_info", message)
  end

  # ── A timer kept under a state key ──

  @doc """
  A timer reference stored under one key is cancelled and rearmed without a matching
  flush. The key pairs sites; the message identifies what must be removed.
  """
  relation cancel_without_flush(cancel: instr_id, rearm: instr_id, key: symbol, message: symbol)

  rule cancel_without_flush(cancel: cancel, rearm: rearm, key: key, message: message) do
    cancels_timer_kept_under(cancel, key)
    rearms_timer_kept_under(rearm, key, message)
    in_same_module(cancel, rearm)
    not cancelled_on_the_way_out(cancel)
    not takes_old_message(cancel, message)
  end

  rule timer_cancel_without_flush(
         mod: mod,
         cancel: cancel,
         arm: arm,
         key: key,
         message: message,
         cancel_site: cancel_site,
         arm_site: arm_site
       ) do
    timer_ranked(
      mod: mod,
      cancel: cancel,
      arm: arm,
      key: key,
      message: message,
      cancel_site: cancel_site,
      arm_site: arm_site
    )

    not site_under_test(arm_site)
  end

  rule timer_cancel_without_flush(
         mod: mod,
         cancel: cancel,
         arm: arm,
         key: key,
         message: message,
         cancel_site: cancel_site,
         arm_site: arm_site
       ) do
    timer_ranked(
      mod: mod,
      cancel: cancel,
      arm: arm,
      key: key,
      message: message,
      cancel_site: cancel_site,
      arm_site: arm_site
    )

    not arm_off_test(mod, key)
  end

  @doc "Every cancel and arm that pair up under a key."
  relation timer_pair(
             mod: module_name,
             cancel: func_id,
             arm: func_id,
             key: symbol,
             message: symbol,
             cancel_site: instr_id,
             arm_site: instr_id
           )

  rule timer_pair(
         mod: mod,
         cancel: cancel,
         arm: arm,
         key: key,
         message: message,
         cancel_site: cancel_site,
         arm_site: arm_site
       ) do
    cancel_without_flush(cancel: cancel_site, rearm: arm_site, key: key, message: message)
    cancel_site(cancel, key, cancel_site)
    rearm_site(arm_site: arm_site, arm: arm, key: key, message: message)
    in_module(cancel, mod)
  end

  @doc """
  Choose the finding anchor per timer key

  Prefer production cancellations, then production arms, over test-only sites before
  choosing the least row. If every cancellation is test-only, retain them all. Excluded
  test cancellations remain related frames; the set of reported keys is unchanged.
  """
  relation timer_ranked(
             mod: module_name,
             cancel: func_id,
             arm: func_id,
             key: symbol,
             message: symbol,
             cancel_site: instr_id,
             arm_site: instr_id
           )

  rule timer_ranked(
         mod: mod,
         cancel: cancel,
         arm: arm,
         key: key,
         message: message,
         cancel_site: cancel_site,
         arm_site: arm_site
       ) do
    timer_pair(
      mod: mod,
      cancel: cancel,
      arm: arm,
      key: key,
      message: message,
      cancel_site: cancel_site,
      arm_site: arm_site
    )

    not site_under_test(cancel_site)
  end

  rule timer_ranked(
         mod: mod,
         cancel: cancel,
         arm: arm,
         key: key,
         message: message,
         cancel_site: cancel_site,
         arm_site: arm_site
       ) do
    timer_pair(
      mod: mod,
      cancel: cancel,
      arm: arm,
      key: key,
      message: message,
      cancel_site: cancel_site,
      arm_site: arm_site
    )

    not cancel_off_test(mod, key)
  end

  @doc "Some cancel under the key runs outside the tests."
  relation cancel_off_test(mod: module_name, key: symbol)

  rule cancel_off_test(mod, key) do
    timer_pair(mod: mod, key: key, cancel_site: cancel_site)
    not site_under_test(cancel_site)
  end

  @doc "Some arm of the ranked rows runs outside the tests."
  relation arm_off_test(mod: module_name, key: symbol)

  rule arm_off_test(mod, key) do
    timer_ranked(mod: mod, key: key, arm_site: arm_site)
    not site_under_test(arm_site)
  end

  @doc """
  A cancel or arm site whose function runs only under test, or is a
  callback every request for which comes from code that does.
  """
  relation site_under_test(site: instr_id)

  rule site_under_test(id) do
    cancel_site(cancel: c, id: id)
    runs_under_test(c)
  end

  rule site_under_test(id) do
    cancel_site(cancel: c, id: id)
    requested_only_under_test(c)
  end

  rule site_under_test(id) do
    rearm_site(arm_site: id, arm: a)
    runs_under_test(a)
  end

  rule site_under_test(id) do
    rearm_site(arm_site: id, arm: a)
    requested_only_under_test(a)
  end

  @doc """
  A call/cast handler whose known requests all come from test-only code.
  Over-approximated callback tags mean any production request matching a compared atom
  disqualifies it.
  """
  relation requested_only_under_test(callback: func_id)
  relation requested_outside_tests(callback: func_id)

  rule requested_outside_tests(h) do
    kind_callback(kind, cb)
    function_def(func: h, name: cb)
    callback_tag(h, cb, tag)
    call_tag(caller: s, kind: kind, tag: tag)
    not runs_under_test(s)
  end

  rule requested_only_under_test(h) do
    kind_callback(kind, cb)
    function_def(func: h, name: cb)
    callback_tag(h, cb, tag)
    call_tag(caller: s, kind: kind, tag: tag)
    runs_under_test(s)
    not requested_outside_tests(h)
  end

  @doc "── Evidence: a cancel only the tests reach ──"
  relation timer_cancel_under_test(mod: module_name, key: symbol, site: instr_id, func: func_id)
  output timer_cancel_under_test

  rule timer_cancel_under_test(mod: mod, key: key, site: cancel_site, func: cancel) do
    timer_pair(mod: mod, cancel: cancel, key: key, cancel_site: cancel_site)
    site_under_test(cancel_site)
    cancel_off_test(mod, key)
  end

  @doc """
  The cancel_timer `cancel` takes the ref kept under `key` (cancel_site
  above).
  """
  relation cancels_timer_kept_under(cancel: instr_id, key: symbol), inline: true

  rule cancels_timer_kept_under(cancel, key), do: cancel_site(key: key, id: cancel)

  @doc """
  A rearm storing its reference under key and carrying message. Require that it can
  follow cancellation; an init-only arm followed by a later cancellation merely stops
  the timer.
  """
  relation rearms_timer_kept_under(rearm: instr_id, key: symbol, message: symbol), inline: true

  rule rearms_timer_kept_under(rearm, key, msg) do
    rearm_site(arm_site: rearm, key: key, message: msg)
  end

  @doc """
  The send_after at `arm_site` in `arm` keeps its ref under `key`, and
  the timer carries `message`; an arm in init/1 does not re-arm.
  """
  relation rearm_site(arm_site: instr_id, arm: func_id, key: symbol, message: symbol)

  rule rearm_site(arm_site: arm_site, arm: a, key: key, message: msg) do
    timer_key(a, key)
    stored_message(key, a, msg)
    timer_arm(id: arm_site, func: a, target: "self")
    in_module(a, mod)
    not init_function(mod, a)
  end

  @doc "The functions holding the cancel and the arm are in one module."
  relation in_same_module(cancel: instr_id, arm: instr_id)

  rule in_same_module(cancel, arm) do
    cancel_site(cancel: c, id: cancel)
    rearm_site(arm_site: arm, arm: a)
    in_module(c, mod)
    in_module(a, mod)
  end

  @doc "The cancel is in terminate/2, or a helper only it runs."
  relation cancelled_on_the_way_out(cancel: instr_id)

  rule cancelled_on_the_way_out(cancel) do
    timer_cancel(id: cancel, func: c)
    runs_only_on_the_way_out(c)
  end

  @doc """
  The old message is consumed by a post-cancel flush or is the message currently
  handled by the cancelling handle_info clause.
  """
  relation takes_old_message(cancel: instr_id, message: symbol)

  rule takes_old_message(cancel, msg), do: flushes_after_cancel(cancel, msg)
  rule takes_old_message(cancel, msg), do: handles_that_message(cancel, msg)

  @doc """
  A matching or catch-all receive after cancellation, in the cancelling function, a
  same-process helper, or the caller after invoking a cancellation helper. `runs_after`
  must connect the sites; an earlier receive or unrelated clause does not flush this
  cancellation.
  """
  relation flushes_after_cancel(cancel: instr_id, message: symbol)

  # The cancel's own function flushes after it: every caller's path
  # passes it.
  rule flushes_after_cancel(cancel, msg) do
    timer_cancel(id: cancel)
    flushes_after(cancel, msg)
  end

  # A cancellation helper is flushed only if every non-teardown caller flushes after its
  # call. One caller's flush cannot protect another caller's rearm.
  rule flushes_after_cancel(cancel, msg) do
    helper_cancel(cancel: cancel, site: site)
    flushes_after(site, msg)
    not unflushed_caller(cancel, msg)
  end

  relation unflushed_caller(cancel: instr_id, message: symbol)

  rule unflushed_caller(cancel, msg) do
    helper_cancel(cancel, g, site)
    not runs_only_on_the_way_out(g)
    armed_message(message: msg)
    not flushes_after(site, msg)
  end

  @doc """
  A matching receive follows site, locally or in a helper called later on the same
  process stack.
  """
  relation flushes_after(site: instr_id, message: symbol)

  rule flushes_after(site, msg) do
    after_cancel.runs_after(site, recv)
    takes_message(recv, msg)
  end

  rule flushes_after(site, msg) do
    after_cancel.runs_after(site, call)
    calls_in_process(call, h)
    flushes_in(h, msg)
  end

  instance after_cancel = RunsAfter

  rule after_cancel.asked(cancel), do: timer_cancel(id: cancel)
  rule after_cancel.asked(site), do: helper_cancel(site: site)

  @doc """
  The receive `recv` takes the message: a clause names it, or matches
  anything.
  """
  relation takes_message(receive: instr_id, message: symbol)

  rule takes_message(recv, msg), do: receive_pattern(id: recv, message: msg)

  rule takes_message(recv, msg) do
    receive_pattern(id: recv, message: "any")
    armed_message(message: msg)
  end

  @doc """
  The call executes h on the caller's stack, directly or through a passed closure.
  Exclude detached work and side_call paths.
  """
  relation calls_in_process(call: instr_id, callee: func_id)

  rule calls_in_process(call, h) do
    call_instr(f, h, call)
    not runs_elsewhere(f, h)
    not side_call(f, h)
  end

  rule calls_in_process(call, h) do
    fun_handed(id: call, caller: f, callee: h)
    not runs_elsewhere(f, h)
    not side_call(f, h)
  end

  @doc """
  `f`, or what it runs in its own process, has a receive that takes the
  message.
  """
  relation flushes_in(func: func_id, message: symbol)

  rule flushes_in(f, msg) do
    flush_scope.reaches(f, g)
    receive_pattern(id: recv, func: g)
    takes_message(recv, msg)
  end

  instance flush_scope = Forward[root: func_id]

  rule flush_scope.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule flush_scope.root(h, h) do
    after_cancel.runs_after(after: call)
    calls_in_process(call, h)
  end

  @doc """
  A helper cancellation reached at site: the caller supplies the reference or invokes a
  same-module helper that reads and cancels the state field.
  """
  relation helper_cancel(cancel: instr_id, func: func_id, site: instr_id), inline: true

  rule helper_cancel(cancel, g, site), do: hands_down_ref(cancel, g, site)

  rule helper_cancel(cancel, g, site) do
    helper_cancels_field(caller: g, site: site, cancel: cancel)
  end

  @doc """
  A caller passes the cancellation reference from its state or parameter. Argument
  facts are function-level, so associate every call to the receiving helper.
  """
  relation hands_down_ref(cancel: instr_id, func: func_id, site: instr_id)
  relation ref_param(cancel: instr_id, func: func_id, pos: number)

  rule ref_param(cancel, c, pos) do
    timer_cancel(id: cancel, func: c, ref: {:param, pos})
  end

  rule ref_param(cancel, g, gpos) do
    ref_param(cancel, f, pos)
    call_arg_forward(caller: g, callee: f, arg_pos: pos, forward_pos: gpos)
  end

  rule hands_down_ref(cancel, g, site) do
    ref_param(cancel, f, pos)

    call_arg_field(caller: g, callee: f, arg_pos: pos) or
      call_arg_forward(caller: g, callee: f, arg_pos: pos)

    call_instr(g, f, site)
  end

  # Uncollected linked-task messages
  #
  # Task.async and Task.Supervisor.async send reply and :DOWN messages to their starter.
  # async_nolink messages are checked separately by unhandled_info.

  # ── A task never awaited ──

  @doc """
  A linked task whose handle value flow follows to every use, none of which awaits,
  yields, shuts down or ignores it, and no matching server callback consumes its
  reply. The handle is followed wherever it goes — out of the closure a comprehension
  or an Enum callback starts it in, through lists and other terms, through calls and
  returns, into a server's state — and a task whose handle goes where value flow
  cannot follow (task_escapes, `Argus.Rules.Clientlib.TaskHandles`), such as an answer to a
  caller outside the program, is not reported. Partial handlers can crash; logging
  catch-alls discard the result.
  """
  relation unawaited_task(func: func_id, start: instr_id)

  rule unawaited_task(func, start) do
    starts_linked_task(func, start)
    process_start(id: start, func: func, process: p)
    not task_handled(process: p)
    not task_escapes(p)
    not reply_taken(func)
  end

  rule task_result_defect(func, start, "never_awaited"), do: unawaited_task(func, start)

  @doc """
  The call at `start` in `func` starts a task linked to the calling
  process (task_start_api "linked", `Argus.Rules.Clientlib.RunsElsewhere`).
  """
  relation starts_linked_task(func: func_id, start: instr_id)

  rule starts_linked_task(func, id) do
    remote_call(id: id, caller: func, mod: m, func: a)
    task_start_api(m, a, "linked")
  end

  @doc """
  `func`, or a function it calls, awaits, yields or shuts down a task
  (task_collect): any task, not only the one it starts.
  """
  relation collects_a_task(func: func_id), inline: true

  rule collects_a_task(func), do: await_reach.reaches(func)

  instance await_reach = BackwardSet, edge: call_edge

  rule await_reach.seed(func) do
    remote_call(caller: func, mod: "Task", func: w)
    task_collect(w)
  end

  @doc """
  A callback accepts the task reply: a reference-headed handle_info clause or
  task-collection call in the starter's module, or a matching handler in the server
  running the task start. Server handlers may also accept tuples of any tag, including
  gen_statem :info clauses.
  """
  relation reply_taken(func: func_id)

  rule reply_taken(f) do
    starts_linked_task(func: f)
    function_def(func: f, mod: m)
    callback_function(m, "handle_info", h)
    callback_ref_head(h, "handle_info")
  end

  rule reply_taken(f) do
    starts_linked_task(func: f)
    function_def(func: f, mod: m)
    callback_function(m, "handle_info", h)
    collects_a_task(h)
  end

  rule reply_taken(f) do
    starts_linked_task(func: f)
    task_runs_in(m, f)
    callback_function(m, "handle_info", h)
    takes_task_reply(h)
  end

  rule reply_taken(f) do
    starts_linked_task(func: f)
    task_runs_in(m, f)
    statem_info_open(mod: m, shape: "tuple")
  end

  relation task_runs_in(mod: module_name, func: func_id)

  rule task_runs_in(m, f) do
    starts_linked_task(func: f)
    server_side(m, f)
  end

  rule task_runs_in(m, f) do
    starts_linked_task(func: f)
    runs_in_server(m, f)
  end

  relation takes_task_reply(handler: func_id), inline: true

  rule takes_task_reply(h), do: callback_ref_head(h, "handle_info")

  rule takes_task_reply(h) do
    callback_open(func: h, callback: "handle_info", shape: "tuple", arity: 2)
  end

  rule takes_task_reply(h) do
    callback_open(func: h, callback: "handle_info", shape: "tuple", arity: -1)
  end

  # Yielding linked tasks
  #
  # Without exit trapping, a task crash kills the linked caller before yield can return
  # an exit result. Unlinked tasks support collecting such failures.

  @doc """
  Yielding on linked tasks does not protect a caller that is not trapping exits: a task
  crash kills it before yield can report the failure, and the code that expects that
  report is dead.
  """
  relation yield_on_linked_task(owner: func_id, start: instr_id)

  rule yield_on_linked_task(owner, start) do
    starts_linked_task_in(owner, start)
    yields_on_task(owner: owner)
    expects_yield_exit(owner)
    not starts_trapping(start)
    task_can_fail(start)
  end

  @doc """
  The owner expects a yield to report a crashed task as `{:exit, reason}`: it or a
  closure it defines, a function it may hand the result to (redix#317's
  __collect_group_results__/1), or a caller it may hand the result back to, each with
  the closures they define, compares a term with :exit (compares_exit). Without that,
  `Task.yield(t, ms) || Task.shutdown(t)` taking only a reply or nil crashes with the
  task as Task.await would, and nothing is dead. The comparison is function-level, so
  one made for another value counts too.
  """
  relation expects_yield_exit(owner: func_id)

  rule expects_yield_exit(owner) do
    yields_on_task(owner: owner)
    enclosing_function(g, owner)
    compares_exit(g)
  end

  # A callee of the owner's own code, not of the task's body, which runs in the task.
  rule expects_yield_exit(owner) do
    yields_on_task(owner: owner)
    enclosing_function(f, owner)
    not process_start(runs: {:runs_function, f})
    call_edge(f, callee)
    enclosing_function(g, callee)
    compares_exit(g)
  end

  rule expects_yield_exit(owner) do
    yields_on_task(owner: owner)
    call_edge(caller, owner)
    enclosing_function(g, caller)
    compares_exit(g)
  end

  @doc """
  The task started at `start` can exit abnormally, which the link carries
  to its caller. A body that only sends and receives (tm_mercury's stop
  task), that runs wholly under a handler taking every class (ash_onetime's
  safe_callback), or that makes one call reporting failure in its result
  (ash_hooks' :inet.gethostbyname/2) cannot. A start whose body is not
  known can.
  """
  relation task_can_fail(start: instr_id)

  rule task_can_fail(start) do
    starts_linked_task(start: start)
    process_start(id: start, runs: runs)
    task_body_fails(f)
    runs = {:runs_function, f}
  end

  rule task_can_fail(start) do
    starts_linked_task(start: start)
    process_start(id: start, runs: runs)
    not runs_defined(runs)
  end

  rule task_can_fail(start) do
    starts_linked_task(start: start)
    not process_start(id: start)
  end

  @doc """
  Code a linked task runs that a raise can escape from: the function the
  task starts on, and the callees of its calls no catch-all covers
  (raise_source).
  """
  relation task_body(func: func_id)

  rule task_body(f) do
    starts_linked_task(start: start)
    process_start(id: start, runs: runs)
    function_def(func: f)
    runs = {:runs_function, f}
  end

  rule task_body(g) do
    task_body(f)
    raise_source(f, {:callee, g})
    function_def(func: g)
  end

  @doc """
  A function of a task's body raises out of itself: an instruction of its
  own, a call through a fun, a library call that may raise, or a call to
  a function of the program that does.
  """
  relation task_body_fails(func: func_id)

  rule task_body_fails(f) do
    task_body(f)
    raise_source(f, {:own_code})
  end

  rule task_body_fails(f) do
    task_body(f)
    raise_source(f, {:dynamic_callee})
  end

  rule task_body_fails(f) do
    task_body(f)
    raise_source(f, {:callee, g})
    not function_def(func: g)
    not raises_nothing(g)
  end

  rule task_body_fails(f) do
    task_body(f)
    raise_source(f, {:callee, g})
    task_body_fails(g)
  end

  rule task_result_defect(owner, start, "yield_linked"), do: yield_on_linked_task(owner, start)

  @doc """
  The linked task's owner is its starting function or the enclosing function of its
  starting closure, allowing collection outside an Enum callback to match the start.
  """
  relation starts_linked_task_in(owner: func_id, start: instr_id)

  rule starts_linked_task_in(owner, start) do
    starts_linked_task(f, start)
    enclosing_function(f, owner)
    not closure_def(closure_func: owner)
  end

  @doc """
  `owner`, or a closure it defines, calls Task.yield or Task.yield_many
  at `site`.
  """
  relation yields_on_task(owner: func_id, site: instr_id)

  rule yields_on_task(owner, id) do
    remote_call(id: id, caller: g, mod: "Task", func: "yield")
    enclosing_function(g, owner)
  end

  rule yields_on_task(owner, id) do
    remote_call(id: id, caller: g, mod: "Task", func: "yield_many")
    enclosing_function(g, owner)
  end

  @doc """
  The caller traps exits at the task start, through a preceding flag set or server
  callback context. A trapping module's client API does not imply its callers trap.
  """
  relation starts_trapping(start: instr_id)

  rule starts_trapping(start) do
    starts_linked_task(f, start)
    flag_set_before(f, start) or (entered_trapping(f) and not cleared_before(start))
  end

  @doc "── Evidence: where a task is yielded ─────────────────────────────────"
  relation task_yield_site(func: func_id, kind: symbol, site: instr_id)
  output task_yield_site

  rule task_yield_site(owner, "yield_linked", id) do
    task_result_defect(func: owner, kind: "yield_linked")
    yields_on_task(owner, id)
  end

  # Linked tasks in library code
  #
  # A linked task can crash its caller; in an exit-trapping caller, even its normal exit
  # leaves an :EXIT message that Task.await does not consume. Check functions running in
  # their callers, including process-module client APIs. Exclude callbacks and
  # same-module code reached on the server's own stack.

  @doc """
  A library function starts a linked task in its caller's process and the program
  collects it, exposing that caller to exits. Answering the task to the caller instead
  (an escape: task_escapes) makes the link part of the explicit API result.
  """
  relation linked_task_in_library(owner: func_id, start: instr_id)

  rule linked_task_in_library(owner, start) do
    starts_linked_task_in(owner, start)
    runs_in_callers(owner)
    process_start(id: start, process: p)
    task_handled(operation: op, process: p)
    task_collect(op)
    not task_escapes(p)
  end

  rule task_result_defect(owner, start, "linked_in_library") do
    linked_task_in_library(owner, start)
  end

  @doc """
  The task starts in the caller's process: its function is library code or a process
  module's client API, outside that module's server stack.
  """
  relation runs_in_callers(func: func_id)

  rule runs_in_callers(func) do
    task_owner(func, mod)
    not behaviour_module(mod)
  end

  rule runs_in_callers(func) do
    task_owner(func, mod)
    process_behaviour_module(mod)
    not server_side(mod, func)
  end

  relation task_owner(func: func_id, mod: module_name)

  rule task_owner(owner, mod) do
    starts_linked_task(func: f)
    enclosing_function(f, owner)
    function_def(func: owner, mod: mod)
  end

  @doc """
  Repeated monitors

  Report sites that can reacquire a monitor for the same process while a prior monitor
  remains live (`again_code`). One-time monitors and tracked relationships released on
  :DOWN are excluded. See docs/analyses/mailbox.md#repeated-live-monitors.
  `how = wait`: a receive can finish without releasing the monitor.
  `how = ended`: a server removes the relationship record while leaving the monitor
  active.
  `how = dropped`: the reference is discarded and no state check prevents
  reacquisition.
  """
  relation monitor_leak(mod: module_name, func: func_id, site: instr_id, how: symbol)
  output monitor_leak

  @doc """
  A monitor wait returns without releasing the monitor, so a later run may monitor the
  same process again.
  """
  relation monitor_kept_by_wait(monitor: instr_id)

  rule monitor_kept_by_wait(monitor) do
    monitor_taken_again(monitor)
    waits_for_down(monitor)
    not reply_wait_unseen(monitor)
  end

  @doc """
  The monitor ends when its reply is received (`alias: :reply_demonitor`), and the
  function that took it has no receive of its own for the monitor's end: the wait is a
  callee's or a closure's, where the walk does not follow whether the reply was taken.
  A wait in the monitoring function is read clause by clause
  (`monitor_released_after`), the reply's clause among them.
  """
  relation reply_wait_unseen(monitor: instr_id)

  rule reply_wait_unseen(s) do
    monitor_option(id: s, func: f, option: "alias", value: "reply_demonitor")
    not receive_takes_down(func: f)
  end

  @doc """
  The server removes a live process from its records without releasing its monitor.
  Registering it again adds another monitor.
  """
  relation monitor_kept_past_record(monitor: instr_id)

  rule monitor_kept_past_record(monitor) do
    monitor_taken_again(monitor)
    drops_record_of(monitor: monitor)
  end

  @doc """
  The monitor reference is discarded without checking for an existing monitor. Repeated
  registrations add monitors for the same process.
  """
  relation monitor_taken_unasked(monitor: instr_id)

  rule monitor_taken_unasked(monitor) do
    monitor_taken_again(monitor)
    throws_ref_away(monitor)
    taken_without_asking_state(monitor)
  end

  rule monitor_leak(mod: mod, func: func, site: monitor, how: "wait") do
    monitor_kept_by_wait(monitor)
    monitor_in(monitor, mod, func)
  end

  rule monitor_leak(mod: mod, func: func, site: monitor, how: "ended") do
    monitor_kept_past_record(monitor)
    monitor_in(monitor, mod, func)
  end

  rule monitor_leak(mod: mod, func: func, site: monitor, how: "dropped") do
    monitor_taken_unasked(monitor)
    monitor_in(monitor, mod, func)
  end

  @doc "The monitor call `monitor` is in `func`, of `mod`."
  relation monitor_in(monitor: instr_id, mod: module_name, func: func_id)

  rule monitor_in(s, m, f) do
    monitor_call(id: s, func: f)
    function_def(func: f, mod: m)
  end

  # Same-process work excluding logging and telemetry. For unhandled_info, any reachable
  # demonitor with :flush can consume the monitor's DOWN.
  instance flush = BackwardSet

  rule flush.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule flush.seed(func), do: demonitor_call(func: func, flush: "flush")

  @doc """
  Repeatable monitor sites

  Require handwritten repeatable code, a site not proven once-only, a target not newly
  started by this run, and no guaranteed release. A monitor whose options are unknown
  (`monitor_option`) is not asked: its end may arrive under another tag, or at a reply.
  """
  relation monitor_taken_again(monitor: instr_id)

  rule monitor_taken_again(s) do
    monitor_call(id: s, func: f)
    function_def(func: f)
    again_code(f)
    not once_site(s, f)
    not library_written(f)
    not starts_its_target(s)
    not released_by_run(s, f)
    not monitor_option(id: s, option: "unknown")
  end

  @doc """
  Every possible origin of the monitored pid starts a new process. Follow
  `monitor_answer` and wrapper `call_origin` rows, excluding lookups and
  already_started payloads. A fresh target on each run cannot accumulate repeated
  monitors on the same process.
  """
  relation starts_its_target(site: instr_id)

  rule starts_its_target(s) do
    monitor_answer(id: s)
    not target_maybe_old(s)
  end

  rule answer_demand(c, f), do: monitor_answer(func: f, call: c)

  @doc """
  The monitored PID may refer to a process this run did not start, including unresolved
  origins, deeply nested payloads or incompletely known call results.
  """
  relation target_maybe_old(site: instr_id)

  rule target_maybe_old(s) do
    monitor_answer(id: s, call: c)
    call_opaque(c)
  end

  rule target_maybe_old(s) do
    monitor_answer(id: s, call: c, depth: k)
    call_origin(site: c, depth: j)
    k + j > 1
  end

  rule target_maybe_old(s) do
    monitor_answer(id: s, call: c)
    call_origin(site: c, origin: o)
    not process_starting_call(o)
  end

  @doc "The call at `site` starts a process and answers it."
  relation process_starting_call(site: instr_id)

  rule process_starting_call(o), do: process_start(id: o)

  rule process_starting_call(o) do
    remote_call(id: o, mod: m, func: name)
    not program_module(m)
    # Named like a start: `start*`, `spawn*`, or a client library's `open`
    # (`:gun.open`).
    matches?(name, "start.*") or matches?(name, "spawn.*") or (name = "open")
  end

  @doc """
  Every return path consumes DOWN or demonitors the reference, or every incoming path
  passes a caller that releases it after the call.
  """
  relation released_by_run(site: instr_id, func: func_id)

  rule released_by_run(s, f) do
    monitor_call(id: s, func: f)
    monitor_released(s)
  end

  rule released_by_run(s, f) do
    monitor_call(id: s, func: f)
    collected_by_callers(f)
  end

  # A closure handing its monitor back to a library call that keeps what it answers
  # (`refs = Enum.map(pids, fn pid -> Process.monitor(pid) end)`): released when, at
  # every such call, the function making it releases what the call answers
  # (`monitor_released_after`, which follows the list into a releasing closure run on
  # every element).
  rule released_by_run(s, g) do
    monitor_call(id: s, func: g)
    hands_back_monitor(s, g)
    element_fun(fun: g, answers: "kept")
    not run_unreleased(g)
  end

  relation hands_back_monitor(site: instr_id, func: func_id)

  rule hands_back_monitor(s, g) do
    monitor_call(id: s, func: g)
    tail_call(s)
  end

  rule hands_back_monitor(s, g) do
    monitor_call(id: s, func: g)
    answers_call(g, s, 0)
  end

  relation run_unreleased(func: func_id)

  rule run_unreleased(g) do
    element_fun(id: c, caller: f, fun: g)
    not monitor_released_after(f, c)
  end

  # Caller-released monitors
  #
  # A live monitor returned to a caller is safe when every entry path includes a call
  # followed by guaranteed collection or demonitoring (`monitor_released_after`). Walk
  # backward over uncovered paths. Exports, uncalled functions, and spawned entries leave
  # it exposed. An uncovered cycle is not sufficient proof: at least one covered entry
  # must exist.
  instance uncollected = BackwardUnguarded

  rule uncollected.seed(g, g), do: monitor_call(func: g)
  rule uncollected.guarded(id), do: monitor_released_after(call: id)

  relation collection_exposed(func: func_id)

  rule collection_exposed(g) do
    uncollected.reaches(f, g)
    api_export(f)
  end

  rule collection_exposed(g) do
    uncollected.reaches(f, g)
    not call_edge(callee: f)
  end

  rule collection_exposed(g) do
    uncollected.reaches(h, g)
    runs_elsewhere(callee: h)
  end

  relation collected_by_callers(func: func_id)

  rule collected_by_callers(g) do
    uncollected.reaches(h, g)
    call_instr(f, h, id)
    monitor_released_after(f, id)
    not collection_exposed(g)
  end

  rule collected_by_callers(g) do
    uncollected.reaches(h, g)
    fun_handed(id: id, caller: f, callee: h)
    monitor_released_after(f, id)
    not collection_exposed(g)
  end

  # Wait exits that retain a monitor
  #
  # A reachable receive accepts :DOWN, but some returning path leaves the monitor active:
  # a timeout, another clause, or a path skipping the receive. If the monitor reference
  # is tail-returned, the wait may belong to the caller, and it does where the caller's
  # receive is marked with the reference the helper bound (receive_marker).
  instance down_wait = BackwardSet

  rule down_wait.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule down_wait.seed(f), do: receive_takes_down(func: f)

  relation waits_for_down(monitor: instr_id)

  rule waits_for_down(s) do
    monitor_call(id: s, func: f)
    down_wait.reaches(f)
  end

  rule waits_for_down(s) do
    monitor_call(id: s, func: f)
    tail_call(s)
    call_edge(g, f)
    not runs_elsewhere(g, f)
    down_wait.reaches(g)
  end

  # The helper's monitor is no tail call where a caller's receive
  # matches the reference: the compiler binds a receive marker to the
  # monitor's answer before it returns, and the caller's receive starts
  # from the mark of what the call into the helper answered
  # (receive_marker). That is the caller waiting for this monitor, and
  # not for another one it holds.
  rule waits_for_down(s) do
    answers_marked_ref(h, s)
    local_call(id: c, caller: g, target: h)
    receive_marker(c, g, "used")
    not runs_elsewhere(g, h)
    down_wait.reaches(g)
  end

  @doc """
  `func` answers the reference of the monitor at `monitor` with a
  receive marker bound to it: the function that takes the monitor and
  binds the marker, or one whose last call is to such a function.
  """
  relation answers_marked_ref(func: func_id, monitor: instr_id)

  rule answers_marked_ref(f, s) do
    monitor_call(id: s, func: f)
    receive_marker(s, f, "bound")
    not receive_marker(s, f, "used")
  end

  rule answers_marked_ref(g, s) do
    answers_marked_ref(f, s)
    local_call(id: c, caller: g, target: f)
    tail_call(c)
  end

  # Discarded references without state checks
  #
  # A repeatable root reaches a dropped-reference monitor without a state-dependent call
  # guarding it. Repeated registration of the same process can add monitors. Whether the
  # protocol actually repeats the pid is unknown, so this is informational.
  instance unasked = BackwardUnguardedSameProcess[target: symbol], guarded: state_decided

  rule unasked.seed(f, s) do
    monitor_ref_dropped(s, f)
    not state_decided(s)
  end

  # A call in a clause that runs once is no way from code that runs again
  # (once_site, Argus.Rules.Clientlib.Runs).
  rule unasked.guarded(c), do: once_site(site: c)

  relation taken_without_asking_state(monitor: symbol)

  rule taken_without_asking_state(s) do
    unasked.reaches(r, s)
    again_root(func: r)
  end

  @doc "The monitor's ref is thrown away (monitor_ref_dropped)."
  relation throws_ref_away(monitor: instr_id), inline: true

  rule throws_ref_away(s), do: monitor_ref_dropped(id: s)

  @doc """
  Stored monitor records

  Identify a returned state field or ETS table containing the monitor reference or
  whole target pid. Follow returned helper results to their callers' storage. Track by
  field or table, not record key. `holds` distinguishes references needed for
  demonitoring from pid-only records; unrelated updated fields do not count.
  """
  relation monitor_record_holding(
             site: instr_id,
             mod: module_name,
             record: symbol,
             holds: monitor_holds
           )

  rule monitor_record_holding(site: s, mod: m, record: k, holds: held) do
    monitor_kept(id: s, func: f, kind: "field", where: k, holds: held)
    function_def(func: f, mod: m)
  end

  rule monitor_record_holding(site: s, mod: m, record: "table " <> t, holds: held) do
    monitor_kept(id: s, func: f, kind: "table", where: x, holds: held)
    ets_operation(id: x, func: f, table_ref: t, kind: "write")
    function_def(func: f, mod: m)
  end

  rule monitor_record_holding(site: s, mod: m, record: k, holds: held) do
    kept_through(site: s, func: g, piece: piece, holds: held)
    answered_at(h, g, c)
    returned_field_from(func: h, key: k, site: c, how: how)
    # The returned field retains the monitor only when it holds the relevant whole
    # result or tuple piece. Unrelated or deeper pieces do not establish retention.
    (how = "whole") or (how = "argument") or (piece != "" and (how = piece)) or
      ((piece = "") and how != "part")

    function_def(func: h, mod: m)
  end

  relation monitor_record(site: instr_id, mod: module_name, record: symbol), inline: true

  rule monitor_record(s, m, k), do: monitor_record_holding(site: s, mod: m, record: k)

  @doc """
  A function returns the monitor's reference or pid, optionally in a known tuple
  element. Follow helpers returning that result; otherwise preserve unknown element
  location.
  """
  relation kept_through(site: instr_id, func: func_id, piece: symbol, holds: monitor_holds)

  rule kept_through(site: s, func: f, piece: p, holds: held) do
    monitor_kept(id: s, func: f, kind: "returned", where: p, holds: held)
  end

  rule kept_through(site: s, func: h, piece: "", holds: held) do
    kept_through(site: s, func: g, holds: held)
    answered_at(h, g, c)
    returns_from(h, c)
  end

  @doc """
  A call returns callee's result directly or through a higher-order consumer whose
  result contains the passed fun's return, such as a fold.
  """
  relation answered_at(func: func_id, callee: func_id, site: instr_id), inline: true

  rule answered_at(h, g, c), do: call_instr(h, g, c)
  rule answered_at(h, g, c), do: fun_handed(id: c, caller: h, callee: g)

  @doc """
  The monitor is acquired only when `store` lacks the target process
  (`acquired_if_absent`). Reacquisition requires removing that process from the checked
  store; dropping another record is insufficient. Without such a check, removing any
  relationship record may allow repeated acquisition.
  """
  relation monitor_asks(site: instr_id, mod: module_name, store: symbol)

  rule monitor_asks(s, m, k) do
    monitored_arg(s, f, j)
    acquired_if_absent(site: s, func: f, store: k, arg: j)
    function_def(func: f, mod: m)
  end

  @doc """
  The argument of the monitor call that names the process:
  `:erlang.monitor/2,3`'s second. `Process.monitor/1,2` compiles to it.
  """
  relation monitored_arg(site: instr_id, func: func_id, arg: number)

  rule monitored_arg(s, f, 1) do
    monitor_call(id: s, func: f)
    remote_call(id: s, caller: f, mod: ":erlang", func: "monitor")
  end

  @doc """
  Stores whose removal permits another monitor: the store checked by registration, or
  every record when registration checks none.
  """
  relation consulted_store(site: instr_id, mod: module_name, store: symbol), prefer: [by: [:site]]

  rule consulted_store(s, m, k), do: monitor_asks(s, m, k)
  rule consulted_store(s, m, k), tier: 1, do: monitor_record(s, m, k)

  @doc """
  A repeatable callback removes a monitor record while its target may live. For fields,
  require the returned field to contain the removal result itself or a part of it, not
  merely depend on it through another call's arguments. Exclude ordinary :DOWN
  removals, but include whole-store clearing even on :DOWN. Resets to nil, undefined,
  or false are handled separately.
  """
  relation record_drop(
             mod: module_name,
             record: symbol,
             func: func_id,
             callback: func_id,
             tag: symbol
           )

  rule record_drop(mod: m, record: k, func: h, callback: h, tag: tag) do
    consulted_store(mod: m, store: k)
    again_root(func: h)
    function_def(func: h, mod: m)
    remote_call(id: x, caller: h, mod: rm, func: op)
    removal_api(rm, op)
    clause_call(x, h, tag)
    not down_clause(h, tag)
    returned_field_from(func: h, key: k, site: x, how: how)
    how != "argument"
  end

  rule record_drop(mod: m, record: k, func: g, callback: h, tag: tag) do
    consulted_store(mod: m, store: k)
    k != "*"
    again_root(func: h)
    function_def(func: h, mod: m)
    call_instr(h, g, c)
    clause_call(c, h, tag)
    not down_clause(h, tag)
    function_def(func: g, mod: m)
    remote_call(id: y, caller: g, mod: rm, func: op)
    removal_api(rm, op)
    returned_field_from(func: g, key: k, site: y, how: how)
    how != "argument"
  end

  rule record_drop(mod: m, record: k, func: h, callback: h, tag: tag) do
    consulted_store(mod: m, store: k)
    again_root(func: h)
    function_def(func: h, mod: m)
    returned_update(func: h, key: k, value: v, tag: tag)
    emptied(v)
  end

  rule record_drop(mod: m, record: "table " <> t, func: h, callback: h, tag: tag) do
    consulted_store(mod: m, store: store)
    store = "table " <> t
    again_root(func: h)
    function_def(func: h, mod: m)
    ets_operation(id: x, func: h, table_ref: t, operation: op)
    ets_removal_operation(op)
    clause_call(x, h, tag)
    not down_clause(h, tag)
  end

  rule record_drop(mod: m, record: "table " <> t, func: g, callback: h, tag: tag) do
    consulted_store(mod: m, store: store)
    store = "table " <> t
    again_root(func: h)
    function_def(func: h, mod: m)
    call_instr(h, g, c)
    clause_call(c, h, tag)
    not down_clause(h, tag)
    function_def(func: g, mod: m)
    ets_operation(func: g, table_ref: t, operation: op)
    ets_removal_operation(op)
  end

  @doc """
  Resetting a consulted field forgets the monitor only if no retained record can
  demonitor it. This holds when it was the sole reference record, or when it held only
  the pid and the reference was discarded. Other retained reference records prevent
  this conclusion.
  """
  relation forgotten_at_reset(site: instr_id, mod: module_name, record: symbol)

  rule forgotten_at_reset(s, m, k) do
    consulted_store(s, m, k)
    monitor_record_holding(site: s, mod: m, record: k, holds: "ref")
    not ref_kept_elsewhere(s, k)
  end

  rule forgotten_at_reset(s, m, k) do
    consulted_store(s, m, k)
    monitor_record_holding(site: s, mod: m, record: k, holds: "pid")
    monitor_ref_dropped(id: s)
  end

  @doc "A record of the monitor at `site` other than `record` holds its ref."
  relation ref_kept_elsewhere(site: instr_id, record: symbol)

  rule ref_kept_elsewhere(s, k) do
    monitor_record_holding(site: s, record: k, holds: "ref")
    monitor_record_holding(site: s, record: other, holds: "ref")
    other != k
  end

  @doc """
  A callback clause or returned helper resets the last monitor record. Exclude resets
  in the monitor's own :DOWN clause because that target has already exited.
  """
  relation reset_forgets(site: instr_id, func: func_id, callback: func_id, tag: symbol)

  rule reset_forgets(site: s, func: h, callback: h, tag: tag) do
    forgotten_at_reset(s, m, k)
    again_root(func: h)
    function_def(func: h, mod: m)
    field_reset(func: h, key: k, tag: tag)
    not down_clause(h, tag)
  end

  rule reset_forgets(site: s, func: g, callback: h, tag: tag) do
    forgotten_at_reset(s, m, k)
    again_root(func: h)
    function_def(func: h, mod: m)
    returns_call(h, g)
    call_instr(h, g, c)
    clause_call(c, h, tag)
    not down_clause(h, tag)
    function_def(func: g, mod: m)
    field_reset(func: g, key: k)
  end

  @doc """
  A DOWN handler clause, identified by its calls or returned state. For gen_statem, use
  :info/:DOWN clause_event facts.
  """
  relation down_clause(func: func_id, tag: symbol)

  rule down_clause(h, ":DOWN"), do: clause_call(func: h, tag: ":DOWN")
  rule down_clause(h, ":DOWN"), do: returned_update(func: h, tag: ":DOWN")
  rule down_clause(h, t), do: clause_event(func: h, tag: t, type: ":info", content: ":DOWN")

  # A monitor taken with `tag: t` ends with a message tagged `t` in place of :DOWN: the
  # clause of its module that takes that tag is its DOWN clause.
  rule down_clause(h, t) do
    down_tag(m, t)
    function_def(func: h, mod: m)
    clause_call(func: h, tag: t)
  end

  rule down_clause(h, t) do
    down_tag(m, t)
    function_def(func: h, mod: m)
    returned_update(func: h, tag: t)
  end

  rule down_clause(h, t) do
    down_tag(m, content)
    function_def(func: h, mod: m)
    clause_event(func: h, tag: t, type: ":info", content: content)
  end

  @doc "A tag a monitor taken in `mod` names for the message of its end (`monitor_option`)."
  relation down_tag(mod: module_name, tag: symbol)

  rule down_tag(m, t) do
    monitor_option(func: f, option: "tag", value: t)
    function_def(func: f, mod: m)
  end

  @doc "A field set to an empty collection: every record in it goes."
  relation emptied(value: symbol)

  facts emptied: [{"%{}"}, {"[]"}, {"\#{}"}]

  # Treat removal as releasing the monitor if its clause or helper demonitors or stops
  # the target process, including supervisor termination and exit signals.
  instance release_reach = BackwardSet

  rule release_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule release_reach.seed(g), do: demonitor_call(func: g)
  rule release_reach.seed(g), do: stop_site(func: g)

  relation stop_site(site: instr_id, func: func_id)

  rule stop_site(x, g), do: supervisor_call(id: x, func: g, operation: "terminate_child")
  rule stop_site(x, g), do: process_signal_var(id: x, func: g, signal: "exit")

  rule stop_site(x, g) do
    remote_call(id: x, caller: g, mod: gm, func: "stop")

    (gm = "GenServer") or (gm = ":gen_server") or (gm = ":gen_statem") or (gm = ":proc_lib") or
      (gm = "Supervisor") or (gm = ":supervisor") or (gm = "DynamicSupervisor") or (gm = "Agent")
  end

  relation clause_releases(callback: func_id, tag: symbol)

  rule clause_releases(h, tag) do
    demonitor_call(id: x, func: h)
    clause_call(x, h, tag)
  end

  rule clause_releases(h, tag) do
    stop_site(x, h)
    clause_call(x, h, tag)
  end

  rule clause_releases(h, tag) do
    call_instr(h, g, c)
    clause_call(c, h, tag)
    release_reach.reaches(g)
  end

  # A closure the clause hands to a call (`for {ref, _} <- entries, do:
  # Process.demonitor(ref)`, an `Enum.each/2`) is run from the clause as a helper is.
  rule clause_releases(h, tag) do
    fun_handed(id: c, caller: h, callee: g)
    clause_call(c, h, tag)
    release_reach.reaches(g)
  end

  @doc """
  A callback or helper drops the consulted store or last monitor record while the
  target may live, without releasing the monitor in that function or clause.
  """
  relation drops_record_of(func: func_id, monitor: instr_id)

  rule drops_record_of(g, s) do
    ends_record_of(site: s, func: g, callback: h, tag: tag)
    not clause_releases(h, tag)
    not release_reach.reaches(g)
    g != h
  end

  rule drops_record_of(h, s) do
    ends_record_of(site: s, func: h, callback: h, tag: tag)
    not clause_releases(h, tag)
  end

  @doc """
  `func`, in `callback`'s clause for `tag`, drops a store the monitor at
  `site` consults (record_drop), or resets a field that forgets it
  (reset_forgets).
  """
  relation ends_record_of(site: instr_id, func: func_id, callback: func_id, tag: symbol)

  rule ends_record_of(site: s, func: g, callback: h, tag: tag) do
    consulted_store(s, m, k)
    record_drop(mod: m, record: k, func: g, callback: h, tag: tag)
  end

  rule ends_record_of(site: s, func: g, callback: h, tag: tag) do
    reset_forgets(site: s, func: g, callback: h, tag: tag)
  end

  @doc """
  Related evidence: record-removal functions (`drop`) and callbacks that repeat the
  acquisition (`runs`). Repetition paths exclude once-only sites; dropped-reference
  paths also exclude state-guarded calls.
  """
  relation monitor_leak_frame(
             mod: module_name,
             site: instr_id,
             how: symbol,
             role: symbol,
             func: func_id
           )

  output monitor_leak_frame

  rule monitor_leak_frame(mod: m, site: s, how: "ended", role: "drop", func: g) do
    monitor_leak(mod: m, site: s, how: "ended")
    drops_record_of(g, s)
  end

  instance again_toward = BackwardUnguardedSameProcess[target: func_id]

  rule again_toward.seed(f, f) do
    monitor_taken_again(s)
    monitor_call(id: s, func: f)
  end

  rule again_toward.guarded(c), do: once_site(site: c)

  rule monitor_leak_frame(mod: m, site: s, how: how, role: "runs", func: r) do
    monitor_leak(mod: m, func: f, site: s, how: how)
    how != "dropped"
    again_toward.reaches(r, f)
    r != f
    again_root(func: r)
  end

  rule monitor_leak_frame(mod: m, site: s, how: "dropped", role: "runs", func: r) do
    monitor_leak(mod: m, func: f, site: s, how: "dropped")
    unasked.reaches(r, s)
    r != f
    again_root(func: r)
  end

  # ══ A message the module sends itself and cannot handle ═════════════
  #
  # The tag a call or cast sends is staged by stage 0 (`call_tag`).

  @doc """
  The module calls or casts its own server with a tag no handler clause accepts, and no
  catch-all exists. The request crashes the server.
  """
  relation unhandled_own_request(request: instr_id, kind: symbol, tag: symbol)

  rule unhandled_own_request(request, kind, tag) do
    sends_own_server(request, kind, tag)
    request_enters(request, kind, handler)
    not has_clause_for(handler, kind, tag)
    not takes_any(handler, kind)
    not open_to_request(handler, kind, request)
  end

  rule reply_defect(
         mod: mod,
         func: sender,
         site: {:nowhere},
         kind: "unhandled_" <> kind,
         tag: tag
       ) do
    unhandled_own_request(request, kind, tag)
    call_tag(id: request, caller: sender, kind: kind, tag: tag)
    function_def(func: sender, mod: mod)
  end

  @doc """
  The call or cast at `request` sends `tag` to its module's own server
  (to_own_server, below).
  """
  relation sends_own_server(request: instr_id, kind: symbol, tag: symbol)

  rule sends_own_server(request, kind, tag) do
    call_tag(id: request, kind: kind, tag: tag)
    to_own_server(id: request)
  end

  @doc """
  A request of `kind` from `request` enters `handler`: the sender's
  module's handle_call/3 for a call, its handle_cast/2 for a cast.
  """
  relation request_enters(request: instr_id, kind: symbol, handler: func_id)

  rule request_enters(request, kind, h) do
    call_tag(id: request, caller: sender, kind: kind)
    function_def(func: sender, mod: mod)
    kind_callback(kind, callback)
    handler(mod, callback, h)
  end

  @doc "Some clause of the handler compares the tag (callback_tag)."
  relation has_clause_for(handler: func_id, kind: symbol, tag: symbol)

  rule has_clause_for(h, kind, tag) do
    kind_callback(kind, callback)
    callback_tag(h, callback, tag)
  end

  @doc "The handler has a catch-all (callback_total)."
  relation takes_any(handler: func_id, kind: symbol)

  rule takes_any(h, kind) do
    kind_callback(kind, callback)
    callback_total(h, callback)
  end

  @doc """
  A clause of the handler takes the request by its shape alone
  (callback_open): tm_mercury's `handle_call(cmd, _, s) when
  is_atom(cmd)` runs every atom the API sends as a command. An open
  `any` clause takes a bare atom and no tuple: its type test may be
  is_atom, and a tuple open clause says so (`tuple`). That `any` is
  also a clause testing is_binary, which takes no atom, errs quiet. A
  tuple open clause takes a tuple of the arity it tests, or of any.
  """
  relation open_to_request(handler: func_id, kind: symbol, request: instr_id)

  rule open_to_request(h, kind, request) do
    call_tag(id: request, kind: kind)
    call_tag_arity(request, 0)
    kind_callback(kind, callback)
    callback_open(func: h, callback: callback, shape: "any")
  end

  rule open_to_request(h, kind, request) do
    call_tag(id: request, kind: kind)
    call_tag_arity(request, n)
    n > 0
    kind_callback(kind, callback)
    callback_open(func: h, callback: callback, shape: "tuple", arity: n)
  end

  rule open_to_request(h, kind, request) do
    call_tag(id: request, kind: kind)
    call_tag_arity(request, n)
    n > 0
    kind_callback(kind, callback)
    callback_open(func: h, callback: callback, shape: "tuple", arity: -1)
  end

  relation kind_callback(kind: symbol, callback: server_handler)

  facts kind_callback: [{"call", "handle_call"}, {"cast", "handle_cast"}]

  relation handler(mod: module_name, callback: server_handler, func: func_id)

  rule handler(mod, "handle_call", func), do: handle_call_function(mod, func)
  rule handler(mod, "handle_cast", func), do: handle_cast_function(mod, func)

  @doc """
  A site targets its module's own server when points-to resolves it there (a target
  only the selective stage's field-insensitive pass resolves, when the site reaches no other
  process), or when the target is unresolved and neither a literal name nor message
  tag identifies another server. Classify each site independently; unrelated calls in the same function do not
  change its target.
  """
  relation to_own_server(mod: module_name, id: instr_id)

  rule to_own_server(mod, id) do
    call_tag(id: id, caller: f, kind: kind)
    function_def(func: f, mod: mod)
    call_site_target(id: id, func: f, api_kind: kind, process: p)
    not approximated_process(p)
    server_process(p, {:mod, mod})
  end

  rule to_own_server(mod, id) do
    call_tag(id: id, caller: f, kind: kind)
    function_def(func: f, mod: mod)
    call_site_target(id: id, func: f, api_kind: kind, process: p)
    approximated_process(p)
    server_process(p, {:mod, mod})
    not targets_elsewhere(id, mod)
  end

  @doc """
  The call or cast at `id` may reach a process that is not one of `mod`'s
  servers.
  """
  relation targets_elsewhere(id: instr_id, mod: module_name)

  rule targets_elsewhere(id, mod) do
    call_tag(id: id, caller: f, kind: kind)
    function_def(func: f, mod: mod)
    call_site_target(id: id, func: f, api_kind: kind, process: q)
    not server_process(q, {:mod, mod})
  end

  rule to_own_server(mod, id) do
    call_tag(id: id, caller: f, kind: kind)
    function_def(func: f, mod: mod)
    not call_site_target(id: id, func: f, api_kind: kind)
    not names_other_server(id)
    not tag_elsewhere(id)
  end

  @doc "A name `mod` registers a process under, as a call's target spells it."
  relation registered_as(mod: module_name, name: module)

  rule registered_as(mod, {:mod, name}) do
    named_process(mod, spelled)
    module_named(spelled, name)
  end

  @doc """
  The literal target names another server, rather than a name registered by the
  caller's own module.
  """
  relation names_other_server(id: instr_id)

  rule names_other_server(id) do
    call_tag(id: id, caller: f, kind: "call")
    sync_call_site(id: id, caller_func: f, callee_mod: callee)
    function_def(func: f, mod: mod)
    callee != {:mod, mod}
    callee != {:dynamic_module}
    not registered_as(mod, callee)
  end

  rule names_other_server(id) do
    call_tag(id: id, caller: f, kind: kind)
    process_call_var(id: id, func: f, api_kind: kind, source: s)
    (s = {:name, n}) or (s = {:literal, n})
    function_def(func: f, mod: mod)
    n != mod
    not named_process(mod, n)
  end

  relation tag_elsewhere(id: instr_id)

  rule tag_elsewhere(id) do
    call_tag(id: id, caller: f, kind: kind, tag: tag)
    tag_handler(other, kind, tag)
    function_def(func: f, mod: mod)
    other != mod
  end

  # ══ A reply that can never be sent ══════════════════════════════════
  #
  # A handle_call/3 that defers its reply (`defers_reply`,
  # Argus.Rules.Clientlib.Replies) has promised the caller one.

  # callback_drops_from identifies a {:noreply, _} return reachable without reading from.
  # That execution has discarded the reply address and cannot reply later.

  @doc """
  A handle_call/3 defers its reply at a return some execution reaches
  without ever reading `from`: nothing can send that reply, and the
  caller waits.
  """
  relation unsendable_reply(func: func_id, return: instr_id)

  rule unsendable_reply(func, return) do
    defers_reply(func: func, id: return)
    callback_drops_from(return, func)
  end

  rule reply_defect(mod: mod, func: func, site: {:at, return}, kind: "dropped_from", tag: "") do
    unsendable_reply(func, return)
    defers_reply(mod, func, return)
  end

  # Not modeled: a stored reply address that is never used. `from` may escape through
  # calls, sends, closures, or ETS to code that replies later. Reporting its absence
  # would require escape analysis beyond `defers_reply`.

  # ══ gen_statem events without a clause ══════════════════════════════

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
  relation timeout_without_clause(mod: module_name, state: symbol, kind: timeout_kind)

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
    inline: true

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
  relation statem_handles_event(mod: module_name, event_type: symbol)

  rule statem_handles_event(mod, type), do: statem_event_clause(mod: mod, event_type: type)
  rule statem_handles_event(mod, "timeout"), do: statem_event_catchall(mod: mod)
  rule statem_handles_event(mod, "state_timeout"), do: statem_event_catchall(mod: mod)
  rule statem_handles_event(mod, "{timeout}"), do: statem_event_catchall(mod: mod)

  # Missing statem replies
  #
  # Find call clauses whose returns neither reply, postpone, nor retain from. The default
  # infinity call timeout can leave callers waiting indefinitely. A state whose every
  # enter call stops the machine handles no call.
  rule reply_defect(mod: mod, func: func, site: {:at, site}, kind: "statem_unreplied", tag: tag) do
    statem_call_unreplied(mod: mod, func: func, site: site, tag: tag)
    not statem_enter_stops(mod, func)
  end

  @doc """
  Messages never received by a spawned process

  Follow sends to process targets and check every receive on their same-process call
  paths. Report literal atoms or tagged tuples only when the process has a receive and
  no clause can accept the message. Exclude processes reaching opaque calls, behaviour
  enter_loop, or hibernate, whose later receives cannot be inspected. Unconsumed
  messages remain queued and are rescanned.
  """
  relation unreceived_message(
             mod: module_name,
             func: func_id,
             site: instr_id,
             message: symbol,
             runs: symbol,
             starter: func_id,
             spawn: instr_id,
             receive: instr_id
           )

  output unreceived_message

  @doc """
  A send targets a spawned function with receives, none accepting the message. Check
  each possible root separately when a spawn has multiple targets.
  """
  relation message_never_received(send: instr_id, spawn: instr_id, runs: runs, message: symbol)

  rule message_never_received(send: send, spawn: spawn, runs: runs, message: message) do
    sends_to_spawned(send: send, spawn: spawn, runs: runs, message: message)
    runs_a_receive(runs)
    not receive_takes(runs, message)
    not receive_takes_anything(runs)
    not receives_out_of_sight(runs)
  end

  rule unreceived_message(
         mod: mod,
         func: func,
         site: send,
         message: message,
         runs: spelled,
         starter: starter,
         spawn: spawn,
         receive: recv
       ) do
    message_never_received(send: send, spawn: spawn, runs: runs, message: message)
    send_target(id: send, func: func, message: message)
    function_def(func: func, mod: mod)
    process_start(id: spawn, func: starter, kind: "spawn", runs: runs)
    process_receive(runs, recv)
    runs_text(runs, spelled)
  end

  @doc """
  The send at `send` sends a literal `message` that points-to
  (`Argus.Rules.Clientlib.Sends`) follows to the process started at `spawn`, running `runs`.
  """
  relation sends_to_spawned(send: instr_id, spawn: instr_id, runs: runs, message: symbol)

  rule sends_to_spawned(send: send, spawn: spawn, runs: runs, message: message) do
    send_target(id: send, message: message, process: p)
    message != "dynamic"
    not approximated_process(p)
    instance(p, b)
    process_start(id: spawn, process: b, kind: "spawn", runs: runs)
  end

  # A target only the field-insensitive pass resolves is a process the send may reach,
  # not one it does: the send counts only when every target is an instance of that one
  # spawn.
  rule sends_to_spawned(send: send, spawn: spawn, runs: runs, message: message) do
    send_target(id: send, message: message, process: p)
    message != "dynamic"
    approximated_process(p)
    instance(p, b)
    process_start(id: spawn, process: b, kind: "spawn", runs: runs)
    not sends_beyond(send, b)
  end

  @doc """
  The send at `send`, one of whose approximated targets is an instance of `base`, may
  reach a process that is not one.
  """
  relation sends_beyond(send: instr_id, base: object)

  rule sends_beyond(send, b) do
    send_target(id: send, process: p)
    approximated_process(p)
    instance(p, b)
    send_target(id: send, process: q)
    not instance(q, b)
  end

  # What the process runs: the spawned function and what it calls in its
  # own process.
  instance spawned_reach = Forward[root: runs]

  rule spawned_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule spawned_reach.root(r, g) do
    sends_to_spawned(runs: r)
    r = {:runs_function, g}
  end

  @doc "A receive the process runs."
  relation process_receive(runs: runs, receive: instr_id)

  rule process_receive(r, id) do
    spawned_reach.reaches(r, g)
    receive_pattern(id: id, func: g)
  end

  relation runs_a_receive(runs: runs), inline: true

  rule runs_a_receive(r), do: process_receive(runs: r)

  @doc "A clause of a receive the process runs takes the message by name."
  relation receive_takes(runs: runs, message: symbol)

  rule receive_takes(r, m) do
    spawned_reach.reaches(r, g)
    receive_pattern(func: g, message: m)
  end

  @doc """
  A clause of a receive the process runs matches anything receive_pattern
  reads as "any" (a variable, a tuple pattern, a guard).
  """
  relation receive_takes_anything(runs: runs)

  rule receive_takes_anything(r), do: receive_takes(r, "any")

  @doc """
  The process runs code whose receives are not the program's to read
  (hides_receives, `Argus.Rules.Clientlib.Receive`).
  """
  relation receives_out_of_sight(runs: runs)

  rule receives_out_of_sight(r) do
    spawned_reach.reaches(r, g)
    hides_receives(g)
  end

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
             message: symbol,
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
             message: symbol,
             source: symbol,
             handler: func_id,
             fallback: fallback
           )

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
  relation unhandled_exit(server: module_name, link: instr_id, message: symbol, handler: func_id)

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
             message: symbol,
             handler: func_id
           )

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
             message: symbol,
             handler: func_id,
             fallback: fallback
           )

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
             message: symbol,
             callback: func_id
           )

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
             message: symbol,
             callback: func_id
           )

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
             message: symbol,
             source: symbol
           )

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
             message: symbol
           ),
           inline: true

  rule left_by_timed_receive(server: m, func: g, receive: r, message: msg) do
    info_message(server: m, func: g, site: r, message: msg, source: "late")
  end

  @doc """
  The exit of a process `func` links to at `link`, in a server that
  traps exits (info_message's source "exit").
  """
  relation trapped_exit(server: module, func: func_id, link: instr_id, message: symbol),
    inline: true

  rule trapped_exit(server: m, func: f, link: id, message: msg) do
    info_message(server: m, func: f, site: id, message: msg, source: "exit")
  end

  @doc """
  A timer `func` arms at `arm` for the server it runs in (info_message's
  source "timer").
  """
  relation timer_to_itself(server: module, func: func_id, arm: instr_id, message: symbol),
    inline: true

  rule timer_to_itself(server: m, func: f, arm: id, message: msg) do
    info_message(server: m, func: f, site: id, message: msg, source: "timer")
  end

  @doc """
  The server takes its messages in handle_info/2: a gen_server-like
  behaviour's, not a gen_statem's.
  """
  relation runs_gen_server(server: module_name)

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
             message: symbol,
             source: symbol
           )

  rule info_message(server: m, func: f, site: id, message: msg, source: "send") do
    send_target(id: id, func: f, message: msg, process: p)
    msg != "dynamic"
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
    msg != "dynamic"
    not send_envelope(id)
    approximated_process(p)
    server_process(p, m)
    not sends_elsewhere(id, m)
  end

  @doc "The send at `id` may reach a process that is not one of `mod`'s servers."
  relation sends_elsewhere(id: instr_id, mod: module)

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

  # Analyze atom messages and tuples with atom tags. Literal values retain their
  # spelling; constructed tuples use process_send_var's {:tag, …} representation.
  rule info_message(server: {:mod, m}, func: f, site: id, message: lit, source: "timer") do
    timer_arm(id: id, func: f, target: "self", message: "bare", literal: lit)
    timer_tag(id: id)
    runs_in_server(m, f)
  end

  rule info_message(
         server: {:mod, m},
         func: f,
         site: id,
         message: "{" <> tag <> ", …}",
         source: "timer"
       ) do
    timer_arm(id: id, func: f, target: "self", message: "dynamic")
    timer_tag(id: id, tag: tag)
    runs_in_server(m, f)
  end

  # A self-directed start_timer sends `{:timeout, ref, msg}`, which an atom :timeout
  # handler does not match. Exclude timers whose messages are consumed by a local wait
  # and cancellation/flush protocol.
  rule info_message(
         server: {:mod, m},
         func: f,
         site: id,
         message: "{:timeout, …}",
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
         message: "{:DOWN, …}",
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
         message: "{" <> tag <> ", …}",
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
  The monitor's end does not arrive as `{:DOWN, …}`, or may not: it was taken with a
  `tag`, or with options that are unknown (`monitor_option`).
  """
  relation retagged(id: instr_id)

  rule retagged(id), do: monitor_option(id: id, option: "tag")
  rule retagged(id), do: monitor_option(id: id, option: "unknown")

  @doc """
  Process and port monitors send DOWN. Treat unknown monitor types as potentially
  either; :time_offset monitors instead send CHANGE.
  """
  relation sends_down(type: symbol)

  facts sends_down: [{"process"}, {"port"}, {"dynamic"}]

  @doc """
  The :DOWN the runtime sends for the monitor at `id`, and the monitor's
  type: a monitor's own, or, for an async_nolink task, a process's.
  """
  relation down_type_at(id: instr_id, type: symbol)

  rule down_type_at(id, t) do
    info_message(site: id, message: "{:DOWN, …}", source: "monitor")
    monitor_type(id, t)
  end

  rule down_type_at(id, "process") do
    info_message(site: id, message: "{:DOWN, …}", source: "task")
  end

  @doc """
  The handler accepts every reason for this monitor's :DOWN, for its type or any type.
  Reference, object, and state restrictions are allowed; reason restrictions leave
  messages unhandled. Unknown monitor types are treated as process monitors.
  """
  relation down_taken(handler: func_id, id: instr_id)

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
  rule info_message(server: {:mod, m}, func: f, site: id, message: "{ref, …}", source: "task") do
    mailbox_writer(id, f, "task_nolink")
    runs_in_server(m, f)
    not library_written(f)
    not nolink_settled(id)
  end

  rule info_message(server: {:mod, m}, func: f, site: id, message: "{:DOWN, …}", source: "task") do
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
  relation nolink_settled(id: instr_id)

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

  relation late_wait(receive: instr_id, func: func_id, message: symbol)

  rule late_wait(r, g, "{ref, …}") do
    receive_start(id: r, caller: g, blocking: 0)
    receive_shape(r, g, "{ref, …}")
    spawn_call(caller: g)
  end

  rule late_wait(r, g, shape) do
    receive_start(id: r, caller: g, blocking: 0)
    receive_shape(r, g, shape)
    shape != "any"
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

  rule info_message(server: {:mod, m}, func: f, site: id, message: "{:EXIT, …}", source: "exit") do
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
  relation node_events(id: instr_id, func: func_id, message: symbol)

  rule node_events(id, f, "{:nodeup, …}") do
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

  rule node_events(id, f, "{:nodedown, …}") do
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

  rule node_events(id, f, "{:nodedown, …}") do
    remote_call(id: id, caller: f, mod: ":erlang", func: "monitor_node")

    call_arg(caller: f, callee: {:mfa, ":erlang", "monitor_node", 2}, arg_pos: 1, value: "true") or
      call_arg(caller: f, callee: {:mfa, ":erlang", "monitor_node", 3}, arg_pos: 1, value: "true")
  end

  rule node_events(id, f, "{:nodedown, …}") do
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
  relation port_opened(id: instr_id, func: func_id), inline: true

  rule port_opened(id, f) do
    remote_call(id: id, caller: f, mod: ":erlang", func: "open_port", arity: 2)
  end

  @doc """
  `func`, a function it calls in its process, or the function a closure of it is
  written in hands a port to another process.
  """
  relation hands_port_off(func: func_id)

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
         message: "{port, {:data, …}}",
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
  relation socket_opened(func: func_id, transport: symbol)

  rule socket_opened(f, t) do
    socket_active(func: f, transport: t)
    (t = "tcp") or (t = "ssl")
  end

  @doc """
  `func`, a function it calls in its process (a helper), or the function a closure of
  it is written in hands a socket to another process.
  """
  relation hands_socket_off(func: func_id)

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
  relation server_holds(server: module_name, transport: symbol)

  rule server_holds(m, t) do
    socket_opened(f, t)
    runs_in_server(m, f)
  end

  relation socket_close(transport: symbol, message: symbol)

  facts socket_close: [{"tcp", "{:tcp_closed, …}"}, {"ssl", "{:ssl_closed, …}"}]

  relation activation_close(func: func_id, site: instr_id, server: module_name, message: symbol)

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
  Match atoms or tuple-head tags using construction with cat, not string parsing. Timer
  messages use timer_tag because literal tuples may be stored as whole terms.
  """
  relation tag_of(message: symbol, tag: symbol)

  rule tag_of(msg, tag) do
    info_message(site: id, message: msg, source: "timer")
    timer_tag(id: id, tag: tag)
  end

  rule tag_of(msg, tag) do
    info_message(message: msg)
    callback_tag(callback: "handle_info", tag: tag)
    msg = tag
  end

  rule tag_of(msg, tag) do
    info_message(message: msg)
    callback_tag(callback: "handle_info", tag: tag)
    msg = "{" <> tag <> ", …}"
  end

  rule tag_of(msg, tag) do
    info_message(message: msg)
    statem_info_tag(tag: tag)
    msg = tag
  end

  rule tag_of(msg, tag) do
    info_message(message: msg)
    statem_info_tag(tag: tag)
    msg = "{" <> tag <> ", …}"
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
  relation server_receives(mod: module_name, message: symbol)

  rule server_receives(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    server_side(m, g)
    receive_pattern(func: g, message: msg)
  end

  rule server_receives(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    server_side(m, g)
    receive_shape(func: g, shape: "any")
  end

  rule server_receives(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    server_side(m, g)
    receive_shape(func: g, shape: "tuple")
    matches?(msg, "[{].*")
  end

  # A clause's shape is `{:tag, …}`, which is how a tuple message is
  # spelled where it was built.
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
    receive_shape(func: g, shape: shape)
    shape = "{" <> tag <> ", …}"
  end

  @doc "Where the message goes instead of a clause of its own."
  relation info_fallback(mod: module_name, message: symbol, handler: func_id, fallback: fallback)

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
  relation info_taken(handler: func_id, message: symbol)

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
    callback_tag_shape(func: h, callback: "handle_info", tag: tag, arity: ar)
  end

  rule info_taken(h, msg) do
    info_fallback(message: msg, handler: h)
    callback_open(func: h, callback: "handle_info", shape: "any")
  end

  # A port's output is told apart by the `{:data, …}` inside it: a clause
  # that compares :data anywhere may take it (`{^port, {:data, line}}`).
  rule info_taken(h, "{port, {:data, …}}") do
    info_fallback(message: "{port, {:data, …}}", handler: h)
    callback_tag(h, "handle_info", ":data")
  end

  rule info_taken(h, msg) do
    info_fallback(message: msg, handler: h)
    matches?(msg, "[{].*")
    callback_open(func: h, callback: "handle_info", shape: "tuple")
  end

  # A tuple of any tag a timed receive waits for.
  rule info_taken(h, "tuple") do
    info_fallback(message: "tuple", handler: h)
    callback_open(func: h, callback: "handle_info", shape: "tuple")
  end

  @doc """
  Match monitor and task DOWN messages by a handler accepting every reason ("reason");
  match other messages by tag or shape ("tag").
  """
  relation taken_by(id: instr_id, message: symbol, how: symbol)

  rule taken_by(id, msg, "reason") do
    down_type_at(id: id)
    info_message(site: id, message: msg)
    msg = "{:DOWN, …}"
  end

  rule taken_by(id, "{:EXIT, …}", "exit") do
    info_message(site: id, message: "{:EXIT, …}", source: "exit")
  end

  rule taken_by(id, msg, "tag") do
    info_message(site: id, message: msg, source: source)

    (source = "send") or (source = "timer") or (source = "socket") or (source = "node") or
      (source = "port") or (source = "late")
  end

  rule taken_by(id, "{ref, …}", "tag") do
    info_message(site: id, message: "{ref, …}", source: "task")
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
  relation taken_at(handler: func_id, id: instr_id, message: symbol)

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
      callback_open(func: h, callback: "handle_info", shape: "tuple", arity: -1) or
      callback_open(func: h, callback: "handle_info", shape: "tuple", arity: 5)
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
      callback_open(func: h, callback: "handle_info", shape: "tuple", arity: -1) or
      callback_open(func: h, callback: "handle_info", shape: "tuple", arity: 3)
  end

  rule taken_at(h, id, "{ref, …}") do
    taken_by(id, "{ref, …}", "tag")
    info_message(server: {:mod, m}, site: id, message: "{ref, …}")
    info_fallback(mod: m, message: "{ref, …}", handler: h)
    callback_ref_head(h, "handle_info")
  end

  @doc """
  Check crashes for ordinary sources; late replies and trapped exits have dedicated
  rules. Dropping/default handlers are checked only for sends, timers, monitors, and
  socket closes.
  """
  relation fallback_judged(source: symbol, fallback: fallback)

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
  relation timer_refused(handler: func_id, id: instr_id)

  rule timer_refused(h, id) do
    timer_tag(id, tag, ar)
    callback_tag_shape(func: h, callback: "handle_info", tag: tag)
    not callback_tag_shape(func: h, callback: "handle_info", tag: tag, arity: ar)
    not callback_tag_shape(func: h, callback: "handle_info", tag: tag, arity: -1)
    not callback_open(func: h, callback: "handle_info")
  end

  @doc """
  Messages sent to gen_statem

  Check :info messages only when no callback accepts their tag or shape and no
  info/event catch-all covers them. A handler in any state suppresses the finding
  because sends may be state-specific. Dropping catch-alls are not classified for state
  machines.
  """
  relation statem_takes(mod: module_name, message: symbol)

  rule statem_takes(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    tag_of(msg, tag)
    statem_info_tag(mod: m, tag: tag)
  end

  rule statem_takes(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    statem_info_open(mod: m, shape: "any")
  end

  rule statem_takes(m, "tuple") do
    info_message(server: {:mod, m}, message: "tuple")
    statem_info_open(mod: m, shape: "tuple")
  end

  rule statem_takes(m, "{port, {:data, …}}") do
    info_message(server: {:mod, m}, message: "{port, {:data, …}}", source: "port")
    statem_info_tag(mod: m, tag: ":data")
  end

  rule statem_takes(m, msg) do
    info_message(server: {:mod, m}, message: msg)
    matches?(msg, "[{].*")
    statem_info_open(mod: m, shape: "tuple")
  end

  @doc """
  A callback of the machine's that crashes on an :info it has no clause
  for: a state function, or handle_event/4.
  """
  relation statem_info_partial(mod: module_name, func: func_id)

  rule statem_info_partial(m, h) do
    statem_process(m)
    statem_event_clause(mod: m, func: h)
    not statem_info_catchall(m, h)
    not statem_event_catchall(m, h)
  end

  # Duplicate periodic timer loops
  #
  # A handle_info clause rearming the same literal message, directly on every path or
  # through a helper it calls, creates a periodic loop: one that may stop when its work
  # runs out still runs while it has some. Another repeatable callback arming or
  # self-sending that message can start an additional loop. A retry, armed again only on
  # an error branch, a second arm that waits while the loop's ref is held, and
  # once-per-incarnation startup paths are excluded.
  # A discarded reference makes cancellation impossible. A stored reference is safe if
  # the second path cancels it first, or the loop cancels it before every rearm; the
  # latter may still leave a stale-message defect. Untracked reference storage is
  # excluded. Reference- or counter-bearing messages are not treated as identical loop
  # ticks.

  relation timer_loop_rearmed(
             mod: module_name,
             message: symbol,
             entry: func_id,
             site: instr_id,
             arm_site: instr_id,
             loop_site: instr_id,
             keeps: symbol
           )

  output timer_loop_rearmed

  @doc """
  A repeatable second arm duplicates a periodic loop whose reference is discarded.
  `site` anchors the callback path; `arm` and `loop_arm` identify the competing timer
  operations.
  """
  relation unstoppable_loop_armed_again(
             mod: module_name,
             message: symbol,
             entry: func_id,
             site: instr_id,
             arm: instr_id,
             loop_arm: instr_id
           )

  rule unstoppable_loop_armed_again(
         mod: mod,
         message: message,
         entry: entry,
         site: site,
         arm: arm,
         loop_arm: loop_arm
       ) do
    second_arm(mod: mod, literal: message, entry: entry, site: site, arm_site: arm)
    loop_drops_ref(mod, message, loop_arm)
  end

  @doc """
  Another path arms a periodic message while the loop's stored timer is pending,
  without cancelling it. This starts a second timer chain.
  """
  relation kept_loop_armed_again(
             mod: module_name,
             message: symbol,
             entry: func_id,
             site: instr_id,
             arm: instr_id,
             loop_arm: instr_id,
             key: symbol
           )

  rule kept_loop_armed_again(
         mod: mod,
         message: message,
         entry: entry,
         site: site,
         arm: arm,
         loop_arm: loop_arm,
         key: key
       ) do
    second_arm(mod: mod, literal: message, entry: entry, site: site, arm_site: arm)
    loop_keeps_ref_under(mod: mod, literal: message, site: loop_arm, key: key)
    not loop_drops_ref(mod: mod, literal: message)
    not idempotent_loop(mod, message, key)
    not cancels_before(entry, site, key)
    not arms_when_empty(entry, site, key)
  end

  rule timer_loop_rearmed(
         mod: mod,
         message: message,
         entry: entry,
         site: site,
         arm_site: arm,
         loop_site: loop_arm,
         keeps: ""
       ) do
    unstoppable_loop_armed_again(
      mod: mod,
      message: message,
      entry: entry,
      site: site,
      arm: arm,
      loop_arm: loop_arm
    )
  end

  rule timer_loop_rearmed(
         mod: mod,
         message: message,
         entry: entry,
         site: site,
         arm_site: arm,
         loop_site: loop_arm,
         keeps: key
       ) do
    kept_loop_armed_again(
      mod: mod,
      message: message,
      entry: entry,
      site: site,
      arm: arm,
      loop_arm: loop_arm,
      key: key
    )
  end

  @doc """
  Loop behaviours that handle info in handle_info/2, including GenServer, GenStage,
  Channel, LiveView and gen_server2. Exclude gen_statem's state-function handlers.
  """
  relation looping_server(mod: module_name, handler: func_id)

  rule looping_server(mod, h) do
    otp_callback(func: h, mod: mod, callback: "handle_info", behaviour: b)
    callback_function(mod, "handle_info", h)
    b != "GenStateMachine"
    b != "Supervisor"
  end

  @doc """
  A self-timer's literal message and callback tag, resolved at the site or from caller
  arguments. Caller-supplied atom messages use the atom as tag.
  """
  relation self_arm_tag(site: instr_id, func: func_id, literal: symbol, tag: symbol)

  rule self_arm_tag(site: a, func: f, literal: lit, tag: tag) do
    armed_literal(site: a, func: f, target: "self", message: lit)
    timer_tag(id: a, tag: tag)
  end

  rule self_arm_tag(site: a, func: f, literal: lit, tag: lit) do
    armed_literal(site: a, func: f, target: "self", message: lit)
    not timer_tag(id: a)
    not matches?(lit, "[{].*")
  end

  @doc "A literal message some timer of the module's arms for its own process."
  relation self_timer_tag(mod: module_name, tag: symbol)

  rule self_timer_tag(mod, tag) do
    self_arm_tag(func: f, tag: tag)
    function_def(func: f, mod: mod)
  end

  # What a call the clause of handle_info/2 for `tag` makes on every path
  # runs in the module, along calls not made only on an error branch. A
  # helper may arm behind a branch: a loop that stops when its work runs
  # out (sequin's producer, armed again only while demand remains) runs
  # while it has work, and a second arm then starts a chain beside it. An
  # arm reached only once a call failed (`{:error, _} -> retry(state)`) is
  # a retry, armed again only while the work keeps failing
  # (attesto_phoenix's signal sweeper, astarte's reconnect).
  instance tick_path = Forward[root: symbol]

  rule tick_path.edge(f, g) do
    same_module_own_stack_edge(f, g)
    not off_working_path(f, g)
  end

  rule tick_path.root(c, g) do
    looping_server(mod, h)
    info_clause_always(c, h, tag)
    self_timer_tag(mod, tag)
    call_instr(h, g, c)
    not error_branch_call(c, h)
  end

  # A call of a looping server's function that is made only on an error
  # branch: the tick's path does not follow it.
  relation off_working_path(func: func_id, callee: func_id)

  rule off_working_path(g, h) do
    looping_server(mod: mod)
    function_def(func: g, mod: mod)
    call_edge(g, h)
    not working_call(g, h)
  end

  @doc "`func` calls `callee` somewhere off an error branch (error_branch_call)."
  relation working_call(func: func_id, callee: func_id)

  rule working_call(g, h) do
    call_instr(g, h, c)
    not error_branch_call(c, g)
  end

  @doc """
  A periodic rearm for lit in its handle_info clause: on every continuing path of the
  clause itself, or in a helper the clause's calls reach, where the arm is unconditional.
  `via` identifies the clause's call.
  """
  relation loop_arm(
             mod: module_name,
             literal: symbol,
             site: instr_id,
             func: func_id,
             via: instr_id
           )

  rule loop_arm(mod: mod, literal: lit, site: a, func: h, via: a) do
    looping_server(mod, h)
    self_arm_tag(site: a, func: h, literal: lit, tag: tag)
    info_clause_always(a, h, tag)
  end

  rule loop_arm(mod: mod, literal: lit, site: a, func: f, via: c) do
    looping_server(mod, h)
    info_clause_always(c, h, tag)
    tick_path.reaches(c, f)
    self_arm_tag(site: a, func: f, literal: lit, tag: tag)
    not conditional_call(a)
  end

  @doc "The clause the loop runs in: of the handler, for the loop's tag."
  relation tick_clause(id: instr_id, handler: func_id, literal: symbol)

  rule tick_clause(id, h, lit) do
    loop_arm(mod: mod, literal: lit, site: a)
    self_arm_tag(site: a, literal: lit, tag: tag)
    looping_server(mod, h)
    clause_call(id, h, tag)
  end

  @doc """
  Callbacks that may run repeatedly, including handle_continue/2. Exclude startup
  callbacks and individual sites classified once_site.
  """
  relation rearm_entry(mod: module_name, entry: func_id)

  rule rearm_entry(mod, e) do
    looping_server(mod: mod)
    again_root(e, "callback")
    function_def(func: e, mod: mod)
  end

  @doc """
  `site` sends literal lit to self by timer or send. Constructed tuple messages use
  {:tag, …}, which does not equal a full literal.
  """
  relation self_arm(site: instr_id, func: func_id, literal: symbol), inline: true

  rule self_arm(b, g, lit), do: armed_literal(site: b, func: g, target: "self", message: lit)
  rule self_arm(b, g, lit), do: process_send_var(id: b, func: g, message: lit, source: {:self})

  # Follow same-module, same-process callback work without re-entering handle_info
  # wholesale. Calls forwarding the loop's literal message are checked separately as
  # explicit dispatch to that clause.
  instance arm_path = Forward[root: symbol]

  rule arm_path.edge(f, g) do
    same_module_own_stack_edge(f, g)
    not looping_server(handler: g)
  end

  rule arm_path.root(c, g) do
    loop_arm(mod: mod)
    rearm_entry(mod, e)
    call_instr(e, g, c)
    not looping_server(mod, g)
  end

  @doc """
  A second arm outside the loop's own clause and once-only sites. Anchor at the
  repeatable callback's direct arm or call leading to arm_site.
  """
  relation second_arm(
             mod: module_name,
             literal: symbol,
             entry: func_id,
             site: instr_id,
             func: func_id,
             arm_site: instr_id
           )

  rule second_arm(mod: mod, literal: lit, entry: e, site: b, func: e, arm_site: b) do
    loop_arm(mod: mod, literal: lit)
    rearm_entry(mod, e)
    self_arm(b, e, lit)
    not tick_clause(b, e, lit)
    not once_site(b, e)
  end

  rule second_arm(mod: mod, literal: lit, entry: e, site: c, func: g, arm_site: b) do
    loop_arm(mod: mod, literal: lit)
    rearm_entry(mod, e)
    path_arm(entry: e, call: c, func: g, arm: b, literal: lit)
    not tick_clause(c, e, lit)
    not once_site(c, e)
  end

  @doc """
  What the arm at `arm` in `func`, reached from the callback's call `call`, sends on
  that path: the literal it names, or, for an arm sending its parameter, a literal a
  function on the path spells for it (param_origin). A helper its callers arm with
  several messages arms, on one path, the one that path hands it (nebulex's
  start_timer/3, armed with :heartbeat by a reset and with :cleanup by the cleanup).
  """
  relation path_arm(entry: func_id, call: instr_id, func: func_id, arm: instr_id, literal: symbol)

  rule path_arm(entry: e, call: c, func: g, arm: b, literal: lit) do
    rearm_entry(entry: e)
    call_instr(func: e, id: c)
    arm_path.reaches(c, g)
    self_arm(b, g, lit)
    not arms_from_param(id: b, func: g)
  end

  rule path_arm(entry: e, call: c, func: g, arm: b, literal: lit) do
    rearm_entry(entry: e)
    call_instr(func: e, id: c)
    arm_path.reaches(c, g)
    arms_from_param(b, g, p)
    self_arm(b, g, lit)
    param_origin(func: g, pos: p, caller: s, value: lit)
    (s = e) or arm_path.reaches(c, s)
  end

  # A callback explicitly invokes the loop's handle_info clause with its message.
  # Recursive entry from the loop itself also adds an arm beside its ordinary rearm.
  rule second_arm(mod: mod, literal: lit, entry: e, site: c, func: f, arm_site: a) do
    loop_arm(mod: mod, literal: lit, site: a, func: f)
    looping_server(mod, h)
    rearm_entry(mod, e)
    call_instr(e, h, c)
    call_arg(caller: e, callee: h, arg_pos: 0, value: lit)
    not once_site(c, e)
  end

  @doc """
  The loop either discards its timer reference or retains it under a state key,
  directly or through a caller (timer_key).
  """
  relation loop_drops_ref(mod: module_name, literal: symbol, site: instr_id)

  rule loop_drops_ref(mod, lit, a) do
    loop_arm(mod: mod, literal: lit, site: a, func: f)
    timer_ref(id: a, func: f, flow: "discarded")
  end

  # Armed in a helper that returns the ref, which the loop's clause, or a
  # function the clause runs, drops (timer_dropped): ant's
  # `schedule_check(ms)`, xandra's `schedule_refresh_topology(t)`.
  rule loop_drops_ref(mod, lit, a) do
    loop_arm(mod: mod, literal: lit, site: a, func: f, via: via)
    timer_ref(id: a, func: f, flow: "returned")
    timer_dropped(site: via)
  end

  rule loop_drops_ref(mod, lit, a) do
    loop_arm(mod: mod, literal: lit, site: a, func: f, via: via)
    timer_ref(id: a, func: f, flow: "returned")
    timer_dropped(func: g, callee: f)
    tick_path.reaches(via, g)
  end

  @doc """
  The re-arm stores its reference under key. If any arm discards the reference,
  unstoppable_loop_armed_again reports it instead to avoid duplicates.
  """
  relation loop_keeps_ref_under(mod: module_name, literal: symbol, site: instr_id, key: symbol)

  rule loop_keeps_ref_under(mod: mod, literal: lit, site: a, key: key) do
    loop_arm(mod: mod, literal: lit, site: a, func: f)
    timer_ref(id: a, func: f, flow: "stored", key: key)
  end

  rule loop_keeps_ref_under(mod: mod, literal: lit, site: a, key: key) do
    loop_arm(mod: mod, literal: lit, site: a, func: f)
    timer_ref(id: a, func: f, flow: "returned")
    returns_to_key(f, key)
  end

  @doc """
  `site` cancels the timer stored under key, directly or through a helper receiving
  that field.
  """
  relation cancels_param(func: func_id, pos: number)

  rule cancels_param(g, pos), do: timer_cancel(func: g, ref: {:param, pos})

  rule cancels_param(g, pos) do
    call_arg_forward(caller: g, callee: h, arg_pos: hpos, forward_pos: pos)
    cancels_param(h, hpos)
  end

  relation cancel_call(func: func_id, site: instr_id, key: symbol)

  rule cancel_call(f, s, key), do: timer_cancel(id: s, func: f, ref: {:field, key})

  rule cancel_call(f, s, key) do
    call_arg_field(caller: f, callee: g, arg_pos: pos, key: key)
    cancels_param(g, pos)
    call_instr(f, g, s)
  end

  # A one-level same-module helper that directly reads and cancels the field. Do not
  # infer cancellation from arbitrary deeper calls, which may belong to another clause.
  rule cancel_call(f, s, key), do: helper_cancels_field(caller: f, site: s, key: key)

  @doc """
  Call sites share a clause tag, or both lack one. Untagged map/struct clauses are
  merged, so cancellation in one can suppress an arm in another. Periodic loop clauses
  have known tags.
  """
  relation has_clause(site: instr_id)

  rule has_clause(s), do: clause_call(id: s)

  @doc "Inline so consumers restrict the pair to a cancellation and an arming site."
  relation same_clause(func: func_id, first: instr_id, then: instr_id)

  rule same_clause(f, s, t) do
    clause_call(s, f, tag)
    clause_call(t, f, tag)
  end

  rule same_clause(f, s, t) do
    cancel_call(func: f, site: s)
    second_arm(entry: f, site: t)
    not has_clause(s)
    not has_clause(t)
  end

  @doc """
  The loop cancels its stored timer before re-arming, merging duplicate chains at the
  next tick. Recognize cancellation in the tag's clause or re-arming function.
  """
  relation idempotent_loop(mod: module_name, literal: symbol, key: symbol)

  rule idempotent_loop(mod, lit, key) do
    loop_keeps_ref_under(mod: mod, literal: lit, site: a, key: key)
    loop_arm(mod: mod, literal: lit, site: a, func: f)
    cancel_call(func: f, key: key)
    not looping_server(mod, f)
  end

  rule idempotent_loop(mod, lit, key) do
    loop_keeps_ref_under(mod: mod, literal: lit, site: a, key: key)
    loop_arm(mod: mod, literal: lit, site: a, via: via)
    looping_server(mod, h)
    cancel_call(h, s, key)
    same_clause(h, s, via)
  end

  @doc """
  The second path cancels the loop's kept timer before it arms: in the
  callback's clause that arms, or in the function holding the arm.
  """
  relation cancels_before(entry: func_id, site: instr_id, key: symbol)

  rule cancels_before(e, c, key) do
    second_arm(entry: e, site: c, func: g)
    cancel_call(e, s, key)
    same_clause(e, s, c)
    not cancels_in_arming(e, s, g)
  end

  @doc """
  The called function both cancels and arms timers. Those operations may be on separate
  branches, so evaluate the call as an arming path.
  """
  relation cancels_in_arming(func: func_id, site: instr_id, arm: func_id)

  rule cancels_in_arming(e, s, g) do
    helper_cancels_field(caller: e, site: s, cancel: cancel)
    timer_cancel(id: cancel, func: g)
  end

  # The function holding the arm cancels on every path through it: a
  # cancel on another branch than the arm is none of the arm's.
  rule cancels_before(e, c, key) do
    second_arm(entry: e, site: c, func: g)
    g != e
    cancel_call(g, s, key)
    not conditional_call(s)
  end

  @doc """
  Suppress a second arm when its function, its callback or the helper the callback
  calls toward it tests the stored reference field for nil/undefined or for a held
  reference, doing nothing while one is held (field_nil_test). The branch containing
  the arm is not checked, so this may over-suppress.
  """
  relation arms_when_empty(entry: func_id, site: instr_id, key: symbol)

  rule arms_when_empty(e, c, key) do
    second_arm(entry: e, site: c, func: g)
    loop_keeps_ref_under(key: key)
    field_nil_test(g, key)
  end

  rule arms_when_empty(e, c, key) do
    second_arm(entry: e, site: c)
    loop_keeps_ref_under(key: key)
    field_nil_test(e, key)
  end

  rule arms_when_empty(e, c, key) do
    second_arm(entry: e, site: c)
    loop_keeps_ref_under(key: key)
    call_instr(e, h, c)
    field_nil_test(h, key)
  end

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
  relation registered_on_static_render(entry: func_id, registration: instr_id)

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
  relation runs_on_static_render(entry: func_id), inline: true

  rule runs_on_static_render(e), do: static_render_callback(func: e)

  @doc """
  The call at `registration` registers the process for later messages
  (process_registration).
  """
  relation registers_process(registration: instr_id), inline: true

  rule registers_process(id), do: process_registration(site: id)

  @doc """
  `entry` reaches the registration in its own process along calls not on
  a true arm of connected?/1 (render_reach).
  """
  relation reaches_unconnected(entry: func_id, registration: symbol), inline: true

  rule reaches_unconnected(e, id), do: render_reach.reaches(e, id)

  relation process_registration(site: instr_id, func: func_id, kind: symbol), inline: true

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
  relation subscribes_again(entry: func_id, subscription: instr_id)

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
  relation callback_runs_again(entry: func_id), inline: true

  rule callback_runs_again(e), do: again_root(e, "callback")

  @doc "The call at `subscription` subscribes (subscription_call)."
  relation subscribes(subscription: instr_id)

  rule subscribes(id), do: subscription_call(site: id, operation: "subscribe")

  @doc """
  `entry` reaches the subscription on its own stack without crossing a once-only site
  or state-dependent call. See repeat_reach.
  """
  relation reached_every_run(entry: func_id, subscription: symbol), inline: true

  rule reached_every_run(e, id), do: repeat_reach.reaches(e, id)

  instance subscription_reach = Backward[target: symbol], edge: own_stack_edge

  rule subscription_reach.seed(f, id), do: subscription_call(site: id, func: f)

  relation entry_unsubscribes(entry: func_id)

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
  relation subscription_decided(site: instr_id)

  rule subscription_decided(s) do
    state_decided(s)
    not state_gate(site: s)
  end

  relation state_param(func: func_id, pos: number)

  rule state_param(e, a - 1) do
    again_root(e, "callback")
    function_def(func: e, arity: a)
  end

  rule state_param(g, k) do
    state_param(f, j)
    call_arg_forward(caller: f, callee: g, arg_pos: k, forward_pos: j)
  end

  relation state_decided(site: instr_id)

  rule state_decided(s) do
    param_decided(s, f, k)
    state_param(f, k)
  end
end
