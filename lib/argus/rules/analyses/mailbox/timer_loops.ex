defmodule Argus.Rules.Analyses.Mailbox.TimerLoops do
  @moduledoc """
  Duplicate periodic timer loops

  A handle_info clause rearming the same literal message, directly on every path or
  through a helper it calls, creates a periodic loop: one that may stop when its work
  runs out still runs while it has some. Another repeatable callback arming or
  self-sending that message can start an additional loop. A retry, armed again only on
  an error branch, a second arm that waits while the loop's ref is held, and
  once-per-incarnation startup paths are excluded.
  A discarded reference makes cancellation impossible. A stored reference is safe if
  the second path cancels it first, or the loop cancels it before every rearm; the
  latter may still leave a stale-message defect. Untracked reference storage is
  excluded. Reference- or counter-bearing messages are not treated as identical loop
  ticks.
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Mailbox.Shared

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
           ),
           private: true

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
           ),
           private: true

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
  relation looping_server(mod: module_name, handler: func_id), private: true

  rule looping_server(mod, h) do
    otp_callback(func: h, mod: mod, callback: "handle_info", behaviour: b)
    callback_function(mod, "handle_info", h)
    b != "GenStateMachine"
    b != "Supervisor"
  end

  @doc "A literal message some timer of the module's arms for its own process."
  relation self_timer_tag(mod: module_name, tag: symbol), private: true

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
  relation off_working_path(func: func_id, callee: func_id), private: true

  rule off_working_path(g, h) do
    looping_server(mod: mod)
    function_def(func: g, mod: mod)
    call_edge(g, h)
    not working_call(g, h)
  end

  @doc "`func` calls `callee` somewhere off an error branch (error_branch_call)."
  relation working_call(func: func_id, callee: func_id), private: true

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
           ),
           private: true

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
  relation tick_clause(id: instr_id, handler: func_id, literal: symbol), private: true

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
  relation rearm_entry(mod: module_name, entry: func_id), private: true

  rule rearm_entry(mod, e) do
    looping_server(mod: mod)
    again_root(e, "callback")
    function_def(func: e, mod: mod)
  end

  @doc """
  `site` sends literal lit to self by timer or send. A send's constructed tuple is known
  by its tag alone, which is no literal: only an atom it sends is one.
  """
  relation self_arm(site: instr_id, func: func_id, literal: symbol), inline: true, private: true

  rule self_arm(b, g, lit), do: armed_literal(site: b, func: g, target: "self", message: lit)

  rule self_arm(b, g, lit),
    do: process_send_var(id: b, func: g, message: {:atom, lit}, source: {:self})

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
           ),
           private: true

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
  relation path_arm(
             entry: func_id,
             call: instr_id,
             func: func_id,
             arm: instr_id,
             literal: symbol
           ),
           private: true

  rule path_arm(entry: e, call: c, func: g, arm: b, literal: lit) do
    call_instr(func: e, id: c)
    arm_path.reaches(c, g)
    self_arm(b, g, lit)
    not arms_from_param(id: b, func: g)
  end

  rule path_arm(entry: e, call: c, func: g, arm: b, literal: lit) do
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
  relation loop_drops_ref(mod: module_name, literal: symbol, site: instr_id), private: true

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
  relation loop_keeps_ref_under(mod: module_name, literal: symbol, site: instr_id, key: symbol),
    private: true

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
  relation cancels_param(func: func_id, pos: number), private: true

  rule cancels_param(g, pos), do: timer_cancel(func: g, ref: {:param, pos})

  rule cancels_param(g, pos) do
    call_arg_forward(caller: g, callee: h, arg_pos: hpos, forward_pos: pos)
    cancels_param(h, hpos)
  end

  relation cancel_call(func: func_id, site: instr_id, key: symbol), private: true

  rule cancel_call(f, s, key), do: timer_cancel(id: s, func: f, ref: {:field, key})

  rule cancel_call(f, s, key) do
    call_arg_field(caller: f, callee: g, arg_pos: pos, key: key)
    cancels_param(g, pos)
    call_instr(f, g, s)
  end

  # A one-level same-module helper that directly reads and cancels the field. Do not
  # infer cancellation from arbitrary deeper calls, which may belong to another clause.
  rule cancel_call(f, s, key), do: helper_cancels_field(caller: f, site: s, key: key)

  # A deeper helper counts where the cancel is no other clause's: the helper the callback
  # calls hands a parameter on, on every path through it, to the one that cancels.
  rule cancel_call(f, s, key) do
    hands_state_to_cancel(g, key)
    call_instr(f, g, s)
    function_def(func: g, mod: mod)
    function_def(func: f, mod: mod)
  end

  @doc """
  The function cancels the timer its state keeps under key by handing a parameter on,
  on every path through it, to a function of its module that reads the field and
  cancels, or that hands it on so in turn (`cleanup(state)`, which calls
  `release(state)`, which cancels). A call on one branch of the function is not
  followed: the cancel may be another clause's.
  """
  relation hands_state_to_cancel(func: func_id, key: symbol), private: true

  rule hands_state_to_cancel(g, key) do
    cancels_state_field(c, key)
    call_instr(g, c, s)
    not conditional_call(s)
    call_arg_forward(caller: g, callee: c)
    function_def(func: c, mod: mod)
    function_def(func: g, mod: mod)
  end

  relation cancels_state_field(func: func_id, key: symbol), private: true

  rule cancels_state_field(c, key), do: timer_cancel(func: c, ref: {:field, key})
  rule cancels_state_field(g, key), do: hands_state_to_cancel(g, key)

  @doc """
  Call sites share a clause tag, or both lack one. Untagged map/struct clauses are
  merged, so cancellation in one can suppress an arm in another. Periodic loop clauses
  have known tags.
  """
  relation has_clause(site: instr_id), private: true

  rule has_clause(s), do: clause_call(id: s)

  @doc "Inline so consumers restrict the pair to a cancellation and an arming site."
  relation same_clause(func: func_id, first: instr_id, then: instr_id), private: true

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
  relation idempotent_loop(mod: module_name, literal: symbol, key: symbol), private: true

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
  relation cancels_before(entry: func_id, site: instr_id, key: symbol), private: true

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
  relation cancels_in_arming(func: func_id, site: instr_id, arm: func_id), private: true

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
  relation arms_when_empty(entry: func_id, site: instr_id, key: symbol), private: true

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
end
