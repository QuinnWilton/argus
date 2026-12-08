defmodule Argus.Rules.Analyses.Failure do
  @moduledoc """
  Unhandled failures: broad rescues, unchecked RPC and start results, unsafe lookups,
  unsupervised processes, exits bypassing supervision, local-only operations on remote
  pids, invalid RPC targets, and dropped resource handles.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.SiteCalls
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.ProcessStatem
  include Argus.Rules.Clientlib.Signals
  include Argus.Rules.Clientlib.Specs
  include Argus.Rules.Clientlib.Vocabulary
  include Argus.Rules.Clientlib.RemotePids
  include Argus.Rules.Clientlib.RpcTargets
  include Argus.Rules.Clientlib.Tooling
  include Argus.Rules.Clientlib.Order
  include Argus.Rules.Clientlib.Escape

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  @doc """
  Outputs
  `unhandled_failure`: discarded exceptions (`rescue`), uncaught erpc transport
  failures, or RPC results misused as shape matches (`case`) or booleans. The site is
  the try or failing call; `span_end` marks the handler span.
  `unchecked_result`: discarded task-start results or process lookups used without
  handling absence.
  `orphan_process`: an unwatched spawn, a proc_lib start continuing past
  acknowledgement, or an exit sent from a callback past supervision. Exit rows
  distinguish known supervised children (`exit_supervised`) from unresolved ownership
  (`exit`).
  """
  relation unhandled_failure(
             func: func_id,
             site: instr_id,
             kind: symbol,
             shape: symbol,
             span_end: span_end
           )

  output unhandled_failure

  # The calls whose result is reported unchecked.
  type unchecked_call :: one_of("Process.whereis", "Task.Supervisor.start_child")

  relation unchecked_result(func: func_id, site: instr_id, call: unchecked_call, name: symbol)
  output unchecked_result

  relation orphan_process(
             func: func_id,
             site: instr_id,
             kind: symbol,
             target: exit_recipient,
             callback: func_or_none
           )

  output orphan_process

  relation inconsistent_handling(
             func: func_id,
             site: instr_id,
             callee: func_id,
             belief: belief,
             agree: number,
             deviate: number,
             target: symbol,
             raises: symbol,
             cover: symbol,
             caught: symbol
           )

  output inconsistent_handling

  # Distributed failures
  #
  # Check local-only BIFs receiving potentially remote pids and RPC targets absent from
  # the analyzed module's exports.

  @doc """
  A local-only BIF receiving a possibly remote pid from a lookup or conflict resolver.
  `site` identifies the BIF; `anchor` is that call or the caller's call into a helper.
  `bif` is the BIF and `giver` the pid's source.
  """
  relation remote_pid_probe(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             bif: func_id,
             giver: pid_giver,
             kind: symbol
           )

  output remote_pid_probe

  @doc """
  A local-only process BIF receives a possibly remote PID, and the resulting
  ArgumentError escapes.
  """
  relation local_bif_on_remote_pid(
             func: func_id,
             anchor: instr_id,
             probe: instr_id,
             origin: pid_origin
           )

  rule local_bif_on_remote_pid(func: func, anchor: anchor, probe: probe, origin: origin) do
    probes_local_process(probe: probe)
    hands_remote_pid(func: func, anchor: anchor, probe: probe, origin: origin)
    probe_raise_escapes(probe, func, {:at, anchor})
  end

  rule remote_pid_probe(
         func: func,
         anchor: anchor,
         site: probe,
         bif: bif,
         giver: giver,
         kind: kind
       ) do
    local_bif_on_remote_pid(func: func, anchor: anchor, probe: probe, origin: origin)
    process_probe_var(id: probe, bif: bif)
    remote_origin(origin, giver, kind)
  end

  @doc """
  The BIF at `probe`, in `prober`, acts on a process of this node only,
  and raises badarg on another node's pid (process_probe_var, `Argus.Rules.Clientlib.RemotePids`).
  """
  relation probes_local_process(probe: instr_id, prober: func_id), inline: true

  rule probes_local_process(probe, prober), do: process_probe_var(id: probe, func: prober)

  @doc """
  `func` passes a possibly remote PID from origin to a BIF, directly or through
  remote_probe. `anchor` is the BIF or the call into its helper.
  """
  relation hands_remote_pid(
             func: func_id,
             anchor: instr_id,
             probe: instr_id,
             origin: pid_origin
           ),
           inline: true

  rule hands_remote_pid(func: func, anchor: anchor, probe: probe, origin: origin) do
    remote_probe(func: func, anchor: anchor, site: probe, origin: origin)
  end

  @doc """
  The probe's ArgumentError can escape through `anchor` (`Escape`). No covering handler
  blocks every path to the probe or every caller of `func`. Reachability is not
  pid-flow-specific: an unguarded alternate path also counts.
  """
  relation probe_raise_escapes(probe: instr_id, func: func_id, anchor: where)

  rule probe_raise_escapes(probe, func, anchor) do
    probe_raise.escapes_through(site: probe, func: func, raise: "badarg", first: anchor)
  end

  instance probe_raise = Escape

  rule probe_raise.asked(site: probe, site_func: prober, func: func, raise: "badarg") do
    remote_probe(func: func, site: probe)
    process_probe_var(id: probe, func: prober)
  end

  @doc """
  An RPC target is `missing` at that arity or `private`. `site` identifies the RPC;
  `anchor` identifies it or the caller's wrapper call.
  """
  relation rpc_undefined(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             callee: func_id,
             why: symbol
           )

  output rpc_undefined

  @doc """
  An rpc runs a function of a module whose code Argus has, and the module
  does not define it.
  """
  relation rpc_to_missing_function(
             func: func_id,
             anchor: instr_id,
             rpc: instr_id,
             callee: func_id
           )

  rule rpc_to_missing_function(func: func, anchor: anchor, rpc: rpc, callee: callee) do
    rpc_runs(rpc: rpc, callee: callee, module: module, func: func, anchor: anchor)
    code_is_known(module)
    not defines(module, callee)
  end

  @doc "An rpc runs a function the module defines but does not export."
  relation rpc_to_private_function(
             func: func_id,
             anchor: instr_id,
             rpc: instr_id,
             callee: func_id
           )

  rule rpc_to_private_function(func: func, anchor: anchor, rpc: rpc, callee: callee) do
    rpc_runs(rpc: rpc, callee: callee, module: module, func: func, anchor: anchor)
    defines(module, callee)
    not exports(module, callee)
  end

  rule rpc_undefined(func: func, anchor: anchor, site: rpc, callee: callee, why: "missing") do
    rpc_to_missing_function(func: func, anchor: anchor, rpc: rpc, callee: callee)
  end

  rule rpc_undefined(func: func, anchor: anchor, site: rpc, callee: callee, why: "private") do
    rpc_to_private_function(func: func, anchor: anchor, rpc: rpc, callee: callee)
  end

  @doc """
  The module is among the analyzed BEAMs, so its definitions and exports are known.
  Assumes the same release on every node. Unseen modules cannot establish a missing RPC
  target; `defines` already implies visibility for private-target checks.
  """
  relation code_is_known(module: module_name), inline: true

  rule code_is_known(module), do: program_module(module)

  @doc "The module defines the function, exported or not."
  relation defines(module: module_name, func: func_id)

  rule defines(module, func), do: function_def(func: func, mod: module)

  @doc "The module exports the function."
  relation exports(module: module_name, func: func_id)

  rule exports(module, func), do: function_def(func: func, mod: module, exported: 1)

  # ══ A handle lost on an error path ══════════════════════════════

  @doc """
  A handle opened at site is lost at drop on a returning path without close or
  transfer. Reads, writes, and tests do not transfer ownership; the process retains the
  resource until exit.
  """
  relation resource_dropped(func: func_id, site: instr_id, api: func_id, drop: instr_id)
  output resource_dropped

  @doc """
  A function opens a file, socket or port, and a path that returns loses
  the handle without closing it.
  """
  relation lost_handle(func: func_id, open: instr_id, drop: instr_id)

  rule lost_handle(func, open, drop) do
    opens_handle(open, func)
    loses_handle(open, drop)
  end

  rule resource_dropped(func: func, site: open, api: api, drop: drop) do
    lost_handle(func, open, drop)
    handle_dropped(id: open, func: func, api: api, drop: drop)
  end

  @doc """
  The call at `open`, in `func`, opens a file, socket or port that some
  path from it drops (handle_dropped).
  """
  relation opens_handle(open: instr_id, func: func_id), inline: true

  rule opens_handle(open, func), do: handle_dropped(id: open, func: func)

  @doc """
  A returning path drops the opened handle without closing, returning, storing or
  transferring it. Reads, writes, sends and tests alone do not release it.
  """
  relation loses_handle(open: instr_id, drop: instr_id), inline: true

  rule loses_handle(open, drop), do: handle_dropped(id: open, drop: drop)

  # ── Swallowed errors ─────────────────────────────────────────────

  @doc """
  A catch-all rescue discards every exception around the program's own
  logic, where it turns a bug into silence.
  """
  relation swallowed_exception(func: func_id, try: instr_id)

  rule swallowed_exception(func, try) do
    discards_every_exception(try, func)
    not protects_only_boundaries(try, func)
    not library_written(func)
  end

  rule unhandled_failure(func: func, site: try, kind: "rescue", shape: how, span_end: guard_end) do
    swallowed_exception(func, try)
    bare_rescue(try, func, guard_end)
    narrowed_rescue(try, func, how)
  end

  rule unhandled_failure(func: func, site: try, kind: "rescue", shape: "", span_end: guard_end) do
    swallowed_exception(func, try)
    bare_rescue(try, func, guard_end)
    not narrows_rescue(try, func)
  end

  @doc """
  What narrows a catch-all's risk, without making it safe: its try releases a
  resource and does nothing else that can raise ("release"), where the failure taken
  is mostly the resource already gone; or its handler returns an error value for what
  only pure runtime functions raise ("error_value"), so its caller learns that its
  input was bad, though not how. One that does both is a "release".
  """
  relation narrowed_rescue(try: instr_id, func: func_id, how: symbol),
    prefer: [by: [:try, :func]]

  rule narrowed_rescue(try, func, "release"), do: released_rescue(try, func)

  rule narrowed_rescue(try, func, "error_value"), tier: 1 do
    rescue_returns_error(try, func)
    try_pure_runtime(try, func)
  end

  @doc """
  The try releases a resource: the runtime's releases, or calls to functions named
  for one that cannot fail to match their arguments.
  """
  relation released_rescue(try: instr_id, func: func_id)

  rule released_rescue(try, func), do: try_releases(try, func)

  rule released_rescue(try, func) do
    try_release_call(id: try, func: func)
    not releases_other(try, func)
  end

  @doc "A call named for a release whose callee is no release_function, or is unresolved."
  relation releases_other(try: instr_id, func: func_id)

  rule releases_other(try, func) do
    try_release_call(try, func, call)
    call_instr(func, callee, call)
    not release_function(callee)
  end

  rule releases_other(try, func) do
    try_release_call(try, func, call)
    not call_instr(func: func, id: call)
  end

  relation narrows_rescue(try: instr_id, func: func_id)

  rule narrows_rescue(try, func), do: narrowed_rescue(try: try, func: func)

  @doc """
  The try at `try` catches every exception without filtering or
  re-raising (bare_rescue).
  """
  relation discards_every_exception(try: instr_id, func: func_id), inline: true

  rule discards_every_exception(try, func), do: bare_rescue(id: try, func: func)

  @doc """
  A try covering only boundary operations or logging, directly or through a client API,
  handles expected external failures. Library-generated catch-alls are also excluded
  through `library_written`.
  """
  relation protects_only_boundaries(try: instr_id, func: func_id)

  rule protects_only_boundaries(try, func), do: try_boundary(try, func)
  rule protects_only_boundaries(try, func), do: boundary_through_api(try, func)

  @doc """
  Recognize boundary operations through one client API wrapper, such as a helper
  forwarding to gen_statem:stop.
  """
  relation boundary_through_api(try: instr_id, func: func_id)

  rule boundary_through_api(try, func) do
    try_wrapper_call(id: try, func: func)
    not protects_other_call(try, func)
  end

  @doc """
  Keep the broad-try finding if any protected call is unresolved or is not a recognized
  boundary operation.
  """
  relation protects_other_call(try: instr_id, func: func_id)

  rule protects_other_call(try, func) do
    try_wrapper_call(try, func, call)
    call_instr(func, callee, call)
    not boundary_function(callee)
  end

  rule protects_other_call(try, func) do
    try_wrapper_call(try, func, call)
    not call_instr(func: func, id: call)
  end

  # ── Exit in GenServer callback ───────────────────────────────────

  @doc """
  A server callback kills a process it neither started nor knows to be supervised,
  potentially bypassing its actual lifecycle owner.
  """
  relation exit_past_supervisor(
             func: func_id,
             exit: instr_id,
             target: exit_target,
             callback: func_id
           )

  rule exit_past_supervisor(func: func, exit: exit, target: target, callback: callback) do
    sends_exit_signal(exit, func, target)
    runs_in_callback(exit, callback)
    not exit_to_own_process(id: exit)
    not exits_supervised_child(exit: exit)
  end

  @doc """
  A server's callback sends an exit signal to a supervisor's child, which
  the supervisor will restart: a stop that fights the supervisor.
  """
  relation exit_to_supervised_child(
             func: func_id,
             exit: instr_id,
             child: module_name,
             callback: func_id
           )

  rule exit_to_supervised_child(func: func, exit: exit, child: child, callback: callback) do
    sends_exit_signal(exit: exit, func: func)
    runs_in_callback(exit, callback)
    exits_supervised_child(exit: exit, child: child)
  end

  # Report once per exit call, independent of how many callbacks reach it; retain the
  # least callback as evidence. `exit_supervised` identifies a supervisor child, while
  # `exit` has only a target value.
  rule orphan_process(
         func: func,
         site: exit,
         kind: "exit",
         target: {:a_process},
         callback: {:function, callback}
       ) do
    exit_past_supervisor(func: func, exit: exit, callback: callback)
  end

  rule orphan_process(
         func: func,
         site: exit,
         kind: "exit_supervised",
         target: {:supervised, child},
         callback: {:function, callback}
       ) do
    exit_to_supervised_child(func: func, exit: exit, child: child, callback: callback)
  end

  @doc "The supervisor that owns an exit's target: evidence on its finding."
  relation exit_target_owner(
             func: func_id,
             target: exit_recipient,
             supervisor: module_name,
             supervisor_site: where
           )

  output exit_target_owner

  rule exit_target_owner(
         func: func,
         target: {:supervised, child},
         supervisor: sup,
         supervisor_site: sup_site
       ) do
    exit_to_supervised_child(func: func, exit: exit, child: child)
    exits_supervised_child(exit, child, sup)
    supervisor_site(sup, sup_site)
  end

  @doc """
  An exit/2 signal to another process that may stop it (stopping_exit). Exclude
  exit/1, represented by target self: it raises locally and remains visible to
  supervision; and a `:normal` reason, which stops no process that does not trap exits.
  """
  relation sends_exit_signal(exit: instr_id, func: func_id, target: exit_target), inline: true

  rule sends_exit_signal(exit, func, target), do: stopping_exit(exit, func, target)

  # A message handler of a server runs the exit, itself or in what it runs
  # in its own process.
  instance exit_reach = Backward[target: symbol], edge: own_stack_edge

  rule exit_reach.seed(func, exit), do: sends_exit_signal(exit: exit, func: func)

  relation runs_in_callback(exit: symbol, callback: func_id)

  rule runs_in_callback(exit, callback) do
    handler_function(func: callback)
    exit_reach.reaches(callback, exit)
  end

  @doc """
  Resolve the signal target through points-to. Processes started privately by the
  sender are its own to stop; supervised children identify the supervision-bypass case.
  """
  relation exits_supervised_child(exit: instr_id, child: module_name, supervisor: module_name)

  rule exits_supervised_child(exit, child, sup) do
    signal_target(id: exit, signal: "exit", process: p)
    supervised_process(p, sup, pos)
    supervisor_child(supervisor: sup, position: pos, child_mod: child)
  end

  # ══ Remote calls whose failure is not a value ═══════════════════════

  @doc """
  A rescue around :erpc.call unwraps only its :exception errors, so a
  transport failure ({:erpc, :noconnection}) falls through the handler.
  """
  relation transport_failure_unhandled(func: func_id, try: instr_id, call: instr_id)

  rule transport_failure_unhandled(func, try, call) do
    guards_erpc_call(try, func, call)
    unwraps_remote_exception(try, func)
    not takes_transport_failure(try, func)
    falls_through_after_exception(try, func)
  end

  rule unhandled_failure(
         func: func,
         site: call,
         kind: "erpc_transport",
         shape: "",
         span_end: guard_end
       ) do
    transport_failure_unhandled(func, try, call)
    try_call(id: try, func: func, callee: callee, call: call, guard_end: guard_end)
    erpc_call_api(callee)
  end

  @doc "The try guards an :erpc.call at `call` (try_call)."
  relation guards_erpc_call(try: instr_id, func: func_id, call: instr_id)

  rule guards_erpc_call(try, func, call) do
    try_call(id: try, func: func, callee: callee, call: call)
    erpc_call_api(callee)
  end

  @doc """
  `:erpc.call` at each arity: a fun or a module, function and arguments,
  with a timeout or without. Each raises the same errors.
  """
  relation erpc_call_api(callee: func_id)

  facts erpc_call_api: [
          {{:mfa, ":erpc", "call", 2}},
          {{:mfa, ":erpc", "call", 3}},
          {{:mfa, ":erpc", "call", 4}},
          {{:mfa, ":erpc", "call", 5}}
        ]

  @doc """
  A clause of the handler takes an error tagged :exception: the remote
  function raised, and :erpc re-raises it here.
  """
  relation unwraps_remote_exception(try: instr_id, func: func_id), inline: true

  rule unwraps_remote_exception(try, func) do
    catch_tag(id: try, func: func, class: "error", tag: ":exception")
  end

  @doc "A clause names :erpc: it takes the transport failure."
  relation takes_transport_failure(try: instr_id, func: func_id)

  rule takes_transport_failure(try, func) do
    catch_tag(id: try, func: func, class: "error", tag: ":erpc")
  end

  @doc """
  After comparing :exception the handler reaches a case with no clause
  for some reason: the one it did not name raises there.
  """
  relation falls_through_after_exception(try: instr_id, func: func_id), inline: true

  rule falls_through_after_exception(try, func), do: catch_falls_through(try, func, ":exception")

  # RPC failure values
  #
  # :rpc returns `{:badrpc, reason}` for node loss, timeouts, and remote failures. An
  # incomplete shape match can raise; a boolean test treats the tuple as true. :erpc
  # raises instead and needs an appropriate handler.

  @doc """
  An rpc answers a gone node with {:badrpc, _}, and the code matches the
  answer by shape with no clause for it. Not a multicall: it always
  answers the pair `{results, bad_nodes}`, so taking the pair apart has
  no `{:badrpc, _}` clause to be missing (`wrapped_answer`).
  """
  relation badrpc_unmatched(func: func_id, rpc: instr_id, variant: symbol)

  rule badrpc_unmatched(func, rpc, variant) do
    may_answer_badrpc(rpc, func, variant)
    wrapped_answer(variant)
    matched_by_shape(rpc, func)
  end

  rule unhandled_failure(
         func: func,
         site: rpc,
         kind: variant,
         shape: "case",
         span_end: {:unended}
       ) do
    badrpc_unmatched(func, rpc, variant)
  end

  @doc """
  An rpc answers a gone node with {:badrpc, _}, and the code tests the
  answer as a boolean, where the tuple is true.
  """
  relation badrpc_as_true(func: func_id, rpc: instr_id, variant: symbol)

  rule badrpc_as_true(func, rpc, variant) do
    may_answer_badrpc(rpc, func, variant)
    used_as_boolean(rpc, func)
  end

  rule unhandled_failure(
         func: func,
         site: rpc,
         kind: variant,
         shape: "boolean",
         span_end: {:unended}
       ) do
    badrpc_as_true(func, rpc, variant)
  end

  @doc """
  An :erpc call raises when the node is gone, the code tests its answer as
  a boolean, and the raise escapes.
  """
  relation erpc_raise_in_boolean(func: func_id, rpc: instr_id)

  rule erpc_raise_in_boolean(func, rpc) do
    erpc_call(rpc, func)
    used_as_boolean(rpc, func)
    erpc_raise_escapes(rpc, func)
  end

  rule unhandled_failure(
         func: func,
         site: rpc,
         kind: "erpc",
         shape: "boolean",
         span_end: {:unended}
       ) do
    erpc_raise_in_boolean(func, rpc)
  end

  @doc """
  The rpc at `rpc` (`variant`) answers {:badrpc, _} itself when the
  node is gone (badrpc_variant).
  """
  relation may_answer_badrpc(rpc: instr_id, func: func_id, variant: symbol)

  rule may_answer_badrpc(rpc, func, variant) do
    rpc_call(id: rpc, func: func, variant: variant)
    badrpc_variant(variant)
  end

  @doc """
  RPC variants with directly checked failure results: call, block_call, yield, and
  multicall (whose failure information is the bad-nodes list). nb_yield's nested
  `{:value, result}` shape is excluded.
  """
  relation badrpc_variant(variant: symbol)

  facts badrpc_variant: [{"rpc"}, {"block_call"}, {"yield"}, {"multicall"}]

  @doc """
  The answer is matched by shape in a function that compares nothing to
  :badrpc and has a clause-less exit (rpc_result "case").
  """
  relation matched_by_shape(rpc: instr_id, func: func_id), inline: true

  rule matched_by_shape(rpc, func), do: rpc_result(rpc, func, "case")

  @doc """
  The result is used as a boolean: compared with true/false/nil or returned by a
  predicate named ...?.
  """
  relation used_as_boolean(rpc: instr_id, func: func_id)

  rule used_as_boolean(rpc, func), do: rpc_result(rpc, func, "boolean")

  rule used_as_boolean(rpc, func) do
    rpc_result(rpc, func, "returned")
    named_as_predicate(func)
  end

  @doc "The function's name ends in `?`: its callers test what it returns."
  relation named_as_predicate(func: func_id)

  rule named_as_predicate(func) do
    function_def(func: func, name: name)
    matches?(name, ".*\\?")
  end

  @doc "An :erpc call that waits for its answer."
  relation erpc_call(rpc: instr_id, func: func_id), inline: true

  rule erpc_call(rpc, func), do: rpc_call(id: rpc, func: func, variant: "erpc")

  @doc """
  The erpc exception can escape its function and callers under `Escape`. Only covering
  error/erpc handlers count; unrelated tries do not.
  """
  relation erpc_raise_escapes(rpc: instr_id, func: func_id), inline: true

  rule erpc_raise_escapes(rpc, func), do: erpc_raise.escapes(rpc, func, "erpc")

  instance erpc_raise = Escape

  rule erpc_raise.asked(site: rpc, site_func: func, func: func, raise: "erpc") do
    erpc_call(rpc, func)
    used_as_boolean(rpc, func)
  end

  # RPC results forwarded by wrappers
  #
  # Follow returned RPC results through local or remote wrappers to callers that
  # shape-match or boolean-test them without comparing to :badrpc. A wrapper handling
  # :badrpc itself stops propagation. `rpc_wrapped` retains the originating RPC site.

  @doc """
  A wrapper returns an rpc's answer, and its caller matches the result by
  shape with no clause for {:badrpc, _}.
  """
  relation wrapped_badrpc_unmatched(
             caller: func_id,
             call: instr_id,
             wrapper: func_id,
             variant: symbol
           )

  rule wrapped_badrpc_unmatched(caller: caller, call: call, wrapper: wrapper, variant: variant) do
    rpc_wrapper(wrapper: wrapper, variant: variant)
    matches_result_by_shape(call, caller, wrapper)
  end

  rule unhandled_failure(
         func: caller,
         site: call,
         kind: variant,
         shape: "case",
         span_end: {:wrapper, wrapper}
       ) do
    wrapped_badrpc_unmatched(caller: caller, call: call, wrapper: wrapper, variant: variant)
  end

  @doc """
  A wrapper returns an rpc's answer, and its caller tests the result as a
  boolean, where a {:badrpc, _} is true.
  """
  relation wrapped_badrpc_as_true(
             caller: func_id,
             call: instr_id,
             wrapper: func_id,
             variant: symbol
           )

  rule wrapped_badrpc_as_true(caller: caller, call: call, wrapper: wrapper, variant: variant) do
    rpc_wrapper(wrapper: wrapper, variant: variant)
    tests_result_as_boolean(call, caller, wrapper)
  end

  rule unhandled_failure(
         func: caller,
         site: call,
         kind: variant,
         shape: "boolean",
         span_end: {:wrapper, wrapper}
       ) do
    wrapped_badrpc_as_true(caller: caller, call: call, wrapper: wrapper, variant: variant)
  end

  @doc """
  `wrapper` returns an RPC result without handling failure, directly or through another
  wrapper. Report predicate results at the predicate itself.
  """
  relation rpc_wrapper(wrapper: func_id, variant: symbol, rpc: instr_id)

  rule rpc_wrapper(wrapper, variant, rpc) do
    rpc_call(id: rpc, func: wrapper, variant: variant)
    wrapped_answer(variant)
    rpc_result(rpc, wrapper, "returned")
    not predicate_function(wrapper)
  end

  rule rpc_wrapper(outer, variant, rpc) do
    result_tested(func: outer, callee: wrapper, how: "returned")
    rpc_wrapper(wrapper, variant, rpc)
    not predicate_function(outer)
  end

  @doc """
  Results shaped {:badrpc, _}. Exclude multicall: it returns {results, bad_nodes}, with
  failures inside the lists.
  """
  relation wrapped_answer(variant: symbol)

  facts wrapped_answer: [{"rpc"}, {"block_call"}, {"yield"}]

  @doc """
  A function named as a predicate that returns an rpc's or a wrapper's
  answer: it hands its callers the answer as a boolean.
  """
  relation predicate_function(func: func_id)

  rule predicate_function(func) do
    rpc_result(func: func, handling: "returned")
    named_as_predicate(func)
  end

  rule predicate_function(func) do
    result_tested(func: func, how: "returned")
    named_as_predicate(func)
  end

  @doc """
  The caller matches the wrapper's result, got at `call`, by shape, in a
  function with a clause-less exit (result_tested "case").
  """
  relation matches_result_by_shape(call: instr_id, caller: func_id, wrapper: func_id),
    inline: true

  rule matches_result_by_shape(call, caller, wrapper) do
    result_tested(id: call, func: caller, callee: wrapper, how: "case")
  end

  @doc """
  A caller boolean-tests a wrapper result, or returns it from a predicate. Anchor at
  the wrapper call, matching direct-RPC predicate checks.
  """
  relation tests_result_as_boolean(call: instr_id, caller: func_id, wrapper: func_id)

  rule tests_result_as_boolean(call, caller, wrapper) do
    result_tested(id: call, func: caller, callee: wrapper, how: "boolean")
  end

  rule tests_result_as_boolean(call, caller, wrapper) do
    result_tested(id: call, func: caller, callee: wrapper, how: "returned")
    predicate_function(caller)
  end

  @doc "The rpc a wrapper's finding names in its frame."
  relation rpc_wrapped(func: func_id, site: instr_id, rpc: instr_id, wrapper: func_id)
  output rpc_wrapped

  rule rpc_wrapped(func: caller, site: call, rpc: rpc, wrapper: wrapper) do
    matches_result_by_shape(call, caller, wrapper)
    rpc_wrapper(wrapper: wrapper, rpc: rpc)
  end

  rule rpc_wrapped(func: caller, site: call, rpc: rpc, wrapper: wrapper) do
    tests_result_as_boolean(call, caller, wrapper)
    rpc_wrapper(wrapper: wrapper, rpc: rpc)
  end

  # ══ Results discarded ═══════════════════════════════════════════════

  @doc """
  A Task.Supervisor.start_child's result is dropped, and the start can
  fail, so a failed start goes unnoticed.
  """
  relation discarded_task_start(func: func_id, start: instr_id)

  rule discarded_task_start(func, start) do
    starts_supervised_task(start, func)
    start_may_fail(start)
    not start_result_checked(start)
  end

  @doc """
  A Task.Supervisor start can return `{:error, :max_children}` when its supervisor may
  be capped. Unknown targets match any visible potentially capped Task.Supervisor. An
  unavailable supervisor exits instead of returning an error. Known limit: supervisors
  absent from the facts are treated as uncapped.
  """
  relation start_may_fail(start: instr_id)

  rule start_may_fail(start) do
    task_supervisor_start(id: start, operation: "start_child", supervisor: sup)
    may_be_capped(sup)
  end

  rule start_may_fail(start) do
    task_supervisor_start(id: start, operation: "start_child", supervisor: sup)
    not started_in_view(sup)
    may_be_capped()
  end

  relation may_be_capped(supervisor: module)

  rule may_be_capped(sup) do
    task_supervisor_cap(sup, limit)
    limit != "infinity"
  end

  @doc """
  A Task.Supervisor the program starts under this name. "dynamic" names
  none: the start does not name its supervisor.
  """
  relation started_in_view(supervisor: module)

  rule started_in_view(sup) do
    task_supervisor_cap(supervisor: sup)
    sup != {:dynamic}
  end

  rule unchecked_result(func: func, site: start, call: "Task.Supervisor.start_child", name: "") do
    discarded_task_start(func, start)
  end

  @doc "The call at `start` is Task.Supervisor.start_child."
  relation starts_supervised_task(start: instr_id, func: func_id)

  # The one call this finding is about and names in its text
  # (`unchecked_result`'s `call`), so the rule names it too.
  rule starts_supervised_task(start, func) do
    remote_call(id: start, caller: func, mod: "Task.Supervisor", func: "start_child")
  end

  @doc """
  Treat a start result tail-returned to a caller that receives it, or a branch reachable
  after the start, as checked. One handed back and lost every way it goes on
  (result_lost: a closure Enum.each runs, an Enum.map whose list is dropped) returns
  it to no one.
  Control-flow reach excludes unrelated clauses, but the branch need not actually
  inspect the result.
  """
  relation start_result_checked(start: instr_id)

  rule start_result_checked(start) do
    starts_supervised_task(start: start)
    tail_call(start)
    not result_lost(id: start)
  end

  rule start_result_checked(start) do
    after_start.runs_after(start, test)
    site_block(id: test, kind: "branch")
  end

  instance after_start = RunsAfter

  rule after_start.asked(start), do: starts_supervised_task(start: start)

  @doc """
  A literal Process.whereis result reaches a use that fails on nil, and no handler
  takes the failure.
  """
  relation whereis_without_nil_case(func: func_id, lookup: instr_id, name: symbol)

  rule whereis_without_nil_case(func, lookup, name) do
    used_untested(lookup, func, name)
    nil_use_open(lookup)
  end

  rule unchecked_result(func: func, site: lookup, call: "Process.whereis", name: name) do
    whereis_without_nil_case(func, lookup, name)
  end

  @doc """
  The Process.whereis at `lookup` looks up the literal `name`, and its
  result is used without a test against nil (name_lookup "unchecked").
  """
  relation used_untested(lookup: instr_id, func: func_id, name: symbol), inline: true

  rule used_untested(lookup, func, name) do
    name_lookup(
      id: lookup,
      func: func,
      api: "whereis",
      key: {:literal, name},
      checked: "unchecked"
    )
  end

  @doc """
  Some first use of the lookup's result, in its function or, for a result returned to
  them, in its callers, fails on nil and no handler takes it. A cast ("none") drops
  the message and fails nothing.
  """
  relation nil_use_open(lookup: instr_id)

  rule nil_use_open(lookup) do
    nil_use(id: lookup, func: f, use: u, fails: fails)
    fails != "none"
    not nil_use_caught(lookup, f, u)
  end

  @doc """
  The use `u`, in `func`, of a missing lookup result is covered by a matching handler
  (`Escape`). Sends and BIFs need error/badarg handling; process calls need
  exit/noproc handling; unknown uses need both classes. Check the use site, or the
  site the result reached the function at when the use is no call.
  """
  relation nil_use_caught(lookup: instr_id, func: func_id, use: instr_id)

  rule nil_use_caught(lookup, f, u) do
    nil_use(id: lookup, func: f, use: u, fails: "error")
    nil_use_fault.rescued(u, f, "badarg")
  end

  rule nil_use_caught(lookup, f, u) do
    nil_use(id: lookup, func: f, use: u, fails: "exit")
    nil_use_fault.rescued(u, f, "exit")
  end

  rule nil_use_caught(lookup, f, u) do
    nil_use(id: lookup, func: f, use: u, fails: "any")
    nil_use_fault.rescued(u, f, "badarg")
    nil_use_fault.rescued(u, f, "exit")
  end

  instance nil_use_fault = Escape

  @doc """
  The raise each way a use fails: "error" a badarg, "exit" the :noproc
  exit, "any" either.
  """
  relation nil_use_raise(fails: nil_fails, raise: symbol)

  facts nil_use_raise: [{"error", "badarg"}, {"exit", "exit"}, {"any", "badarg"}, {"any", "exit"}]

  rule nil_use_fault.asked(site: u, site_func: f, func: f, raise: r) do
    used_untested(lookup: lookup)
    nil_use(id: lookup, func: f, use: u, fails: fails)
    nil_use_raise(fails, r)
  end

  # ══ Processes nobody watches ════════════════════════════════════════

  @doc """
  A bare spawn starts a process nothing monitors or links to, so its
  crash goes unnoticed.
  """
  relation unwatched_spawn(func: func_id, spawn: instr_id)

  rule unwatched_spawn(func, spawn) do
    bare_spawn(spawn, func)
    not watched_spawn(spawn)
  end

  rule orphan_process(
         func: func,
         site: spawn,
         kind: "spawn",
         target: {:nobody},
         callback: {:none}
       ) do
    unwatched_spawn(func, spawn)
  end

  @doc """
  A :proc_lib.start's process goes on past its ack, and nothing monitors
  or links to it.
  """
  relation unwatched_start(func: func_id, start: instr_id)

  rule unwatched_start(func, start) do
    proc_lib_start(start, func)
    lives_past_ack(start, func)
    not watched_spawn(start)
  end

  rule orphan_process(
         func: func,
         site: start,
         kind: "start",
         target: {:nobody},
         callback: {:none}
       ) do
    unwatched_start(func, start)
  end

  @doc """
  A spawn with variant `spawn`, excluding linked or monitored starts. `spawn_call`
  already records its caller, avoiding an `instruction` join.
  """
  relation bare_spawn(spawn: instr_id, func: func_id), inline: true

  rule bare_spawn(spawn, func), do: spawn_call(id: spawn, caller: func, variant: "spawn")

  @doc """
  A proc_lib.start waits for init_ack but leaves subsequent work unlinked and
  unmonitored. A successful acknowledgement does not supervise the continuing process.
  """
  relation proc_lib_start(start: instr_id, func: func_id), inline: true

  rule proc_lib_start(start, func), do: spawn_call(id: start, caller: func, variant: "start")

  @doc """
  The started process continues running after acknowledgement, so a successful start
  does not imply that its work is complete.
  """
  relation lives_past_ack(start: instr_id, func: func_id)

  rule lives_past_ack(start, func) do
    process_start(id: start, func: func, kind: "spawn", runs: started)
    not ends_at_ack_named(started)
  end

  @doc "`ends_at_ack`'s function as what a started process runs."
  relation ends_at_ack_named(runs: runs)

  rule ends_at_ack_named({:function, g}), do: ends_at_ack(g)

  @doc """
  After acknowledgement, the function neither calls nor receives. It returns and its
  process exits; start_acked has no continuing-work row.
  """
  relation ends_at_ack(func: func_id)

  rule ends_at_ack(g) do
    acks_start(g)
    not start_acked(func: g)
  end

  @doc """
  A spawn whose process something monitors or links to afterwards
  (`Argus.Rules.Clientlib.Signals`): its crash is observed.
  """
  relation watched_spawn(spawn: instr_id)

  rule watched_spawn(spawn) do
    process_start(id: spawn, process: b)
    instance(p, b)
    watched_process(process: p)
  end

  # Call-site consistency
  #
  # Report outliers only with at least three agreeing sites and at most one quarter
  # deviating. Result checks compare used versus ignored results; returned results do not
  # vote. Exception checks include tail calls and guards inherited from callers.
  # Compare sites for the same target: a literal name, a process module's parameter-based
  # client API, or a target built by the same local helper. Unknown targets do not
  # participate. Exclude operations proven unable to fail.
  # Known limit: Erlang macro expansions count as separate sites because BEAM metadata
  # does not identify their shared source. Target-specific grouping limits the effect of
  # those duplicates.

  # A clear majority: at least this many sites that agree, and the
  # deviants at most one in this many of them all. Fewer sites, or a
  # larger share, is a split and no convention to deviate from.
  @majority_sites 3
  @deviants_one_in 4

  @doc """
  A site drops the callee's result where a clear majority of the callee's
  sites judged with it bind the result.
  """
  relation ignored_where_most_are_used(
             func: func_id,
             site: instr_id,
             callee: func_id,
             used: number,
             ignored: number,
             scope: symbol
           )

  rule ignored_where_most_are_used(
         func: func,
         site: site,
         callee: callee,
         used: used,
         ignored: ignored,
         scope: scope
       ) do
    result_ignored(site: site, func: func, callee: callee, scope: scope)
    not returns_no_failure(callee)

    used =
      count(program_site(site: a, func: b, callee: callee, fate: "used", guard: g, target: scope))

    ignored =
      count(
        program_site(site: c, func: d, callee: callee, fate: "ignored", guard: h, target: scope)
      )

    used >= @majority_sites
    ignored * @deviants_one_in <= used + ignored
    not reported_elsewhere(site)
  end

  @doc """
  An unguarded call deviates from a clear majority of comparable sites that handle the
  callee's exceptions.
  """
  relation bare_where_most_are_guarded(
             func: func_id,
             site: instr_id,
             callee: func_id,
             guarded: number,
             bare: number,
             scope: symbol
           )

  rule bare_where_most_are_guarded(
         func: func,
         site: site,
         callee: callee,
         guarded: guarded,
         bare: bare,
         scope: scope
       ) do
    called_bare(site: site, func: func, callee: callee, scope: scope)

    guarded =
      count(program_site(site: a, func: b, callee: callee, fate: f, guard: "try", target: scope))

    bare =
      count(program_site(site: c, func: d, callee: callee, fate: g, guard: "bare", target: scope))

    guarded >= @majority_sites
    bare * @deviants_one_in <= guarded + bare
  end

  rule inconsistent_handling(
         func: func,
         site: site,
         callee: callee,
         belief: "result_checked",
         agree: used,
         deviate: ignored,
         target: scope,
         raises: "",
         cover: "",
         caught: ""
       ) do
    ignored_where_most_are_used(
      func: func,
      site: site,
      callee: callee,
      used: used,
      ignored: ignored,
      scope: scope
    )
  end

  rule inconsistent_handling(
         func: func,
         site: site,
         callee: callee,
         belief: "exception_guarded",
         agree: guarded,
         deviate: bare,
         target: scope,
         raises: raises,
         cover: cover,
         caught: caught
       ) do
    bare_where_most_are_guarded(
      func: func,
      site: site,
      callee: callee,
      guarded: guarded,
      bare: bare,
      scope: scope
    )

    call_result(id: site, func: func, callee: callee, raises: raises)
    bare_cover(site, cover, caught)
  end

  @doc """
  A spec proving no failure return, or no return at all, suppresses result-check
  findings. Missing specs remain unknown and cannot suppress. Specs only qualify the
  rule; they do not create findings.
  """
  relation returns_no_failure(callee: func_id)

  rule returns_no_failure(c), do: callee_returns(c, "total")
  rule returns_no_failure(c), do: callee_returns(c, "no_return")

  @doc "A site unchecked_result or startup already owns is not reported twice."
  relation reported_elsewhere(site: instr_id)

  rule reported_elsewhere(site), do: unchecked_result(site: site)
  rule reported_elsewhere(site), do: start_result_owned(site)

  # unchecked_result handles Task.Supervisor.start_child failures. Without a task cap,
  # the result is always {:ok, pid}, so dropping it is harmless.
  rule reported_elsewhere(site) do
    starts_supervised_task(start: site)
    not start_may_fail(site)
  end

  @doc """
  startup.ignored_start_result already reports discarded start results. Suppress
  duplicate convention findings for the same site.
  """
  relation start_result_owned(site: instr_id)

  rule start_result_owned(site) do
    ignored_error_result(id: site, callee: {:mfa, _, name, _})
    (name = "start_link") or (name = "start")
  end

  @doc """
  Exclude wholly macro-generated functions and their closures from consistency counts,
  including project macros. Mixed functions containing handwritten clauses remain
  eligible. `guard` is `try` when the call's failure class is caught, otherwise `bare`.
  """
  relation program_site(
             site: instr_id,
             func: func_id,
             callee: func_id,
             fate: result_fate,
             guard: symbol,
             target: symbol
           ),
           prefer: [by: [:site]]

  rule program_site(site: site, func: f, callee: callee, fate: fate, guard: "try", target: t) do
    program_call(site: site, func: f, callee: callee, fate: fate, target: t)
    guarded_site(site)
  end

  rule program_site(site: site, func: f, callee: callee, fate: fate, guard: "bare", target: t),
    tier: 1 do
    program_call(site: site, func: f, callee: callee, fate: fate, target: t)
  end

  relation program_call(
             site: instr_id,
             func: func_id,
             callee: func_id,
             fate: result_fate,
             target: symbol
           )

  rule program_call(site: site, func: f, callee: callee, fate: fate, target: scope) do
    call_result(id: site, func: f, callee: callee, fate: fate)
    enclosing_function(f, owner)
    not macro_written(owner)
    not cannot_fail(site)
    site_scope(site, scope)
  end

  @doc "── Whose convention a site is judged by ────────────────────────"
  relation site_scope(site: instr_id, scope: symbol)

  rule site_scope(site, t) do
    call_result(id: site, target: t)
    t != ""
  end

  rule site_scope(site, "processes of " <> m) do
    call_result(id: site, func: f, callee: callee, raises: "exit", target: "")
    call_arg_forward(caller: f, callee: callee, arg_pos: 0)
    function_def(func: f, mod: m)
    behaves_as(m, b)
    process_behaviour(b, "loop")
  end

  # A target a local helper returns: what that helper builds.
  rule site_scope(site, "what " <> text <> " returns") do
    call_result(id: site, func: f, raises: "exit", target: "")
    process_call_var(id: site, func: f, source: {:result, r})
    local_call(id: r, caller: f, target: g)
    func_text(g, text)
  end

  @doc "── What a call's arguments rule out ────────────────────────────"
  relation cannot_fail(site: instr_id)

  # Treat sends as potentially raising for unregistered literal atom destinations only.
  # Other destinations are assumed pid-like for this check.
  rule cannot_fail(site) do
    call_result(id: site, callee: callee, target: t)
    sends(callee)
    not names_a_process(t)
  end

  # An operation can fail only if its table disappears, but runs in the named table's
  # creating process. The table remains alive while that process runs.
  rule cannot_fail(site) do
    call_result(id: site, func: f, callee: callee, target: t)
    fails_on_missing_table(callee)
    in_owner(f, t)
  end

  # A lookup_element of a row the table's owner seeds and nothing removes.
  rule cannot_fail(site) do
    call_result(id: site, callee: {:mfa, ":ets", "lookup_element", 3}, target: t)
    ets_key(site, {:literal, k})
    seeded_row(t, k)
  end

  relation sends(callee: func_id)

  facts sends: [{{:mfa, ":erlang", "send", 2}}, {{:mfa, ":erlang", "send", 3}}]

  @doc "A literal destination that is an atom, not a tuple."
  relation names_a_process(target: symbol)

  rule names_a_process(t) do
    call_result(callee: c, target: t)
    sends(c)
    t != ""
    not spells_tuple(t)
  end

  @doc """
  Operations that raise only for a missing or inaccessible table. Exclude
  lookup_element and update_counter, which can also fail on a missing row.
  """
  relation fails_on_missing_table(callee: func_id)

  facts fails_on_missing_table: [
          {{:mfa, ":ets", "delete", 2}},
          {{:mfa, ":ets", "delete", 1}},
          {{:mfa, ":ets", "insert", 2}},
          {{:mfa, ":ets", "insert_new", 2}},
          {{:mfa, ":ets", "lookup", 2}},
          {{:mfa, ":ets", "member", 2}},
          {{:mfa, ":ets", "delete_object", 2}},
          {{:mfa, ":ets", "match_delete", 2}},
          {{:mfa, ":ets", "select_delete", 2}},
          {{:mfa, ":ets", "take", 2}}
        ]

  # A function executed exclusively by the named table's owner, with no external entry:
  # private code or owner callbacks, reached by no other module's process. The owner must
  # create the table on every init path and never delete it. Conditional or later
  # creation cannot prove presence.
  instance own = Backward[target: func_id], edge: own_stack_edge

  rule own.seed(f, f) do
    ets_new(func: f, name: t)
    t != "dynamic"
  end

  rule own.seed(f, f) do
    call_result(func: f, callee: c, target: t)
    t != ""
    fails_on_missing_table(c)
  end

  rule own.seed(f, f), do: call_result(func: f, callee: {:mfa, ":ets", "lookup_element", 3})

  @doc "What init/1 runs on every path through it, in its own process."
  relation init_always_runs(mod: module_name, func: func_id)

  rule init_always_runs(m, i), do: init_function(m, i)

  rule init_always_runs(m, g) do
    init_always_runs(m, f)
    unconditional_call_edge(f, g)
    not runs_elsewhere(f, g)
    function_def(func: g)
  end

  @doc """
  `mod`'s process always holds `table`: every path through its init/1
  makes it and nothing deletes it (`Argus.Rules.Analyses.Ets`'s may_hold_table asks some
  path, the reporting direction).
  """
  relation always_holds_table(table: symbol, mod: module_name)

  rule always_holds_table(t, m) do
    ets_new(n, g, t)
    t != "dynamic"
    not conditional_call(n)
    init_always_runs(m, g)
    not table_deleted(t)
  end

  relation table_deleted(table: symbol)

  rule table_deleted(t) do
    ets_operation(id: w, table_ref: t, operation: "delete")
    table_drop_call(w)
  end

  relation reached_by_other(func: func_id, mod: module_name)

  rule reached_by_other(f, m) do
    always_holds_table(mod: m)
    process_entry(m2, c)
    m2 != m
    own.reaches(c, f)
  end

  relation in_owner(func: func_id, table: symbol)

  rule in_owner(f, t) do
    always_holds_table(t, m)
    process_entry(m, c)
    own.reaches(c, f)
    not reached_by_other(f, m)
    function_def(func: f, exported: 0) or process_entry(m, f)
  end

  @doc """
  A literal-key row inserted on every init path, directly or through unconditional
  helpers, with no possible removal of that key or clearing of the table. Conditional
  seeding does not qualify.
  """
  relation seeded_row(table: symbol, key: symbol)

  rule seeded_row(t, k) do
    always_holds_table(t, m)
    ets_operation(id: w, func: g, table_ref: t, operation: op, kind: "write")
    ets_insert_operation(op)
    ets_key(w, {:literal, k})
    not conditional_call(w)
    init_always_runs(m, g)
    not removes_literal_key(t, k)
  end

  relation removes_literal_key(table: symbol, key: symbol)

  # A key may be removed explicitly, through an unknown key, or by clearing the table.
  # Clearing covers every literal key in that table.
  rule removes_literal_key(t, k) do
    ets_operation(id: w, table_ref: t, operation: op, kind: "write")
    ets_key(w, {:literal, k})
    ets_removal_operation(op)
  end

  rule removes_literal_key(t, k) do
    ets_operation(id: w, table_ref: t, operation: op, kind: "write")
    ets_key(id: w, key: key)
    key != {:literal, _}
    ets_removal_operation(op)
    ets_operation(id: w2, table_ref: t)
    ets_key(w2, {:literal, k})
  end

  rule removes_literal_key(t, k) do
    ets_operation(table_ref: t, operation: op, kind: "write")
    ets_removes_every_key(op)
    ets_operation(id: w2, table_ref: t)
    ets_key(w2, {:literal, k})
  end

  rule own.seed(f, f) do
    ets_operation(func: f, table_ref: t, kind: "write")
    t != "dynamic"
  end

  @doc """
  Call guards

  A try must cover the call and handle its failure class: exit for process calls, error
  for BIF/ETS failures. After-only and re-raising handlers do not guard; Erlang catch
  expressions accept every class.
  """
  relation guarded_site(site: instr_id)

  rule guarded_site(site), do: guarded_here(site: site)

  rule guarded_site(site) do
    call_result(id: site, func: f, raises: class)
    guarded_by_callers(f, class)
  end

  @doc """
  The try in the site's own function that guards it, and where its
  handler ends: the evidence frame's span.
  """
  relation guarded_here(site: instr_id, span_end: span_end)

  rule guarded_here(site, span_end) do
    call_result(id: site, raises: way)
    try_covers(id: id, call: site)
    takes_raised(id, way)
    catch_class(id: id, span_end: span_end)
  end

  @doc """
  Caller-provided guards

  A function is guarded for a class when every entry path crosses a matching try in the
  same process. Exports and potentially spawned closures are independent entries.
  Compute the complement with `ForwardUnguardedSet`: functions reachable without such a
  guard.
  """
  relation guarded_by_callers(func: func_id, class: raise_way)

  rule guarded_by_callers(f, class) do
    called_internally(f)
    raised_class(class)
    not exposed.reaches(f, {:raises, class})
  end

  @doc """
  A private function the program calls, or a closure it builds: one
  with no way in is dead, not guarded.
  """
  relation called_internally(func: func_id)

  rule called_internally(g) do
    call_instr(callee: g)
    function_def(func: g, exported: 0)
  end

  rule called_internally(g), do: closure_def(closure_func: g)

  @doc "The classes the program's sites raise: what the walk asks about."
  relation raised_class(class: raise_way), inline: true

  rule raised_class(class), do: call_result(raises: class)

  # What a walk asks a guard for: one that takes what a call raising `way` raises, or
  # any try at all, whatever it catches. A handler's class is neither, so it cannot
  # be handed where the call's way is meant.
  type guard_asked :: raises(way: raise_way) | any_try()

  instance exposed = ForwardUnguardedSet[kind: guard_asked]

  rule exposed.root(f, {:raises, class}) do
    api_export(f)
    raised_class(class)
  end

  rule exposed.root(g, {:raises, class}) do
    closure_def(f, g)
    starts_process(f)
    raised_class(class)
  end

  rule exposed.guarded(call, {:raises, way}) do
    try_covers(id: id, call: call)
    takes_raised(id, way)
  end

  rule exposed.guarded_edge(f, g, {:raises, way}) do
    try_covers_closure(id, f, g)
    takes_raised(id, way)
  end

  # Ask for any try to test whether every incoming path has one, regardless of what it
  # catches. Distinguish absent handlers from incompatible handlers.
  rule exposed.root(f, {:any_try}), do: api_export(f)

  rule exposed.root(g, {:any_try}) do
    closure_def(f, g)
    starts_process(f)
  end

  rule exposed.guarded(call, {:any_try}), do: try_covers(call: call)

  rule exposed.guarded_edge(f, g, {:any_try}), do: try_covers_closure(func: f, closure: g)

  relation starts_process(func: func_id)

  rule starts_process(f) do
    process_start(func: f, kind: kind)
    kind != "server"
  end

  rule starts_process(f), do: hands_funs_off(f)

  @doc """
  The one site in question, its result dropped or the call made bare,
  and the population (`scope`) it is judged in.
  """
  relation result_ignored(site: instr_id, func: func_id, callee: func_id, scope: symbol)
  relation called_bare(site: instr_id, func: func_id, callee: func_id, scope: symbol)

  rule result_ignored(site: site, func: f, callee: c, scope: scope) do
    program_site(site: site, func: f, callee: c, fate: "ignored")
    judged_in(site, "result_checked", scope)
  end

  rule called_bare(site: site, func: f, callee: c, scope: scope) do
    program_site(site: site, func: f, callee: c, guard: "bare")
    judged_in(site, "exception_guarded", scope)
  end

  # How a function is believed to treat a failing call: by its result, or by an exception.
  type belief :: one_of("exception_guarded", "result_checked")

  @doc "How each site stands with each belief, and on what target."
  relation stance(site: instr_id, callee: func_id, belief: belief, side: symbol, target: symbol),
    inline: true

  rule stance(site: site, callee: c, belief: "result_checked", side: "agree", target: t) do
    program_site(site: site, callee: c, fate: "used", target: t)
  end

  rule stance(site: site, callee: c, belief: "result_checked", side: "deviate", target: t) do
    program_site(site: site, callee: c, fate: "ignored", target: t)
  end

  rule stance(site: site, callee: c, belief: "exception_guarded", side: "agree", target: t) do
    program_site(site: site, callee: c, guard: "try", target: t)
  end

  rule stance(site: site, callee: c, belief: "exception_guarded", side: "deviate", target: t) do
    program_site(site: site, callee: c, guard: "bare", target: t)
  end

  @doc """
  A scope some of whose sites agree: a deviant in it is judged by its
  own.
  """
  relation own_convention(callee: func_id, belief: belief, scope: symbol), inline: true

  rule own_convention(c, b, t), do: stance(callee: c, belief: b, side: "agree", target: t)

  relation judged_in(site: instr_id, belief: belief, scope: symbol)

  rule judged_in(site, b, t) do
    stance(site: site, callee: c, belief: b, side: "deviate", target: t)
    own_convention(c, b, t)
  end

  @doc """
  Context for unguarded sites
  `try`: locally covered, but the handler catches other classes or re-raises; `caught`
  lists its classes.
  `callers`: every entry path crosses a try, but some catch the wrong class.
  `none`: some entry path crosses no try.
  """
  relation bare_cover(site: instr_id, cover: symbol, caught: symbol)

  rule bare_cover(site, "try", caught) do
    deviant_site(site)
    try_covers(call: site)
    caught_upto(site, 3, caught)
  end

  rule bare_cover(site, "callers", "") do
    deviant_site(site)
    not try_covers(call: site)
    program_call(site: site, func: f)
    covered_on_every_way_in(f)
  end

  rule bare_cover(site, "none", "") do
    deviant_site(site)
    not try_covers(call: site)
    program_call(site: site, func: f)
    not covered_on_every_way_in(f)
  end

  relation deviant_site(site: instr_id), inline: true

  rule deviant_site(site), do: bare_where_most_are_guarded(site: site)

  relation covered_on_every_way_in(func: func_id)

  rule covered_on_every_way_in(f) do
    called_internally(f)
    not exposed.reaches(f, {:any_try})
  end

  @doc """
  The classes the tries covering a deviant site take, joined in a fixed
  order: `caught_upto(site, i, s)` has looked at the first `i`.
  """
  relation class_order(i: number, class: exception_class)

  facts class_order: [{0, "error"}, {1, "exit"}, {2, "throw"}]

  relation deviant_catches(site: instr_id, class: exception_class)

  rule deviant_catches(site, class) do
    deviant_site(site)
    try_covers(id: id, call: site)
    try_takes(id, class)
  end

  relation caught_upto(site: instr_id, i: number, caught: symbol)

  rule caught_upto(site, 0, "") do
    deviant_site(site)
    try_covers(call: site)
  end

  rule caught_upto(site, i + 1, c) do
    caught_upto(site, i, "")
    class_order(i, c)
    deviant_catches(site, c)
  end

  rule caught_upto(site, i + 1, s <> " " <> c) do
    caught_upto(site, i, s)
    s != ""
    class_order(i, c)
    deviant_catches(site, c)
  end

  rule caught_upto(site, i + 1, s) do
    caught_upto(site, i, s)
    class_order(i, c)
    not deviant_catches(site, c)
  end

  @doc "Attach conforming call sites as evidence of the convention used to judge the outlier."
  relation handling_site(
             callee: func_id,
             belief: belief,
             site: instr_id,
             func: func_id,
             guard: symbol,
             guard_end: span_end,
             target: symbol
           ),
           prefer: [by: [:site, :belief]]

  output handling_site

  # `guard` is "here" for a try in the site's own function, with the
  # handler's end, and "callers" for a site its callers guard: one with
  # no try of its own.
  rule handling_site(
         callee: callee,
         belief: "exception_guarded",
         site: site,
         func: f,
         guard: "here",
         guard_end: guard_end,
         target: t
       ) do
    inconsistent_handling(callee: callee, belief: "exception_guarded", target: t)
    program_site(site: site, func: f, callee: callee, guard: "try", target: t)
    guarded_here(site, guard_end)
  end

  rule handling_site(
         callee: callee,
         belief: "exception_guarded",
         site: site,
         func: f,
         guard: "callers",
         guard_end: {:unended},
         target: t
       ),
       tier: 1 do
    inconsistent_handling(callee: callee, belief: "exception_guarded", target: t)
    program_site(site: site, func: f, callee: callee, guard: "try", target: t)
  end

  rule handling_site(
         callee: callee,
         belief: "result_checked",
         site: site,
         func: f,
         guard: "",
         guard_end: {:unended},
         target: t
       ) do
    inconsistent_handling(callee: callee, belief: "result_checked", target: t)
    program_site(site: site, func: f, callee: callee, fate: "used", target: t)
  end
end
