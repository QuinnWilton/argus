defmodule Argus.Rules.Clientlib.Concurrency do
  @moduledoc """
  Classify functions that can run concurrently. Multiple process entries,
  multi-instance servers, request entries, or external callers prevent
  `single_process`. Functions with no process entry are caller-run APIs.
  Spawned/task/agent bodies have separate roots; repeatable starts imply multiple
  instances.
  A walk over own_stack_edge keeps work on its execution stack. `beside_single_process` identifies
  other processes unless a proven handoff orders their work. External entries use
  `Argus.Rules.Clientlib.WaysIn`: exports of library-facing modules count, but unused exports of
  modules with visible clients do not. This can miss APIs a library both uses and exposes. Seed
  functions of interest and traverse backward. Requires `Argus.Rules.Clientlib.Imports`,
  `Argus.Rules.Clientlib.Otp`, and `Argus.Rules.Clientlib.RequestEntry`.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.ApiTables

  # called_by_other_module is Argus.Rules.Clientlib.WaysIn's.

  # Whose process runs a function: a module's, entered at its callbacks
  # or its application's start, or one a start in the program makes. A
  # union so that the two are told apart by more than their spelling.
  type runner :: entry_module(mod: module_name) | entry_process(process: object)

  component RunsConcurrently do
    relation seed(func: func_id)

    instance walk = Backward[target: func_id], edge: own_stack_edge
    rule walk.seed(t, t), do: seed(t)

    @doc """
    A process a start in `starter` runs `runs` in. A start that sits
    where no request enters (unrequested, below) starts nothing.
    """
    relation spawned(process: object, starter: func_id, runs: runs)

    rule spawned(p, s, r) do
      process_start(id: id, func: s, process: p, kind: kind, runs: r)
      kind != "server"
      not unrequested(id, s)
    end

    # The starts whose process reaches a seed, walked back from too: what
    # runs them says how many there are.
    rule walk.seed(s, s) do
      spawned(starter: s, runs: runs)
      walk.reaches(r, t)
      runs = {:function, r}
      seed(t)
    end

    relation entry_reaches(entry: runner, func: func_id)

    rule entry_reaches({:entry_module, m}, t) do
      process_entry(m, c)
      walk.reaches(c, t)
    end

    rule entry_reaches({:entry_module, m}, t) do
      application_start(m, c)
      walk.reaches(c, t)
    end

    rule entry_reaches({:entry_process, p}, t) do
      spawned(process: p, runs: runs)
      walk.reaches(r, t)
      runs = {:function, r}
      seed(t)
    end

    relation many_instances(entry: runner)

    rule many_instances({:entry_module, m}) do
      request_entry(func: e)
      function_def(func: e, mod: m)
    end

    rule many_instances({:entry_module, m}), do: dynamic_child(child_mod: m)

    rule many_instances({:entry_process, p}) do
      spawned(process: p, starter: s)
      request_entry(func: e)
      walk.reaches(e, s)
    end

    rule many_instances({:entry_process, p}) do
      spawned(process: p, starter: s)
      handler_function(func: h)
      walk.reaches(h, s)
    end

    rule many_instances({:entry_process, p}) do
      spawned(process: p, starter: s)
      function_kind(func: s, kind: "closure")
    end

    rule many_instances({:entry_process, p}) do
      spawned(process: p, starter: s)
      call_edge(s, g)
      walk.reaches(g, s)
    end

    relation second_process(func: func_id)

    rule second_process(t) do
      entry_reaches(m1, t)
      entry_reaches(m2, t)
      m1 != m2
      not handed_off(m1, m2, t)
      not handed_off(m2, m1, t)
    end

    rule second_process(t) do
      entry_reaches(m, t)
      many_instances(m)
    end

    rule second_process(t) do
      request_entry(func: e)
      walk.reaches(e, t)
    end

    # An entry's process and a caller outside the program both run it.
    rule second_process(t) do
      entry_reaches(func: t)
      outside_reaches(t)
    end

    relation single_process(func: func_id)

    rule single_process(t) do
      entry_reaches(func: t)
      not second_process(t)
    end

    @doc """
    An external caller can run the seed on its own stack through a library_face export.
    See `Argus.Rules.Clientlib.WaysIn`.
    """
    relation outside_reaches(func: func_id)

    rule outside_reaches(t) do
      seed(t)
      walk.reaches(c, t)
      outside_caller(c)
    end

    @doc """
    An externally callable export of a library-facing module, excluding runtime
    callbacks and known spawned process bodies.
    """
    relation outside_caller(func: func_id)

    rule outside_caller(c) do
      library_face(c)
      not process_entry(func: c)
      not process_start(runs: {:function, c})
    end

    @doc """
    `func` runs only in one entry's process, while another process may run `other`
    concurrently (runs beside it): another entry reaches it, a request entry's walk
    does, or an outside caller does. Internal use of `other` by the same entry does
    not exclude external use. A proven handoff suppresses overlap based on where the
    operation executes, even when its key is named at a caller.
    """
    relation beside_single_process(func: func_id, other: func_id)

    rule beside_single_process(f, g) do
      single_process(f)
      entry_reaches(m, f)
      entry_reaches(m2, g)
      m2 != m
      not handed_off(m2, m, f)
      not handed_off(m, m2, g)
    end

    rule beside_single_process(f, g) do
      single_process(f)
      entry_reaches(func: f)
      seed(g)
      request_entry(func: e)
      walk.reaches(e, g)
    end

    rule beside_single_process(f, g) do
      single_process(f)
      entry_reaches(func: f)
      seed(g)
      outside_reaches(g)
    end

    @doc """
    Rival work after startup (`Argus.Rules.Analyses.Races` states "runs beside" over these in
    place of entry_reaches). Init-only writes are assumed ordered before the pair's process;
    later-sibling init and isolated-restart overlap are known omissions. Work after startup:
    non-startup callbacks and all work in spawned processes.
    """
    relation up_reaches(entry: runner, func: func_id)

    rule up_reaches({:entry_module, m}, t) do
      process_entry(m, c)
      not startup_callback(c)
      walk.reaches(c, t)
    end

    rule up_reaches({:entry_process, p}, t) do
      spawned(process: p, runs: runs)
      walk.reaches(r, t)
      runs = {:function, r}
      seed(t)
    end

    @doc """
    Loader handoff

    `handed_off(p, m, x)` proves p finishes its work before m runs x. Require one
    loader started by a single process's init, a final send to that server, no
    competing send or timer with the same tag, and every callback path to x gated until
    the report is received. Reporting before work finishes or serving early invalidates
    the ordering.
    """
    relation handed_off(process: runner, entry: runner, func: func_id)

    rule handed_off({:entry_process, p}, {:entry_module, m}, x) do
      sole_report(p, m, t)
      seed(x)
      entry_reaches({:entry_module, m}, x)
      not early_call(m, x, t)
    end

    relation loader(process: object, entry: module_name, runs: runs)

    rule loader(p, m, r) do
      spawned(p, s, r)
      process_entry(m, c)
      startup_callback(c)
      walk.reaches(c, s)
      not many_instances({:entry_process, p})
      not many_instances({:entry_module, m})
    end

    @doc """
    The loader's last act, a send to m's server alone, and the tag it
    spells.
    """
    relation report_site(process: object, entry: module_name, tag: symbol, site: instr_id)

    rule report_site(process: p, entry: m, tag: t, site: id) do
      loader(p, m, runs)
      last_send(id, r)
      runs = {:function, r}
      process_send_var(id: id, func: r, message: msg)
      message_tag(msg, t)
      process_call(func: r, anchor: id, site: id, api_kind: "info", process: proc)
      server_process(proc, {:mod, m})
      not sent_elsewhere(id, r, m)
    end

    relation sent_elsewhere(site: instr_id, func: func_id, entry: module_name)

    rule sent_elsewhere(id, r, m) do
      loader(entry: m, runs: runs)
      last_send(id, r)
      runs = {:function, r}
      process_call(func: r, anchor: id, site: id, api_kind: "info", process: proc)
      not server_process(proc, {:mod, m})
    end

    @doc """
    The report is the sole known producer of tag t for m. Other sends target different
    processes, and no timer produces t.
    """
    relation sole_report(process: object, entry: module_name, tag: symbol)

    rule sole_report(p, m, t) do
      report_site(process: p, entry: m, tag: t)
      not other_report(p, m, t)
    end

    relation other_report(process: object, entry: module_name, tag: symbol)

    rule other_report(p, m, t) do
      report_site(process: p, entry: m, tag: t)
      process_send_var(id: id, message: msg)
      message_tag(msg, t)
      not report_site(process: p, entry: m, tag: t, site: id)
      may_reach_server(id, m)
    end

    rule other_report(p, m, t) do
      report_site(process: p, entry: m, tag: t)
      timer_tag(tag: t)
    end

    @doc """
    A send may reach m's server: points-to says it may, or it says
    nothing of where the send goes.
    """
    relation may_reach_server(site: instr_id, entry: module_name)

    rule may_reach_server(id, m) do
      report_site(entry: m)
      process_call(site: id, api_kind: "info", process: proc)
      server_process(proc, {:mod, m})
    end

    rule may_reach_server(id, m) do
      report_site(entry: m)
      process_send_var(id: id)
      not process_call(site: id, api_kind: "info")
    end

    @doc """
    A callback call toward x that may precede report t: no `serves_after` proof or no
    call site. Only actual server callbacks count. When x is itself a callback, its own
    operations are handled separately.
    """
    relation early_call(entry: module_name, func: func_id, tag: symbol)

    rule early_call(m, x, t) do
      sole_report(entry: m, tag: t)
      seed(x)
      server_root(m, c)
      call_instr(c, g, s)
      not runs_elsewhere(c, g)
      (g = x) or walk.reaches(g, x)
      not serves_after(site: s, callback: c, entry: m, tag: t)
    end

    rule early_call(m, x, t) do
      sole_report(entry: m, tag: t)
      seed(x)
      server_root(m, c)
      fun_handed(id: s, caller: c, callee: g)
      not runs_elsewhere(c, g)
      (g = x) or walk.reaches(g, x)
      not serves_after(site: s, callback: c, entry: m, tag: t)
    end

    rule early_call(m, x, t) do
      sole_report(entry: m, tag: t)
      seed(x)
      server_root(m, c)
      call_edge(c, g)
      not call_instr(func: c, callee: g)
      not fun_handed(caller: c, callee: g)
      not runs_elsewhere(c, g)
      (g = x) or walk.reaches(g, x)
    end

    rule early_call(m, x, t) do
      sole_report(entry: m, tag: t)
      seed(x)
      server_root(m, x)
    end

    @doc """
    A site belongs exclusively to m's handle_info/2 clause for tag t, so it runs only
    after that message arrives.
    """
    relation serves_after(site: instr_id, callback: func_id, entry: module_name, tag: symbol)

    rule serves_after(site: s, callback: c, entry: m, tag: t) do
      sole_report(entry: m, tag: t)
      server_root(m, c)
      callback_function(m, "handle_info", c)
      clause_call(s, c, t)
      not other_clause(s, c, t)
    end

    relation other_clause(site: instr_id, callback: func_id, tag: symbol)

    rule other_clause(s, c, t) do
      sole_report(entry: m, tag: t)
      server_root(m, c)
      clause_call(s, c, t)
      clause_call(s, c, t2)
      t2 != t
    end

    # A state gate blocks the site at init's field value, and only the report-t clause
    # changes that value. All handlers and code_change are checked. Require the callback
    # to receive only the server's own state, with no direct program calls supplying
    # another state.
    rule serves_after(site: s, callback: c, entry: m, tag: t) do
      sole_report(entry: m, tag: t)
      state_setter(m, c)
      state_excluded(site: s, func: c, key: k, value: v)
      starts_at(m, k, v)
      not call_edge(callee: c)
      not opened_elsewhere(mod: m, key: k, start: v, tag: t)
    end

    @doc """
    A return of m's other than its handle_info/2 clause for t that sets
    the field from its start to anything else.
    """
    relation opened_elsewhere(mod: module_name, key: symbol, start: symbol, tag: symbol)

    rule opened_elsewhere(mod: m, key: k, start: v, tag: t) do
      sole_report(entry: m, tag: t)
      starts_at(m, k, v)
      state_setter(m, c)
      state_return(func: c, clause: clause, key: k, value: v2)
      v2 != v
      not report_clause(func: c, clause: clause, mod: m, tag: t)
    end

    relation report_clause(func: func_id, clause: clause_tag, mod: module_name, tag: symbol)

    rule report_clause(func: c, clause: {:tag, t}, mod: m, tag: t) do
      sole_report(entry: m, tag: t)
      callback_function(m, "handle_info", c)
    end

    # A site that never runs at all runs after anything: one in clauses of
    # handle_call/3 or handle_cast/2 no request the program makes enters.
    rule serves_after(site: s, callback: c, entry: m, tag: t) do
      sole_report(entry: m, tag: t)
      unrequested(s, c)
      function_def(func: c, mod: m)
    end

    @doc """
    Requests entering server clauses

    Known call/cast tags select matching handlers; unknown messages admit any clause.
    Resolved targets select servers; unresolved targets may reach any server. Count all
    call sites, including otherwise unused exports.
    Assume external callers use an offered API. A library-facing server with no own
    request API may receive any raw request. This model follows the tag and the
    target of GenServer and :gen_server calls and casts; a request sent some other
    way (opaque_request_api) admits any clause, of the server it names or of any.
    """
    relation request(site: instr_id, func: func_id, kind: symbol)

    rule request(id, f, kind) do
      remote_call(id: id, caller: f, mod: gs, func: kind, arity: a)
      (gs = "GenServer") or (gs = ":gen_server")
      ((kind = "call") and ((a = 2) or (a = 3))) or ((kind = "cast") and (a = 2))
    end

    @doc """
    Resolve request tags at the sending function or callers that supply its message
    parameter.
    """
    relation request_tag(func: func_id, site: instr_id, kind: symbol, tag: clause_tag)

    rule request_tag(func: f, site: id, kind: kind, tag: {:tag, tag}) do
      request(id, f, kind)
      call_tag(id: id, caller: f, kind: kind, tag: tag)
    end

    rule request_tag(func: f, site: id, kind: kind, tag: {:tag, tag}) do
      request(id, f, kind)
      process_message_var(id: id, func: f, api_kind: kind, source: {:term, o})
      term_allocation(func: f, term: o, shape: "tuple", tag: tag)
      tag != ""
    end

    rule request_tag(func: c, site: id, kind: kind, tag: {:tag, tag}) do
      request(id, f, kind)
      process_message_var(id: id, func: f, api_kind: kind, source: {:param, n})
      call_arg_tuple(caller: c, callee: f, arg_pos: n, index: 0, value: {:literal, tag})
    end

    rule request_tag(func: c, site: id, kind: kind, tag: {:tag, tag}) do
      request(id, f, kind)
      process_message_var(id: id, func: f, api_kind: kind, source: {:param, n})
      call_arg(caller: c, callee: f, arg_pos: n, value: tag)
      erlang_atom(tag)
    end

    rule request_tag(func: f, site: id, kind: kind, tag: {:any}) do
      request(id, f, kind)
      not told_request(id, f, kind)
    end

    rule request_tag(func: c, site: id, kind: kind, tag: {:any}) do
      request(id, f, kind)
      process_message_var(id: id, func: f, api_kind: kind, source: {:param, q})
      untold_arg(c, f, q)
    end

    @doc """
    Requests with known messages, directly or at every supplying caller. With no
    visible caller, external callers may supply any request.
    """
    relation told_request(site: instr_id, func: func_id, kind: symbol)

    rule told_request(id, f, kind) do
      request(id, f, kind)
      call_tag(id: id, caller: f, kind: kind)
    end

    rule told_request(id, f, kind) do
      request(id, f, kind)
      process_message_var(id: id, func: f, api_kind: kind, source: {:term, o})
      term_allocation(func: f, term: o, shape: "tuple", tag: tag)
      tag != ""
      not untold_object(id, f, kind)
    end

    rule told_request(id, f, kind) do
      request(id, f, kind)
      process_message_var(id: id, func: f, api_kind: kind, source: {:param, q})
      not untold_param(f, q)
      not untold_object(id, f, kind)
    end

    @doc """
    The message has an unknown tag or an unsupported source, so its request shape is
    unresolved. A literal message is told by call_tag, or by nothing it could be.
    """
    relation untold_object(site: instr_id, func: func_id, kind: symbol)

    rule untold_object(id, f, kind) do
      request(id, f, kind)
      process_message_var(id: id, func: f, api_kind: kind, source: {:term, o})
      term_allocation(func: f, term: o, tag: "")
    end

    rule untold_object(id, f, kind) do
      request(id, f, kind)
      process_message_var(id: id, func: f, api_kind: kind, source: s)
      s != {:term, _}
      s != {:param, _}
      s != {:literal, _}
    end

    relation untold_param(func: func_id, pos: number)
    rule untold_param(f, q), do: untold_arg(func: f, pos: q)

    rule untold_param(f, q) do
      request(id, f, kind)
      process_message_var(id: id, func: f, api_kind: kind, source: {:param, q})
      outside_caller(f)
    end

    @doc """
    A caller that fills the message parameter with what it does not
    spell, or hands on a parameter of its own.
    """
    relation untold_arg(caller: func_id, func: func_id, pos: number)

    rule untold_arg(c, f, q) do
      request(id, f, kind)
      process_message_var(id: id, func: f, api_kind: kind, source: {:param, q})
      call_edge(c, f)
      not spelled_arg(c, f, q)
    end

    relation spelled_arg(caller: func_id, func: func_id, pos: number)

    rule spelled_arg(c, f, n) do
      call_arg_tuple(caller: c, callee: f, arg_pos: n, index: 0, value: {:literal, _})
    end

    rule spelled_arg(c, f, n) do
      call_arg(caller: c, callee: f, arg_pos: n, value: v)
      erlang_atom(v)
      not call_arg(caller: c, callee: f, arg_pos: n, value: "dynamic")
    end

    @doc "mod's server may be asked for a clause tagged `tag`, or for any (`any()`)."
    relation requested(mod: module, kind: symbol, tag: clause_tag)

    rule requested(m, kind, tag) do
      request_tag(site: id, kind: kind, tag: tag)
      call_site_target(id: id, api_kind: kind, process: proc)
      server_process(proc, m)
    end

    rule requested(m, kind, tag) do
      request_tag(site: id, kind: kind, tag: tag)
      not call_site_target(id: id, api_kind: kind)
      server_process(mod: m)
    end

    rule requested({:mod, m}, kind, {:any}) do
      server_process(mod: {:mod, m})
      request_kind(kind)
      not called_by_other_module(m)
      not offers_requests(m)
    end

    # A request sent through a call the model follows no tag of
    # (`opaque_request_api`) may be for any clause: of the server whose
    # module it names, or of any server where it names none. A clause
    # only such a call asks for is requested, and what it starts is
    # started.
    rule requested({:mod, m}, kind, {:any}) do
      opaque_request(site: id, kind: kind, target: p)
      arg_term(id: id, pos: p, kind: "atom", value: spelled)
      module_named(spelled, m)
      server_process(mod: {:mod, m})
    end

    rule requested({:mod, m}, kind, {:any}) do
      opaque_request(site: id, kind: kind)
      not names_server(id)
      server_process(mod: {:mod, m})
    end

    @doc "A request sent by a call the model does not follow, with where its server is named."
    relation opaque_request(site: instr_id, kind: symbol, target: number)

    rule opaque_request(site: id, kind: kind, target: p) do
      remote_call(id: id, mod: gs, func: name, arity: a)
      opaque_request_api(mod: gs, name: name, arity: a, kind: kind, target: p)
    end

    @doc "The opaque request at `site` names a server's module as its target."
    relation names_server(site: instr_id)

    rule names_server(id) do
      opaque_request(site: id, target: p)
      arg_term(id: id, pos: p, kind: "atom", value: spelled)
      module_named(spelled, m)
      server_process(mod: {:mod, m})
    end

    @doc "Some function of the server's module makes a call or cast to it."
    relation offers_requests(mod: module_name)

    rule offers_requests(m) do
      request(id, f, kind)
      function_def(func: f, mod: m)
      call_site_target(id: id, api_kind: kind, process: proc)
      server_process(proc, {:mod, m})
    end

    @doc """
    A site of mod's handle_call/3 or handle_cast/2 every clause of which
    it is in takes a tag no request carries.
    """
    relation unrequested(site: instr_id, callback: func_id)

    rule unrequested(s, c) do
      request_clause(c, m, kind)
      clause_call(id: s, func: c)
      not requested({:mod, m}, kind, {:any})
      not requested_at(site: s, callback: c, mod: m, kind: kind)
    end

    relation request_clause(callback: func_id, mod: module_name, kind: symbol)

    rule request_clause(c, m, "call") do
      process_entry(m, c)
      callback_function(m, "handle_call", c)
    end

    rule request_clause(c, m, "cast") do
      process_entry(m, c)
      callback_function(m, "handle_cast", c)
    end

    relation requested_at(site: instr_id, callback: func_id, mod: module_name, kind: symbol)

    rule requested_at(site: s, callback: c, mod: m, kind: kind) do
      request_clause(c, m, kind)
      clause_call(s, c, t)
      requested_tag(m, kind, t)
    end

    @doc """
    mod's server may be asked for a clause tagged `tag`, the tag as a clause
    spells it. A join of a clause's tag with `requested` goes through here:
    matched in place, the tag is compared after every request of the module
    has met every clause of it.
    """
    relation requested_tag(mod: module_name, kind: symbol, tag: symbol)

    rule requested_tag(m, kind, t), do: requested({:mod, m}, kind, {:tag, t})
  end

  @doc """
  The tag a sent message is told apart by, of those a clause tells apart:
  the atom, or a tagged tuple's first element.
  """
  relation message_tag(message: message, tag: symbol), private: true

  rule message_tag({:atom, t}, t) do
    clause_call(tag: t)
    process_send_var(message: {:atom, t})
  end

  rule message_tag({:tagged, t}, t) do
    clause_call(tag: t)
    process_send_var(message: {:tagged, t})
  end

  @doc """
  A state field has this value on every successful init/1 return. Read state_return for
  fields tested by handlers.
  """
  relation starts_at(mod: module_name, key: symbol, value: symbol)

  rule starts_at(m, k, v) do
    callback_function(m, "init", i)
    state_return(func: i, key: k, value: v)
    not starts_elsewhere(m, k, v)
  end

  relation starts_elsewhere(mod: module_name, key: symbol, value: symbol)

  rule starts_elsewhere(m, k, v) do
    callback_function(m, "init", i)
    state_return(func: i, key: k, value: v)
    state_return(func: i, key: k, value: v2)
    v2 != v
  end

  @doc """
  GenServer process callbacks: init, handlers, code_change, terminate and
  format_status. This handoff model does not classify other behaviours.
  """
  relation server_root(mod: module_name, func: func_id), private: true

  rule server_root(m, f), do: state_setter(m, f)

  rule server_root(m, f) do
    behaves_as(m, "GenServer")
    function_def(func: f, mod: m, name: n, arity: a)

    ((n = "init") and (a = 1)) or ((n = "terminate") and (a = 2)) or
      ((n = "format_status") and ((a = 1) or (a = 2)))
  end

  @doc """
  A callback a process runs while it starts: init/1, and an
  Application's start/2.
  """
  relation startup_callback(func: func_id)

  rule startup_callback(c) do
    process_entry(func: c)
    callback_function(callback: "init", func: c)
  end

  rule startup_callback(c), do: application_start(func: c)
end
