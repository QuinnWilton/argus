defmodule Argus.Rules.Clientlib.Trapping do
  @moduledoc """
  Exit-trapping state. Whether the process traps at a site is a preceding flag set
  (`flag_set_before`) or one inherited on entry (`entered_trapping`), through local
  calls or callers. `server_traps` identifies a server whose entry leaves
  trapping enabled; `module_traps` supplies the witness.
  These are may-properties: one trapping branch or caller is sufficient. Only literal
  false clears the flag; computed restores and clears in other functions may be missed.
  Callback ordering is unknown except for init, so a flag left by one callback counts
  for others. Traps with no known process entry remain attributed to their defining
  module.
  Requires `Argus.Rules.Clientlib.Imports`, `Argus.Rules.Clientlib.Otp`, and
  `Argus.Rules.Clientlib.Order`.
  """

  use Herbrand.Rules

  # ── Where the flag is set, and cleared ──────────────────────────────

  # Functions whose own stack sets the flag somewhere (own_stack_edge):
  # the calls into them are where a caller sets it.
  instance trap_below = BackwardSet, edge: own_stack_edge

  rule trap_below.seed(f), do: trap_exit(func: f)

  # The order of every set and clear of the flag in its function, and of
  # every call into a function that may set it.
  instance trap_order = RunsAfter

  rule trap_order.asked(id), do: trap_exit(id: id)
  rule trap_order.asked(id), do: untrap_exit(id: id)

  rule trap_order.asked(id) do
    call_instr(f, g, id)
    not runs_elsewhere(f, g)
    trap_below.reaches(g)
  end

  @doc """
  `func` sets trap_exit at site, directly or through a helper that returns trapping.
  `witness` identifies the actual flag-setting call.
  """
  relation sets_trap_at(func: func_id, site: instr_id, witness: func_id), private: true

  rule sets_trap_at(f, id, f), do: trap_exit(id: id, func: f)

  rule sets_trap_at(f, id, w) do
    call_instr(f, g, id)
    not runs_elsewhere(f, g)
    leaves_trapping(g, w)
  end

  @doc """
  `func` returns trapping if it sets the flag without a later clear, or runs a
  same-process function that leaves it set.
  """
  relation leaves_trapping(func: func_id, witness: func_id), private: true

  rule leaves_trapping(f, w) do
    sets_trap_at(f, id, w)
    not cleared_after(id)
  end

  rule leaves_trapping(f, w) do
    call_edge(f, g)
    not call_instr(func: f, callee: g)
    not runs_elsewhere(f, g)
    leaves_trapping(g, w)
  end

  @doc "A clear of the flag runs after `site` in its function."
  relation cleared_after(site: instr_id), private: true

  rule cleared_after(s) do
    untrap_exit(id: u)
    trap_order.runs_after(s, u)
  end

  @doc "A clear of the flag runs before `site` in its function."
  relation cleared_before(site: instr_id)

  rule cleared_before(s) do
    untrap_exit(id: u)
    trap_order.runs_after(u, s)
  end

  @doc "A clear runs between the set at `set` and `site`."
  relation cleared_between(set: instr_id, site: instr_id), private: true

  rule cleared_between(t, s) do
    untrap_exit(id: u)
    trap_order.runs_after(t, u)
    trap_order.runs_after(u, s)
  end

  # ── Is the process trapping at this point ───────────────────────────

  # The process traps exits at a site in `func` when the flag was set earlier there
  # (`flag_set_before`), or was inherited on entry (`entered_trapping`) with no clear
  # before the site (`!cleared_before`). Rules that ask state the disjunction
  # themselves: the site is one they bind, and no relation ranges over every site.

  @doc "`func` sets the flag before `site`, and nothing clears it between."
  relation flag_set_before(func: func_id, site: instr_id)

  rule flag_set_before(f, s) do
    sets_trap_at(func: f, site: t)
    trap_order.runs_after(t, s)
    not cleared_between(t, s)
  end

  @doc """
  The function enters with trap_exit set: a trapping server's non-init callback, init/1
  under a behaviour that pre-traps exits, or a call or passed fun reached after its
  caller sets the flag.
  """
  relation entered_trapping(func: func_id)

  rule entered_trapping(e) do
    process_entry(mod, e)
    not init_function(mod, e)
    server_traps(mod)
  end

  rule entered_trapping(i) do
    init_function(mod, i)
    behaves_as(mod, b)
    behaviour_traps_exits(b)
  end

  rule entered_trapping(h) do
    call_instr(g, h, c)
    not runs_elsewhere(g, h)
    flag_set_before(g, c) or (entered_trapping(g) and not cleared_before(c))
  end

  rule entered_trapping(h) do
    fun_handed(id: c, caller: g, callee: h)
    not runs_elsewhere(g, h)
    flag_set_before(g, c) or (entered_trapping(g) and not cleared_before(c))
  end

  # A closure or fun handed nowhere the facts say runs where its maker is.
  rule entered_trapping(h) do
    entered_trapping(g)
    call_edge(g, h)
    not call_instr(func: g, callee: h)
    not fun_handed(caller: g, callee: h)
    not runs_elsewhere(g, h)
  end

  # ── Does the server trap while its callbacks run ────────────────────

  @doc "mod's server traps exits while its callbacks run (module_traps)."
  relation server_traps(mod: module_name), inline: true

  rule server_traps(mod), do: module_traps(mod: mod)

  @doc """
  Attribute a flag left enabled to the process entry whose same-process stack sets it,
  even in another module's helper. Detached closures trap only their own process's
  exits, in the closure or in a helper it calls. If no process entry and no detached
  closure reaches the set, fall back to its defining module.
  """
  relation module_traps(func: func_id, mod: module_name)

  rule module_traps(func, mod) do
    process_entry(mod, entry)
    leaves_trapping(entry, func)
    not traps_elsewhere(func)
  end

  rule module_traps(func, mod) do
    trap_exit(id, func, mod)
    not cleared_after(id)
    not traps_elsewhere(func)
    not trap_on_process_stack(func)
    not trap_under_detached(func)
  end

  # A behaviour whose own machinery traps exits before it calls the
  # module's init/1 (behaviour_traps_exits, Argus.Rules.Clientlib.Behaviours: a
  # supervisor_bridge): the module's process traps, init/1 the witness.
  rule module_traps(func, mod) do
    behaves_as(mod, b)
    behaviour_traps_exits(b)
    callback_function(mod, "init", func)
  end

  @doc """
  Use `may_trap` when reporting absent trapping: a known set or unresolved flag value
  can enable it. Detached funs do not affect the starter. Use `server_traps` when a
  finding requires positive evidence of trapping.
  """
  relation may_trap(mod: module_name)

  rule may_trap(mod), do: server_traps(mod)

  rule may_trap(mod) do
    process_entry(mod, entry)
    unread_trap_reach.reaches(entry)
  end

  instance unread_trap_reach = BackwardSet, edge: own_stack_edge

  rule unread_trap_reach.seed(func), do: trap_flag_unread(func: func)

  @doc """
  A server entry reaches this trap_exit call on its own stack. The flag need not remain
  set afterward.
  """
  relation trap_on_process_stack(func: func_id)

  rule trap_on_process_stack(func) do
    process_entry(func: entry)
    process_trap_reach.reaches(entry, func)
  end

  instance process_trap_reach = Backward[target: func_id], edge: own_stack_edge

  rule process_trap_reach.seed(func, func) do
    trap_exit(func: func)
    not traps_elsewhere(func)
  end

  @doc """
  The trap_exit call is in a closure or fun handed to a process start
  that the module never calls itself (runs_elsewhere), and that process
  does not become the module's own server.
  """
  relation traps_elsewhere(func: func_id), private: true

  rule traps_elsewhere(func) do
    trap_exit(func: func)
    runs_elsewhere(callee: func)
    not call_instr(callee: func)
    not enters_own_loop(func)
  end

  @doc """
  The trap_exit call runs on the stack of a closure or fun handed to a
  process start that is not the module's own server: in a helper the
  spawned fun calls, where `traps_elsewhere` asks for the call in the
  fun itself. That process traps, and the set is no set of the
  module's with no entry known.
  """
  relation trap_under_detached(func: func_id), private: true

  rule trap_under_detached(func) do
    process_trap_reach.reaches(detached, func)
    runs_elsewhere(callee: detached)
    not call_instr(callee: detached)
    not enters_own_loop(detached)
  end

  @doc """
  `func`'s own stack enters the gen_server or gen_statem loop of
  `func`'s module (`proc_lib:spawn_link(?MODULE, init, [...])` whose
  init/1 calls `gen_server:enter_loop(?MODULE, ...)`, as ranch protocols
  do): the process proc_lib starts becomes that module's server, and a
  trap it sets is the server's. A loop of another module, or one whose
  module is not a literal, leaves the trap elsewhere.
  """
  relation enters_own_loop(func: func_id), private: true

  rule enters_own_loop(f) do
    function_def(func: f, mod: mod)
    enters_loop_of.reaches(f, mod)
  end

  instance enters_loop_of = Backward[target: symbol], edge: own_stack_edge

  rule enters_loop_of.seed(g, mod) do
    call_arg(caller: g, callee: callee, arg_pos: 0, value: mod)
    callee = {:mfa, m, "enter_loop", _}
    matches?(m, ":gen_(server|statem)")
  end

  @doc """
  A trapping module's handle_info/2 has no clause accepting EXIT messages. `witness`
  identifies the function setting trap_exit. Exclude gen_statem, which delivers these
  messages to state functions.
  """
  relation trap_exit_without_exit_clause(mod: module_name, witness: func_id)

  rule trap_exit_without_exit_clause(mod, func) do
    module_traps(func, mod)
    partial_handle_info(mod, h)
    not takes_some_exits(h)
    not statem_process(mod)
  end
end
