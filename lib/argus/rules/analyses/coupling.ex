defmodule Argus.Rules.Analyses.Coupling do
  @moduledoc """
  Relationships that become stale across supervisor branches: registrations lost on
  restart, cached pids, incompatible restart policies, and competing restart
  authorities. one_for_one preserves siblings; rest_for_one preserves earlier children.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.Signals
  include Argus.Rules.Clientlib.ProcessStatem
  include Argus.Rules.Clientlib.Tooling
  include Argus.Rules.Clientlib.RestartState
  include Argus.Rules.Clientlib.Answers

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # ══ A registration a sibling's restart loses ═══════════════════════
  #
  # docs/analyses/coupling.md#restart-isolation is the model.

  @doc """
  A one_for_one sibling registers during startup. If the registration holder restarts
  alone, it loses the registration and the surviving sibling does not register again.
  """
  relation lost_registration(supervisor: module_name, caller: module_name, keeper: module_name)

  rule lost_registration(sup, caller, keeper) do
    restarted_apart(sup, caller, keeper)
    registers_with(caller, keeper)
    not only_own_instances(caller, {:mod, keeper})
    not linked({:mod, caller}, {:mod, keeper})
    not recovers_registrations(caller, keeper)
  end

  @doc """
  sup is a one_for_one supervisor and the two modules sit in different
  branches of it, so the restart of one leaves the other running.
  """
  relation restarted_apart(supervisor: module_name, a: module_name, b: module_name)

  rule restarted_apart(sup, a, b) do
    supervisor(sup, "one_for_one")
    child_subtree({:mod, sup}, a_branch, a)
    child_subtree({:mod, sup}, b_branch, b)
    a_branch != b_branch
  end

  @doc """
  A request made during the caller's once phase that the keeper stores in a table,
  monitor, state, dictionary, or external code (`holds_in`). Per-use requests are
  excluded. Restarting either side alone can lose the relationship or leave an old
  registration.
  """
  relation registers_with(caller: symbol, keeper: module_name), inline: true

  rule registers_with(caller, keeper), do: holds_in(a: caller, b: keeper)

  @doc """
  The caller makes every request the keeper's restart loses again when
  it learns of the restart: the protocol the finding's help recommends.
  """
  relation recovers_registrations(caller: symbol, keeper: module_name)

  rule recovers_registrations(a, b) do
    registers_with(a, b)
    not unrecovered_request(a, b)
  end

  relation unrecovered_request(caller: symbol, keeper: module_name)

  rule unrecovered_request(a, b) do
    holds_in(a: a, b: b, func: g)
    not remakes_on_restart(a, b, g)
  end

  @doc """
  The caller learns that the keeper restarted, and what its handler runs
  for the news runs g, the function making the request, again: the
  clause for the news's tag; code no clause is picked for, where the
  handler has no clause for that tag; or whatever the handler takes,
  where the keeper computes the message.
  """
  relation remakes_on_restart(caller: module_name, keeper: module_name, func: func_id)

  rule remakes_on_restart(a, b, g) do
    holds_in(a: a, b: b, func: g)
    restart_news(caller: a, keeper: b, handler: h, tag: {:tag, tag})
    clause_remakes(caller: a, handler: h, tag: {:tag, tag}, func: g)
  end

  # A handler that compares its message with the news's tag anywhere has a
  # clause for it, and the news may never reach the code no clause is picked for.
  rule remakes_on_restart(a, b, g) do
    holds_in(a: a, b: b, func: g)
    restart_news(caller: a, keeper: b, handler: h, tag: {:tag, tag})
    clause_remakes(caller: a, handler: h, tag: {:any}, func: g)
    not callback_tag(func: h, tag: tag)
  end

  rule remakes_on_restart(a, b, g) do
    holds_in(a: a, b: b, func: g)
    restart_news(caller: a, keeper: b, handler: h, tag: {:any})
    remakes_whatever(a, h, g)
  end

  @doc """
  How the caller learns that the keeper restarted, and the handler of its
  own that takes the news: the :DOWN of a monitor on the keeper's
  process, or the call or cast the keeper's start code makes to the
  caller, with its tag, or `any()` where the keeper computes the message.
  """
  relation restart_news(
             caller: module_name,
             keeper: symbol,
             handler: func_id,
             tag: clause_tag
           )

  rule restart_news(caller: a, keeper: b, handler: h, tag: {:tag, ":DOWN"}) do
    monitors_keeper(a, b)
    clause_callback(a, h, "info")
  end

  rule restart_news(caller: a, keeper: b, handler: h, tag: tag) do
    told_by(caller: a, keeper: b, kind: "cast", tag: tag)
    clause_callback(a, h, "cast")
  end

  rule restart_news(caller: a, keeper: b, handler: h, tag: tag) do
    told_by(caller: a, keeper: b, kind: "call", tag: tag)
    handle_call_function(a, h)
  end

  @doc "The keeper's start code makes the caller a request of this kind and tag."
  relation told_by(caller: module_name, keeper: symbol, kind: handler_kind, tag: clause_tag)

  rule told_by(caller: a, keeper: b, kind: kind, tag: tag) do
    once_request(a: b, b: {:mod, a}, kind: kind, tag: tag)
  end

  @doc """
  Whatever message the handler takes, it runs g again: each clause its
  head names does, and so does the code no clause is picked for, where a
  clause takes a message by its shape or takes any.
  """
  relation remakes_whatever(caller: symbol, handler: func_id, func: func_id)

  rule remakes_whatever(a, h, g) do
    clause_remakes(caller: a, handler: h, func: g)
    not takes_without_remaking(a, h, g)
  end

  relation takes_without_remaking(caller: symbol, handler: func_id, func: func_id)

  rule takes_without_remaking(a, h, g) do
    clause_remakes(caller: a, handler: h, func: g)
    callback_tag_shape(func: h, tag: tag)
    not clause_remakes(caller: a, handler: h, tag: {:tag, tag}, func: g)
  end

  rule takes_without_remaking(a, h, g) do
    clause_remakes(caller: a, handler: h, func: g)
    callback_total(func: h) or callback_open(func: h)
    not clause_remakes(caller: a, handler: h, tag: {:any}, func: g)
  end

  @doc "A function of the caller's process monitors the keeper's process."
  relation monitors_keeper(caller: symbol, keeper: module_name)

  rule monitors_keeper(a, b) do
    registers_with(a, b)
    signal_target(func: f, signal: "monitor", process: p)
    server_process(p, {:mod, b})
    function_def(func: f, mod: a) or once_code(a, f)
  end

  @doc """
  The clause of a's handler h for `tag` runs g, a function making a
  request a's keeper holds: g is the handler, with the request in that
  clause; a call the clause makes reaches g on a's stack; or the clause
  sends a's process a message whose clause runs g. Under `any()`, the
  code of h that no clause is picked for does: a call or a message made
  on a path that establishes no tag.
  """
  relation clause_remakes(caller: symbol, handler: func_id, tag: clause_tag, func: func_id)

  rule clause_remakes(caller: a, handler: g, tag: {:tag, tag}, func: g) do
    holds_in(a: a, b: b, func: g)
    request_site(func: g, site: site, mod: {:mod, b})
    clause_call(site, g, tag)
  end

  rule clause_remakes(caller: a, handler: h, tag: {:tag, tag}, func: g) do
    holds_in(a: a, func: g)
    handler_function(a, h)
    clause_call(c, h, tag)
    call_instr(h, k, c)
    not runs_elsewhere(h, k)
    once_path.reaches(k, g)
  end

  # A call that hands the whole message on is the callee's clauses', not this code's.
  rule clause_remakes(caller: a, handler: h, tag: {:any}, func: g) do
    holds_in(a: a, func: g)
    handler_function(a, h)
    call_instr(h, k, c)
    not clause_call(id: c, func: h)
    not hands_on(mod: a, func: h, callee: k, site: c)
    not runs_elsewhere(h, k)
    once_path.reaches(k, g)
  end

  rule clause_remakes(caller: a, handler: h, tag: part, func: g) do
    enters(from: {:from, h}, part: part, mod: a, func: h2, tag: tag2)
    clause_remakes(caller: a, handler: h2, tag: {:tag, tag2}, func: g)
  end

  @doc """
  All resolved calls from `from` to `to` use privately started instances
  (private_module_dependency). Restarting the supervisor's instance does not affect them.
  """
  relation only_own_instances(from: module_name, to: module)

  rule only_own_instances(from, to), do: private_module_dependency(from, to)

  @doc """
  The two modules' processes are linked, one way or the other: an exit
  propagates through the link and both restart together.
  """
  relation linked(a: module, b: module)

  rule linked({:mod, a}, b), do: links_to(a, b)
  rule linked(a, {:mod, b}), do: links_to(b, a)

  @doc """
  Links from `from` to `to`: supervisor-child links, and a link to a pid, which
  points-to resolves. A link names no module in its code: `link/1` refuses an atom.
  """
  relation links_to(from: module_name, to: module)

  rule links_to(sup, {:mod, child}), do: supervisor_child(supervisor: sup, child_mod: child)

  rule links_to(from, to) do
    signal_target(func: func, signal: "link", process: pid)
    function_def(func: func, mod: from)
    server_process(pid, to)
  end

  # The caller's once-phase step that registers with the keeper, directly or through
  # helpers/client APIs. Anchor in the caller's startup or continuation code. The
  # backward traversal uses the same edges as `once_code`.
  instance once_path = Backward[target: func_id]

  rule once_path.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule once_path.seed(g, g), do: holds_in(func: g)

  relation step_site(
             caller: module_name,
             keeper: module_name,
             site: instr_id,
             how: symbol,
             store: code_place
           )

  rule step_site(caller: caller, keeper: keeper, site: site, how: how, store: store) do
    lost_registration(caller: caller, keeper: keeper)
    holds_in(a: caller, b: keeper, func: func, tag: tag, how: how, store: store)
    start_callback(caller, func)
    request_site(func: func, site: site, mod: {:mod, keeper}, tag: tag)
  end

  rule step_site(caller: caller, keeper: keeper, site: site, how: how, store: store) do
    lost_registration(caller: caller, keeper: keeper)
    holds_in(a: caller, b: keeper, func: func, tag: tag, how: how, store: store)
    once_phase_site(caller, func, site)
    request_site(func: func, site: site, mod: {:mod, keeper}, tag: tag)
  end

  rule step_site(caller: caller, keeper: keeper, site: step, how: how, store: store) do
    lost_registration(caller: caller, keeper: keeper)
    holds_in(a: caller, b: keeper, func: func, how: how, store: store)
    once_step(mod: caller, site: step, callee: callee)
    once_path.reaches(callee, func)
  end

  @doc """
  The instruction of func that makes the request to mod's process, a
  call's or a cast's, with the tag it carries.
  """
  relation request_site(func: func_id, site: instr_id, mod: module, tag: clause_tag)

  rule request_site(func: func, site: site, mod: mod, tag: tag) do
    sync_request_at(func: func, site: {:at, site}, mod: mod, tag: tag)
  end

  rule request_site(func: func, site: site, mod: mod, tag: tag) do
    async_request_at(func: func, site: {:at, site}, mod: mod, tag: tag)
  end

  relation holds_site(
             caller: module_name,
             keeper: module_name,
             site: code_place,
             how: symbol,
             store: code_place
           ),
           prefer: [by: [:caller, :keeper, :how]]

  rule holds_site(caller: caller, keeper: keeper, site: {:at, site}, how: how, store: store) do
    step_site(caller: caller, keeper: keeper, site: site, how: how, store: store)
  end

  # If no once-phase call instruction anchors the request, use the reaching start
  # callback. Every holds_in result retains an anchor; anchor selection does not choose
  # the stored relationship.
  rule holds_site(
         caller: caller,
         keeper: keeper,
         site: {:function, start},
         how: how,
         store: store
       ),
       tier: 1 do
    lost_registration(caller: caller, keeper: keeper)
    holds_in(a: caller, b: keeper, func: func, how: how, store: store)
    start_callback(caller, start)
    once_path.reaches(start, func)
  end

  @doc """
  Sibling dependency output
  `restart_isolation`: one_for_one branches with a stored relationship. Detail
  identifies storage kind; witness identifies the keeper's storage; site identifies the
  caller's once-phase request.
  `restart_policy`: a permanent child depends on a sibling that may not restart. Detail
  is that sibling's policy.
  `cached_pid`: init caches a named sibling's pid and handlers use it under
  one_for_one. Detail is empty.
  For the last two, witness and site identify the caller function. Findings deduplicate
  by (sup, caller, callee, reason).
  `basis` is `resolved` for known call/cast targets, `inferred` for module-level
  dependencies, or `doubted` when only that inference exists and the process-role prior
  is at most 0.3. Doubted findings have lower severity; `permille` retains confidence.
  Restart-isolation rows are always resolved.
  """
  relation dependency_resolved(from: module_name, to: module)

  rule dependency_resolved(f, t), do: module_sync_dependency(from_mod: f, to_mod: t)

  rule dependency_resolved(f, t) do
    function_def(func: w, mod: f)
    reaches_async_dependency(w, t)
    {:mod, f} != t
  end

  # The most confidence, in thousandths, that a module fronts a process
  # at which a dependency only inferred on it is doubted. The prior is
  # then at least as sure that the module fronts none as the 0.7 its
  # question's calibration measured (`Argus.Priors.Questions.ProcessRole`).
  @doubted_permille 300

  relation dependency_doubted(from: module_name, to: module_name, permille: number)

  rule dependency_doubted(f, t, p) do
    stateful_module_dependency(from_mod: f, to_mod: {:mod, t})
    not dependency_resolved(f, {:mod, t})
    prior_talks_to_process(t, p)
    p <= @doubted_permille
  end

  relation dependency_basis(from: module_name, to: module, basis: symbol, permille: number),
    prefer: [by: [:from, :to]]

  rule dependency_basis(from: f, to: t, basis: "resolved", permille: 0) do
    dependency_resolved(f, t)
  end

  rule dependency_basis(from: f, to: {:mod, t}, basis: "doubted", permille: p) do
    dependency_doubted(f, t, p)
  end

  rule dependency_basis(from: f, to: t, basis: "inferred", permille: 0), tier: 1 do
    stateful_module_dependency(from_mod: f, to_mod: t)
  end

  relation sibling_dependency(
             supervisor: module_name,
             caller: module_name,
             callee: symbol,
             reason: symbol,
             detail: symbol,
             supervisor_site: where,
             witness: code_place,
             site: code_place,
             basis: symbol,
             permille: number
           )

  output sibling_dependency

  # Require a source site for the supervisor. Mark retention inferred from external code,
  # preferring direct program evidence when available.
  rule sibling_dependency(
         supervisor: sup,
         caller: caller,
         callee: keeper,
         reason: "restart_isolation",
         detail: how,
         supervisor_site: sup_site,
         witness: store,
         site: site,
         basis: basis,
         permille: 0
       ) do
    lost_registration(sup, caller, keeper)
    supervisor_site(sup, sup_site)
    chosen_keeping(caller, keeper, how)
    holds_site(caller: caller, keeper: keeper, site: site, how: how, store: store)
    keeping_basis(how, basis)
  end

  relation chosen_keeping(caller: module_name, keeper: module_name, how: symbol)

  rule chosen_keeping(caller, keeper, how) do
    holds_site(caller: caller, keeper: keeper, how: how)
    keeping_basis(how, "resolved")
  end

  rule chosen_keeping(caller, keeper, "handed") do
    holds_site(caller: caller, keeper: keeper, how: "handed")
    not shown_keeping(caller, keeper)
  end

  relation shown_keeping(caller: module_name, keeper: module_name)

  rule shown_keeping(caller, keeper) do
    holds_site(caller: caller, keeper: keeper, how: how)
    keeping_basis(how, "resolved")
  end

  relation keeping_basis(how: symbol, basis: symbol)

  facts keeping_basis: [
          {"table", "resolved"},
          {"monitor", "resolved"},
          {"state", "resolved"},
          {"dictionary", "resolved"},
          {"handed", "inferred"}
        ]

  # Permanent children depending on non-restarting siblings
  #
  # Transient children do not restart after normal stops; temporary children never
  # restart. Keep witnesses and deduplicate by supervisor, permanent child, and sibling.

  @doc """
  A permanent child depends on a sibling whose restart policy can leave
  it down, and keeps running against a process that no longer exists.
  """
  relation dependency_on_unrestarted_sibling(
             supervisor: module_name,
             child: module_name,
             sibling: module_name,
             restart: symbol,
             witness: func_id
           )

  rule dependency_on_unrestarted_sibling(
         supervisor: sup,
         child: child,
         sibling: sibling,
         restart: restart,
         witness: witness
       ) do
    restart_policy({:mod, sup}, child, "permanent")
    may_stay_down(sup, sibling, restart)
    stateful_module_dependency(child, {:mod, sibling}, witness)
    not teardown_only(witness)
    not only_own_instances(child, {:mod, sibling})
  end

  @doc """
  A witness reached only from terminate/2, including closures built there.
  Teardown-only use does not create an ongoing sibling dependency. Any other visible
  root disqualifies it. Known limit: an unreachable intra-module cycle may also be
  classified as teardown-only.
  """
  relation teardown_only(witness: func_id)

  rule teardown_only(w) do
    sibling_witness(w)
    not runs_outside_teardown(w)
  end

  relation sibling_witness(witness: func_id)

  rule sibling_witness(w) do
    restart_policy({:mod, sup}, child, "permanent")
    may_stay_down(supervisor: sup, sibling: sibling)
    stateful_module_dependency(child, {:mod, sibling}, w)
  end

  instance teardown_reach = Backward[target: func_id], edge: call_edge

  rule teardown_reach.seed(w, w), do: sibling_witness(w)

  relation runs_outside_teardown(witness: func_id)

  rule runs_outside_teardown(w) do
    teardown_reach.reaches(root, w)
    function_def(func: root, name: name)
    name != "terminate"
    not call_edge(callee: root)
  end

  @doc """
  A child whose restart policy may leave it stopped. Unresolved start_child targets do
  not identify a sibling.
  """
  relation may_stay_down(supervisor: module_name, sibling: module_name, restart: symbol)

  rule may_stay_down(sup, sibling, restart) do
    restart_policy({:mod, sup}, sibling, restart)
    leaves_down(restart)
  end

  @doc "A restart policy under which a child can exit and stay gone."
  relation leaves_down(restart: symbol)

  facts leaves_down: [{"transient"}, {"temporary"}]

  # A supervisor with no site of its own is not reported.
  rule sibling_dependency(
         supervisor: sup,
         caller: child,
         callee: sibling,
         reason: "restart_policy",
         detail: restart,
         supervisor_site: sup_site,
         witness: {:function, witness},
         site: {:function, witness},
         basis: basis,
         permille: permille
       ) do
    dependency_on_unrestarted_sibling(
      supervisor: sup,
      child: child,
      sibling: sibling,
      restart: restart,
      witness: witness
    )

    supervisor_site(sup, sup_site)
    dependency_basis(from: child, to: {:mod, sibling}, basis: basis, permille: permille)
  end

  # Cached sibling pids under one_for_one
  #
  # A restarted sibling has a new pid. Name-based calls can resolve it again;
  # rest_for_one or one_for_all may instead restart the holder with it.

  @doc """
  Init caches a sibling's pid and handlers reuse it. Under one_for_one, the sibling can
  restart alone, leaving calls to the cached pid failing and sends undelivered.
  """
  relation cached_sibling_pid(
             supervisor: module_name,
             mod: module_name,
             name: symbol,
             init: func_id
           )

  rule cached_sibling_pid(supervisor: sup, mod: mod, name: name, init: init) do
    caches_pid(mod, init, name)
    sibling_restarts_alone(sup, mod, name)
    handler_calls_cached_pid(mod, name)
  end

  @doc """
  mod's init/1 looks up the process registered under a literal `name`
  (whereis).
  """
  relation caches_pid(mod: module_name, init: func_id, name: symbol)

  rule caches_pid(mod, init, name) do
    init_function(mod, init)
    name_lookup(func: init, api: "whereis", key: {:literal, name})
  end

  @doc """
  `mod` and the process identified by `name` are one_for_one siblings. The named
  sibling can restart independently of mod.
  """
  relation sibling_restarts_alone(supervisor: module_name, mod: module_name, name: symbol)

  rule sibling_restarts_alone(sup, mod, name) do
    supervisor_child(supervisor: sup, child_mod: mod)
    supervisor(sup, "one_for_one")
    child_named(sup, name)
  end

  @doc "`name` is a child of sup's module or registered name."
  relation child_named(supervisor: module_name, name: symbol), inline: true

  rule child_named(sup, name), do: supervisor_child(supervisor: sup, child_mod: name)
  rule child_named(sup, name), do: supervisor_child_name(supervisor: sup, name: name)

  # A child's own start names it, where the spec says no name.
  rule child_named(sup, name) do
    supervisor_child(supervisor: sup, child_mod: child)
    named_process(child, name)
  end

  @doc """
  A handler calls the pid init cached for `name`: its target is the state field init
  filled with the lookup's answer, directly or handed to the helper whose call it is.
  The name itself kept in the state, or handed on, reaches the same process through
  points-to but is looked up at each call, and is no evidence. If the name has no known
  process, an unresolved pid call serves as the fallback.
  """
  relation handler_calls_cached_pid(mod: module_name, name: symbol)

  rule handler_calls_cached_pid(mod, name) do
    handler_function(mod, handler)
    pid_target(func: handler, anchor: anchor, site: site, process: pid)
    named_pid(name, pid)
    targets_cached_field(mod: mod, handler: handler, anchor: anchor, site: site, name: name)
  end

  @doc "init/1 of `mod` keeps what its lookup of `name` answered under `field`."
  relation cached_field(mod: module_name, name: symbol, field: symbol)

  rule cached_field(mod, name, field) do
    caches_pid(mod, init, name)
    field_store(func: init, field: field, source: {:name, name})
  end

  @doc """
  The pid use at `site`, reached from `handler`'s call at `anchor`, is a load of a field
  init cached `name`'s pid under: in the handler, or in the helper it hands the load.
  """
  relation targets_cached_field(
             mod: module_name,
             handler: func_id,
             anchor: instr_id,
             site: instr_id,
             name: symbol
           )

  rule targets_cached_field(mod: mod, handler: h, anchor: a, site: site, name: name) do
    pid_target(func: h, anchor: a, site: site)
    pid_use(id: site, func: h, source: {:load, ld})
    field_load(func: h, load: ld, field: field)
    cached_field(mod, name, field)
  end

  rule targets_cached_field(mod: mod, handler: h, anchor: a, site: site, name: name) do
    pid_target(func: h, anchor: a, site: site)
    pid_use(id: site, func: g, source: {:param, k})
    call_arg_var(id: a, caller: h, callee: g, arg_pos: k, via: "call", source: {:load, ld})
    field_load(func: h, load: ld, field: field)
    cached_field(mod, name, field)
  end

  rule handler_calls_cached_pid(mod, name) do
    caches_pid(mod: mod, name: name)
    handler_function(mod, handler)
    not named_pid(name: name)
    calls_unknown_pid(handler)
  end

  @doc "func calls or casts to a pid the extractor could not name."
  relation calls_unknown_pid(func: func_id), inline: true

  rule calls_unknown_pid(func), do: sync_call(func, {:dynamic})
  rule calls_unknown_pid(func), do: async_cast(func, {:dynamic})

  # The handler hands the pid to a helper of its module, which calls it.
  rule calls_unknown_pid(func) do
    call_edge(func, helper)
    in_module(func, mod)
    in_module(helper, mod)
    sync_call(helper, {:dynamic}) or async_cast(helper, {:dynamic})
  end

  # A supervisor with no site of its own is not reported.
  rule sibling_dependency(
         supervisor: sup,
         caller: mod,
         callee: name,
         reason: "cached_pid",
         detail: "",
         supervisor_site: sup_site,
         witness: {:function, init},
         site: {:function, init},
         basis: "resolved",
         permille: 0
       ) do
    cached_sibling_pid(supervisor: sup, mod: mod, name: name, init: init)
    supervisor_site(sup, sup_site)
  end

  # rest_for_one ownership inversion
  #
  # A later child starts processes under an earlier sibling. Restarting the later child
  # leaves its old workers alive and may create duplicates, because rest_for_one
  # preserves earlier children.

  @doc """
  Under rest_for_one, a later child starts processes under an earlier sibling.
  Restarting the later child leaves those processes alive and starts duplicates.
  """
  relation orphaned_children(
             supervisor: module_name,
             owner: module_name,
             owner_pos: number,
             holder: module_name,
             holder_pos: number,
             start: instr_id,
             basis: symbol
           )

  rule orphaned_children(
         supervisor: sup,
         owner: owner,
         owner_pos: owner_pos,
         holder: holder,
         holder_pos: holder_pos,
         start: start,
         basis: basis
       ) do
    restarts_only_later_children(sup)
    runs_in_child(sup, owner_pos, owner)
    starts_child(owner, start)
    not adopts_running_child(start)

    starts_under_earlier_child(
      start: start,
      supervisor: sup,
      owner_pos: owner_pos,
      holder_pos: holder_pos,
      basis: basis
    )

    child_at(sup, holder_pos, holder)
  end

  @doc """
  sup's strategy is rest_for_one: a child's restart restarts the
  children after it, not the ones before (shutdown's
  restarts_later_siblings also holds of one_for_all).
  """
  relation restarts_only_later_children(supervisor: module_name), inline: true

  rule restarts_only_later_children(sup), do: supervisor(sup, "rest_for_one")

  @doc """
  `mod` runs in the branch of sup's child at `pos`: the child or any
  module below it.
  """
  relation runs_in_child(supervisor: module_name, pos: number, mod: module_name)

  rule runs_in_child(sup, pos, mod) do
    supervisor_child(supervisor: sup, position: pos, child_mod: branch)
    child_subtree({:mod, sup}, branch, mod)
  end

  @doc """
  A function of `owner` starts a process under a supervisor at `start`:
  a start_child, a Task.Supervisor async or async_nolink.
  """
  relation starts_child(owner: module_name, start: instr_id)

  rule starts_child(owner, start) do
    function_def(func: func, mod: owner)
    supervisor_management_call(id: start, func: func, operation: op)
    child_creating_operation(op)
  end

  @doc """
  The start takes `{:error, {:already_started, pid}}` for success: the
  child is registered under a name, and a restarted owner adopts the one
  its last incarnation started instead of starting a second. The function
  making the start or its caller compares the error (start_error_compared,
  anywhere in the function, as `Argus.Rules.Analyses.Races`'s start_error_handled reads it).
  An anonymous child (a task, a worker without a name) is never
  already started, so its start is not one of these.
  """
  relation adopts_running_child(start: instr_id)

  rule adopts_running_child(start) do
    supervisor_management_call(id: start, func: f)
    start_error_compared(f, ":already_started")
  end

  rule adopts_running_child(start) do
    supervisor_management_call(id: start, func: f)
    call_edge(g, f)
    start_error_compared(g, ":already_started")
  end

  @doc """
  The process is started under an earlier sibling at holder_pos. `basis` uses
  sibling_dependency's evidence categories; "resolved" means a literal registered
  target.
  """
  relation starts_under_earlier_child(
             start: instr_id,
             supervisor: module_name,
             owner_pos: number,
             holder_pos: number,
             basis: symbol
           )

  rule starts_under_earlier_child(
         start: start,
         supervisor: sup,
         owner_pos: owner_pos,
         holder_pos: holder_pos,
         basis: "resolved"
       ) do
    supervisor_management_call(id: start, target: {:mod, name})
    supervisor_child_name(sup, holder_pos, name)
    supervisor_child(supervisor: sup, position: owner_pos)
    holder_pos < owner_pos
  end

  # Infer the holder when the management-call target is dynamic and exactly one earlier
  # sibling matches the supervisor API. Supervisor management calls are not represented
  # by `process_call_var`, so points-to cannot resolve this pid.
  rule starts_under_earlier_child(
         start: start,
         supervisor: sup,
         owner_pos: owner_pos,
         holder_pos: holder_pos,
         basis: "inferred"
       ) do
    supervisor_management_call(id: start, api: api, target: {:dynamic})
    sole_earlier_sibling_of_kind(supervisor: sup, pos: holder_pos, api: api, owner_pos: owner_pos)
  end

  @doc "sup's child at `pos` is `mod`."
  relation child_at(supervisor: module_name, pos: number, mod: module_name), inline: true

  rule child_at(sup, pos, mod) do
    supervisor_child(supervisor: sup, position: pos, child_mod: mod)
  end

  @doc """
  sup's child at `pos` runs `api`'s module and comes before the child at
  `owner_pos`.
  """
  relation earlier_sibling_of_kind(
             supervisor: module_name,
             pos: number,
             api: module_name,
             owner_pos: number
           )

  rule earlier_sibling_of_kind(supervisor: sup, pos: pos, api: api, owner_pos: owner_pos) do
    supervisor_child(supervisor: sup, position: pos, child_mod: api)
    supervisor_child(supervisor: sup, position: owner_pos)
    pos < owner_pos
  end

  @doc "... and is the only such child before `owner_pos`."
  relation sole_earlier_sibling_of_kind(
             supervisor: module_name,
             pos: number,
             api: module_name,
             owner_pos: number
           )

  rule sole_earlier_sibling_of_kind(supervisor: sup, pos: pos, api: api, owner_pos: owner_pos) do
    earlier_sibling_of_kind(supervisor: sup, pos: pos, api: api, owner_pos: owner_pos)
    not other_earlier_sibling_of_kind(supervisor: sup, pos: pos, api: api, owner_pos: owner_pos)
  end

  relation other_earlier_sibling_of_kind(
             supervisor: module_name,
             pos: number,
             api: module_name,
             owner_pos: number
           )

  rule other_earlier_sibling_of_kind(supervisor: sup, pos: pos, api: api, owner_pos: owner_pos) do
    earlier_sibling_of_kind(supervisor: sup, pos: pos, api: api, owner_pos: owner_pos)
    earlier_sibling_of_kind(supervisor: sup, pos: other, api: api, owner_pos: owner_pos)
    other != pos
  end

  relation rest_for_one_orphaned_children(
             supervisor: module_name,
             owner: module_name,
             holder: module_name,
             owner_pos: number,
             holder_pos: number,
             site: instr_id,
             basis: symbol
           )

  output rest_for_one_orphaned_children

  rule rest_for_one_orphaned_children(
         supervisor: sup,
         owner: owner,
         holder: holder,
         owner_pos: owner_pos,
         holder_pos: holder_pos,
         site: start,
         basis: basis
       ) do
    orphaned_children(
      supervisor: sup,
      owner: owner,
      owner_pos: owner_pos,
      holder: holder,
      holder_pos: holder_pos,
      start: start,
      basis: basis
    )
  end

  # Competing restart authorities
  #
  # A process starts and monitors a DynamicSupervisor child, then starts it again from a
  # :DOWN handler while the supervisor also restarts it. Resolve the supplied spec's
  # policy; temporary children are exempt. The monitor must target the started child's
  # pid.
  # Follow same-module helpers for starts, monitors, and :DOWN matching, including
  # gen_statem helpers. Seed traversal only at relevant start and monitor functions to
  # avoid materializing every intra-module path.
  instance module_reach = Backward[target: func_id], edge: same_module_edge

  rule module_reach.seed(s, s), do: dynamic_child(caller_func: s)
  rule module_reach.seed(m, m), do: monitors_started_child(func: m)

  @doc """
  A monitored child has two restart owners: its DynamicSupervisor and a process that
  restarts it from a DOWN handler.
  """
  relation two_restart_authorities(
             mod: module_name,
             supervisor: module,
             child: module_name,
             via: func_id,
             handler: func_id
           )

  rule two_restart_authorities(
         mod: mod,
         supervisor: sup,
         child: child,
         via: via,
         handler: handler
       ) do
    starts_and_monitors(mod: mod, supervisor: sup, child: child, via: via)
    down_handler(mod, handler)
    starts_supervised_again(handler, sup, child)
  end

  @doc """
  `via` reaches both a named child start under sup and a monitor of a supervised child.
  Exclude task children and unresolved children.
  """
  relation starts_and_monitors(
             mod: module_name,
             supervisor: module,
             child: module_name,
             via: func_id
           )

  rule starts_and_monitors(mod: mod, supervisor: sup, child: child, via: via) do
    function_def(func: via, mod: mod)
    module_reach.reaches(via, start)
    dynamic_child(sup, child, start)
    child != "dynamic"
    child != "Task"
    module_reach.reaches(via, monitor)
    monitors_started_child(func: monitor)
  end

  @doc """
  A monitor targeting a supervisor-started child, established by all-path answer
  origins through wrappers or by points-to reaching a possible DynamicSupervisor
  allocation.
  """
  relation monitors_started_child(id: instr_id, func: func_id)

  rule monitors_started_child(id, func) do
    monitor_answer(id: id, func: func)
    not monitors_other(id)
  end

  rule answer_demand(c, f), do: monitor_answer(func: f, call: c)

  @doc """
  The pid monitored at `id` may be something other than a child a
  supervisor's start_child started.
  """
  relation monitors_other(id: instr_id)

  rule monitors_other(id) do
    monitor_answer(id: id, call: c)
    call_opaque(c)
  end

  rule monitors_other(id) do
    monitor_answer(id: id, call: c, depth: k)
    call_origin(site: c, depth: j)
    k + j > 1
  end

  rule monitors_other(id) do
    monitor_answer(id: id, call: c)
    call_origin(site: c, origin: o)
    not supervisor_start_child(o)
  end

  @doc "A supervisor's start_child, which answers the child it started."
  relation supervisor_start_child(site: instr_id)

  rule supervisor_start_child(o) do
    call_site(id: o, callee_mod: "DynamicSupervisor", callee_func: "start_child")
  end

  rule supervisor_start_child(o) do
    call_site(id: o, callee_mod: "Supervisor", callee_func: "start_child")
  end

  rule monitors_started_child(id, func) do
    signal_target(id: id, func: func, signal: "monitor", process: pid)
    instance(pid, base)
    process_start(id: start, process: base)
    call_site(id: start, callee_mod: "DynamicSupervisor", callee_func: "start_child")
  end

  @doc """
  A function of mod that handles the message of a monitor's end: a
  `:DOWN`, or the tag a monitor of its own module names
  (`matches_down`), or a `handle_info/2` clause for a five-tuple headed
  by the tag a monitor taken in any module names. `matches_down` is read
  one module at a time, and a client helper that monitors with `tag:
  :worker_down` is seldom in the server's module.
  """
  relation down_handler(mod: module_name, handler: func_id)

  rule down_handler(mod, handler) do
    function_def(func: handler, mod: mod)
    matches_down(handler)
  end

  rule down_handler(mod, handler) do
    monitor_option(option: "tag", value: tag)
    callback_tag_shape(func: handler, callback: "handle_info", tag: tag, arity: {:arity, 5})
    function_def(func: handler, mod: mod)
  end

  @doc """
  The handler starts `child` under sup with a non-temporary restart policy, so the
  supervisor also restarts it.
  """
  relation starts_supervised_again(handler: func_id, supervisor: module, child: module_name)

  rule starts_supervised_again(handler, sup, child) do
    module_reach.reaches(handler, start)
    dynamic_restart(supervisor: sup, child: child, caller: start, restart: restart)
    known_restart(restart)
    restart != "temporary"
  end

  relation dual_restart_authority(
             mod: module_name,
             supervisor: module,
             child: module_name,
             via: func_id,
             start_site: where,
             monitor_site: instr_id,
             handler: func_id
           )

  output dual_restart_authority

  rule dual_restart_authority(
         mod: mod,
         supervisor: sup,
         child: child,
         via: via,
         start_site: start_site,
         monitor_site: monitor_site,
         handler: handler
       ) do
    two_restart_authorities(mod: mod, supervisor: sup, child: child, via: via, handler: handler)
    start_site_of(via: via, supervisor: sup, child: child, site: start_site)
    monitor_site_of(via, monitor_site)
  end

  @doc """
  The start_child call `via` reaches for this child, and the monitor it
  reaches. There always is one: a child that is no task is a
  `DynamicSupervisor.start_child/2` call's (`dynamic_child`), which stage 0
  keeps as a call site.
  """
  relation start_site_of(via: func_id, supervisor: module, child: module_name, site: where)

  rule start_site_of(via: via, supervisor: sup, child: child, site: {:at, id}) do
    starts_and_monitors(supervisor: sup, child: child, via: via)
    module_reach.reaches(via, s)
    dynamic_child(sup, child, s)
    call_site(id: id, caller: s, callee_mod: "DynamicSupervisor", callee_func: "start_child")
  end

  relation monitor_site_of(via: func_id, site: instr_id)

  rule monitor_site_of(via, id) do
    starts_and_monitors(via: via)
    module_reach.reaches(via, m)
    monitors_started_child(id, m)
  end
end
