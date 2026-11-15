defmodule Argus.Rules.Clientlib.ProcessCalls do
  @moduledoc """
  The calls that act on a process, read off the tables of calls
  (`Argus.Rules.Clientlib.ApiTables`) and the argument facts: a
  `trap_exit` flag set or cleared, an exit signal sent, a link made, a
  monitor taken, a behaviour started. The arguments stage publishes
  them for the analyses (`Argus.Rules.Staged.Arguments`).

  An argument a row reads is an atom the caller's code holds, or the
  row says `dynamic` and records where it could not read
  (`call_imprecision`).
  """

  use Herbrand.Rules, library: true

  include Argus.Rules.Base
  include Argus.Rules.Layer2
  include Argus.Rules.Clientlib.ApiTables
  include Argus.Rules.Staged.Arguments

  # ── The trap_exit flag ─────────────────────────────────────────────

  @doc "A call that sets the calling process's `trap_exit` flag, to whatever its second argument is."
  relation trap_flag_site(id: instr_id, func: func_id, mod: symbol)

  rule trap_flag_site(i, f, mod) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    process_flag_api(m, n, a)
    arg_term(id: i, pos: 0, kind: "atom", value: ":trap_exit")
    function_def(func: f, mod: mod)
  end

  rule trap_exit(i, f, mod) do
    trap_flag_site(i, f, mod)
    arg_term(id: i, pos: 1, kind: "atom", value: "true")
  end

  rule untrap_exit(i, f, mod) do
    trap_flag_site(i, f, mod)
    arg_term(id: i, pos: 1, kind: "atom", value: "false")
  end

  # A value the caller's code does not hold may set the flag or clear
  # it: unknown, never the default, false.
  rule trap_flag_unread(i, f, mod) do
    trap_flag_site(i, f, mod)
    not arg_term(id: i, pos: 1, kind: "atom", value: "true")
    not arg_term(id: i, pos: 1, kind: "atom", value: "false")
  end

  # ── Exit signals ───────────────────────────────────────────────────

  @doc "A call that sends an exit signal, with the arguments holding its target and its reason."
  relation exit_site(id: instr_id, func: func_id, target: number, reason: number)

  rule exit_site(id: i, func: f, target: t, reason: r) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    exit_api(mod: m, name: n, arity: a, target: t, reason: r)
  end

  rule exit_call(i, f, "self"), do: exit_site(id: i, func: f, target: -1)

  rule exit_call(i, f, target) do
    exit_site(id: i, func: f, target: p)
    arg_term(id: i, pos: p, kind: "atom", value: target)
  end

  rule exit_call(i, f, "dynamic") do
    exit_site(id: i, func: f, target: p)
    p >= 0
    not arg_term(id: i, pos: p, kind: "atom")
  end

  # What an exit signal to another process carries: `:normal` stops none
  # that does not trap exits.
  rule exit_reason(i, reason) do
    exit_site(id: i, reason: p)
    arg_term(id: i, pos: p, kind: "atom", value: reason)
  end

  rule exit_reason(i, "dynamic") do
    exit_site(id: i, reason: p)
    p >= 0
    not arg_term(id: i, pos: p, kind: "atom")
  end

  # ── Links ──────────────────────────────────────────────────────────

  @doc "A call that links the calling process to the one its first argument names."
  relation link_api_site(id: instr_id, func: func_id, mod: module_name)

  rule link_api_site(i, f, mod) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    link_api(m, n, a)
    function_def(func: f, mod: mod)
  end

  rule process_link(from, {:mod, to}) do
    link_api_site(i, _, from)
    arg_term(id: i, pos: 0, kind: "atom", value: spelled)
    module_named(spelled, to)
  end

  rule process_link(from, {:dynamic_module}) do
    link_api_site(i, _, from)
    not arg_term(id: i, pos: 0, kind: "atom")
  end

  # ── Monitors ───────────────────────────────────────────────────────

  @doc "A call that takes a monitor, with the arguments holding what it monitors and of what kind."
  relation monitor_site(id: instr_id, func: func_id, target: number, type: number)

  rule monitor_site(id: i, func: f, target: t, type: k) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    monitor_api(mod: m, name: n, arity: a, target: t, type: k)
  end

  # The monitored name when it is a literal. Whether a pid is one a
  # start answered is said by `monitor_answer`.
  rule monitor_call(i, f, target) do
    monitor_site(id: i, func: f, target: p)
    arg_term(id: i, pos: p, kind: "atom", value: target)
  end

  rule monitor_call(i, f, "dynamic") do
    monitor_site(id: i, func: f, target: p)
    not arg_term(id: i, pos: p, kind: "atom")
  end

  # What the monitor watches, and so what it sends: a process's or a
  # port's `:DOWN`, a clock service's `{:CHANGE, …}`. The kind is an
  # Erlang atom, by its own text.
  rule monitor_type(i, "process"), do: monitor_site(id: i, type: -1)

  rule monitor_type(i, type) do
    monitor_site(id: i, type: p)
    arg_term(id: i, pos: p, kind: "atom", value: kind)
    match(":.*", kind)
    atom_name(kind, type)
  end

  rule monitor_type(i, "dynamic") do
    monitor_site(id: i, type: p)
    p >= 0
    not erlang_atom_arg(i, p)
  end

  @doc "An argument that is an atom `inspect/1` spells with a colon: no module of Elixir's, no `nil` or boolean."
  relation erlang_atom_arg(id: instr_id, pos: number)

  rule erlang_atom_arg(i, p) do
    arg_term(id: i, pos: p, kind: "atom", value: v)
    match(":.*", v)
  end

  # ── Behaviour starts ───────────────────────────────────────────────

  @doc """
  A call by the module, name and arity of what it calls: a remote call,
  and a local one, which is how a behaviour's own module starts itself.
  """
  relation named_call(id: instr_id, mod: symbol, name: symbol, arity: number)

  rule named_call(id: i, mod: m, name: n, arity: a),
    do: remote_call(id: i, mod: m, func: n, arity: a)

  rule named_call(id: i, mod: m, name: n, arity: a) do
    local_call(id: i, target: g)
    function_def(func: g, mod: m, name: n, arity: a)
  end

  @doc """
  An argument that is a module: an atom, and not one of the atoms a
  child list, options or a flag would be.
  """
  relation module_arg(id: instr_id, pos: number, mod: symbol)

  rule module_arg(i, p, m) do
    arg_term(id: i, pos: p, kind: "atom", value: m)
    m != "nil"
    m != "true"
    m != "false"
  end

  rule started_as(mod, behaviour) do
    named_call(id: i, mod: m, name: n, arity: a)
    start_api(mod: m, name: n, arity: a, behaviour: behaviour, callback: p)
    module_arg(i, p, mod)
  end

  rule started_as(mod, behaviour) do
    named_call(id: i, mod: m, name: n, arity: a)
    gen_start_api(mod: m, name: n, arity: a, callback: p)
    module_arg(i, 0, behaviour)
    gen_start_behaviour(behaviour)
    module_arg(i, p, mod)
  end

  # ── Where a value could not be read ────────────────────────────────

  rule call_imprecision(
         category: "trap_exit_unresolved",
         func: f,
         relation: "trap_exit",
         reason: "skipped"
       ),
       do: trap_flag_unread(_, f, _)

  rule call_imprecision(
         category: "exit_call_target",
         func: f,
         relation: "exit_call",
         reason: "dynamic"
       ),
       do: exit_call(_, f, "dynamic")

  rule call_imprecision(
         category: "process_link_target",
         func: f,
         relation: "process_link",
         reason: "dynamic"
       ) do
    link_api_site(i, f, _)
    not arg_term(id: i, pos: 0, kind: "atom")
  end
end
