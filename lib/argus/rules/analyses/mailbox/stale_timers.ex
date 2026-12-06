defmodule Argus.Rules.Analyses.Mailbox.StaleTimers do
  @moduledoc """
  Cancelled timers with stale messages

  Cancellation does not remove an already delivered message. Rearming a timer with the
  same bare message can make the stale message trigger the new action. Reference-tagged
  messages and matching flushes avoid this ambiguity; teardown-only cancellations do
  not rearm.
  Pair arms and cancellations through the state key holding the reference, following
  returned references and wrapper parameters. A flush must accept the armed message or
  any message and run after cancellation on the relevant same-process path.
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Mailbox.Shared

  @doc "The map key the ref armed in `a` ends up under."
  relation timer_key(arm: func_id, key: symbol), private: true

  rule timer_key(a, key), do: timer_ref(func: a, flow: "stored", key: key)

  rule timer_key(a, key) do
    timer_ref(func: a, flow: "returned")
    returns_to_key(a, key)
  end

  @doc """
  A literal message in a timer targeting self, supplied directly or through a caller's
  argument.
  """
  relation armed_message(arm: func_id, message: symbol), inline: true, private: true

  rule armed_message(a, lit), do: armed_literal(func: a, target: "self", message: lit)

  @doc """
  The message associated with the timer reference stored under `key`. Resolve parameter
  messages through the calls that store the reference, keeping different keys distinct
  even when they share an arming helper. If the arming function stores the reference
  itself, use literals from its callers.
  """
  relation stored_message(key: symbol, arm: func_id, message: symbol), private: true

  rule stored_message(key, a, lit) do
    timer_key(a, key)
    timer_arm(func: a, target: "self", message: {:literal, lit})
  end

  rule stored_message(key, a, lit) do
    timer_ref(func: a, flow: "stored", key: key)
    timer_arm(func: a, target: "self", message: {:param, _})
    armed_message(a, lit)
  end

  rule stored_message(key, a, lit) do
    timer_ref(func: a, flow: "returned")
    timer_arm(func: a, target: "self", message: {:param, pos})
    timer_store(f, key, callee)
    literal_toward(from: f, callee: callee, to: a, pos: pos, literal: lit)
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
             pos: number,
             literal: symbol
           ),
           private: true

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
  relation handed_toward(func: func_id, pos: number, to: func_id, to_pos: number), private: true

  rule handed_toward(func: w, pos: wp, to: a, to_pos: p) do
    timer_arm(func: a, target: "self", message: {:param, _})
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
  relation spelled_toward(func: func_id, to: func_id, pos: number, literal: symbol), private: true

  rule spelled_toward(func: w, to: a, pos: p, literal: lit) do
    timer_arm(func: a, target: "self", message: {:param, _})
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
  relation cancel_site(cancel: func_id, key: symbol, id: instr_id), private: true

  rule cancel_site(c, key, id), do: timer_cancel(id: id, func: c, ref: {:field, key})

  rule cancel_site(c, key, id) do
    timer_cancel(id: id, func: c, ref: {:param, pos})
    param_field(c, pos, key)
  end

  @doc """
  Cancellations exempt from stale-message checks:
  - terminate/2 and exclusively called helpers, through at most one additional helper
  level. Uncalled helpers do not qualify.
  - handle_info clauses processing the timer's own literal message, which has already
  arrived.
  """
  relation terminate_helper(func: func_id), private: true
  relation called_outside_terminate(func: func_id), private: true

  rule called_outside_terminate(g) do
    call_edge(f, g)
    not terminate_callback(func: f)
  end

  rule terminate_helper(g) do
    call_edge(f, g)
    terminate_callback(func: f)
    not called_outside_terminate(g)
  end

  relation terminate_helper2(func: func_id), private: true
  relation called_outside_terminate2(func: func_id), private: true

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

  relation runs_only_on_the_way_out(func: func_id), private: true

  rule runs_only_on_the_way_out(c), do: terminate_callback(func: c)
  rule runs_only_on_the_way_out(c), do: terminate_helper2(c)

  @doc """
  The cancel is in the handle_info/2 clause of the timer's own message:
  the message is the one being handled, not one left behind.
  """
  relation handles_that_message(cancel: instr_id, message: symbol), inline: true, private: true

  rule handles_that_message(cancel, msg), do: cancel_clause(id: cancel, message: msg)

  # ── A timer kept in a local ──

  @doc """
  A repeatable function cancels a locally retained timer without flushing its old
  message. `cancel` and `arm` identify the operations; output function columns identify
  their common owner.
  """
  relation local_cancel_without_flush(cancel: instr_id, arm: instr_id, message: symbol),
    private: true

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
  relation init_cancel_without_flush(cancel: instr_id, arm: instr_id, message: symbol),
    private: true

  rule init_cancel_without_flush(cancel, arm, message) do
    cancels_timer_kept_in_local(cancel, arm)
    carries_message(arm, message)
    cancelled_in_init(cancel)
    server_has_clause_for(cancel, arm)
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
  relation cancels_timer_kept_in_local(cancel: instr_id, arm: instr_id), private: true

  rule cancels_timer_kept_in_local(cancel, arm) do
    timer_cancel(id: cancel, func: c, ref: {:local, arm})
    timer_arm(id: arm, func: c, target: "self")
  end

  @doc """
  The timer armed at `arm` carries the literal `message` (armed_literal,
  `Argus.Rules.Clientlib.TimerFlush`).
  """
  relation carries_message(arm: instr_id, message: symbol), inline: true, private: true

  rule carries_message(arm, lit), do: armed_literal(site: arm, target: "self", message: lit)

  @doc """
  init/1 runs once, so its cancelled watchdog cannot affect another init run. Its
  message is handled or dropped normally after initialization.
  """
  relation cancelled_in_init(cancel: instr_id), private: true

  rule cancelled_in_init(cancel) do
    timer_cancel(id: cancel, func: c)
    is_init(c)
  end

  @doc """
  The module of the cancel has a handle_info/2 whose clauses compare the tag of
  the message the timer at `arm` carries (callback_tag): the atom, or a tuple's
  first element. A clause takes `{:watchdog, _}` by `:watchdog`, which the
  message's whole text never equals.
  """
  relation server_has_clause_for(cancel: instr_id, arm: instr_id), private: true

  rule server_has_clause_for(cancel, arm) do
    timer_cancel(id: cancel, func: c)
    in_module(c, mod)
    callback_function(mod, "handle_info", h)
    self_arm_tag(site: arm, tag: tag)
    callback_tag(h, "handle_info", tag)
  end

  # ── A timer kept under a state key ──

  @doc """
  A timer reference stored under one key is cancelled and rearmed without a matching
  flush. The key pairs sites; the message identifies what must be removed.
  """
  relation cancel_without_flush(cancel: instr_id, rearm: instr_id, key: symbol, message: symbol),
    private: true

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
           ),
           private: true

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
           ),
           private: true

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
  relation cancel_off_test(mod: module_name, key: symbol), private: true

  rule cancel_off_test(mod, key) do
    timer_pair(mod: mod, key: key, cancel_site: cancel_site)
    not site_under_test(cancel_site)
  end

  @doc "Some arm of the ranked rows runs outside the tests."
  relation arm_off_test(mod: module_name, key: symbol), private: true

  rule arm_off_test(mod, key) do
    timer_ranked(mod: mod, key: key, arm_site: arm_site)
    not site_under_test(arm_site)
  end

  @doc """
  A cancel or arm site whose function runs only under test, or is a
  callback every request for which comes from code that does.
  """
  relation site_under_test(site: instr_id), private: true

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
  relation requested_only_under_test(callback: func_id), private: true
  relation requested_outside_tests(callback: func_id), private: true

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
  relation cancels_timer_kept_under(cancel: instr_id, key: symbol), inline: true, private: true

  rule cancels_timer_kept_under(cancel, key), do: cancel_site(key: key, id: cancel)

  @doc """
  A rearm storing its reference under key and carrying message. Require that it can
  follow cancellation; an init-only arm followed by a later cancellation merely stops
  the timer.
  """
  relation rearms_timer_kept_under(rearm: instr_id, key: symbol, message: symbol),
    inline: true,
    private: true

  rule rearms_timer_kept_under(rearm, key, msg) do
    rearm_site(arm_site: rearm, key: key, message: msg)
  end

  @doc """
  The send_after at `arm_site` in `arm` keeps its ref under `key`, and
  the timer carries `message`; an arm in init/1 does not re-arm.
  """
  relation rearm_site(arm_site: instr_id, arm: func_id, key: symbol, message: symbol),
    private: true

  rule rearm_site(arm_site: arm_site, arm: a, key: key, message: msg) do
    stored_message(key, a, msg)
    timer_arm(id: arm_site, func: a, target: "self")
    in_module(a, mod)
    not init_function(mod, a)
  end

  @doc "The functions holding the cancel and the arm are in one module."
  relation in_same_module(cancel: instr_id, arm: instr_id), private: true

  rule in_same_module(cancel, arm) do
    cancel_site(cancel: c, id: cancel)
    rearm_site(arm_site: arm, arm: a)
    in_module(c, mod)
    in_module(a, mod)
  end

  @doc "The cancel is in terminate/2, or a helper only it runs."
  relation cancelled_on_the_way_out(cancel: instr_id), private: true

  rule cancelled_on_the_way_out(cancel) do
    timer_cancel(id: cancel, func: c)
    runs_only_on_the_way_out(c)
  end

  @doc """
  The old message is consumed by a post-cancel flush or is the message currently
  handled by the cancelling handle_info clause.
  """
  relation takes_old_message(cancel: instr_id, message: symbol), private: true

  rule takes_old_message(cancel, msg), do: flushes_after_cancel(cancel, msg)
  rule takes_old_message(cancel, msg), do: handles_that_message(cancel, msg)

  @doc """
  A matching or catch-all receive after cancellation, in the cancelling function, a
  same-process helper, or the caller after invoking a cancellation helper. `runs_after`
  must connect the sites; an earlier receive or unrelated clause does not flush this
  cancellation.
  """
  relation flushes_after_cancel(cancel: instr_id, message: symbol), private: true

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

  relation unflushed_caller(cancel: instr_id, message: symbol), private: true

  # A function that only passes the reference on is no caller to ask:
  # the flush is its own callers' to make, after it returns, and each of
  # them is asked.
  rule unflushed_caller(cancel, msg) do
    helper_cancel(cancel, g, site)
    not ref_param(cancel, g, _)
    not runs_only_on_the_way_out(g)
    armed_message(message: msg)
    not flushes_after(site, msg)
  end

  @doc """
  A matching receive follows site, locally or in a helper called later on the same
  process stack.
  """
  relation flushes_after(site: instr_id, message: symbol), private: true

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
  relation takes_message(receive: instr_id, message: symbol), private: true

  rule takes_message(recv, msg), do: receive_pattern(id: recv, message: {:atom, msg})

  rule takes_message(recv, msg) do
    receive_pattern(id: recv, message: {:any})
    armed_message(message: msg)
  end

  @doc """
  The call executes h on the caller's stack, directly or through a passed closure.
  Exclude detached work and side_call paths.
  """
  relation calls_in_process(call: instr_id, callee: func_id), private: true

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
  relation flushes_in(func: func_id, message: symbol), private: true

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
  relation helper_cancel(cancel: instr_id, func: func_id, site: instr_id),
    inline: true,
    private: true

  rule helper_cancel(cancel, g, site), do: hands_down_ref(cancel, g, site)

  rule helper_cancel(cancel, g, site) do
    helper_cancels_field(caller: g, site: site, cancel: cancel)
  end

  @doc """
  A caller passes the cancellation reference from its state or parameter. Argument
  facts are function-level, so associate every call to the receiving helper.
  """
  relation hands_down_ref(cancel: instr_id, func: func_id, site: instr_id), private: true
  relation ref_param(cancel: instr_id, func: func_id, pos: number), private: true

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
end
