defmodule Argus.Rules.Analyses.StateMachine do
  @moduledoc """
  gen_statem graph defects: unreachable states and states with no exit or stop
  transition. Applies to state_functions mode, where states have extractable function
  names.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Tooling

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # ── Unreachable states ───────────────────────────────────────────

  @doc """
  Unreachable state — defined but never entered. One row per discovery
  site — finding builders dedupe on (mod, state).
  """
  relation unreachable_state(mod: module_name, state: symbol, site: symbol)
  output unreachable_state

  @doc """
  All transition targets are known, but this non-initial state has no incoming
  transition from another state or helper.
  """
  relation state_never_entered(mod: module_name, state: symbol)

  rule state_never_entered(mod, state) do
    declared_state(mod, state)
    targets_all_known(mod)
    not has_way_in(mod, state)
    not initial_state(mod, state)
  end

  rule unreachable_state(mod, state, site) do
    state_never_entered(mod, state)
    statem_state(mod, state, site)
  end

  # ── Terminal states ──────────────────────────────────────────────

  @doc "Terminal state without stop. One row per state function."
  relation terminal_without_stop(mod: module_name, state: symbol, site: func_id)
  output terminal_without_stop

  # A state reached from another state has no outgoing transition or stop. Exclude a
  # machine that simply remains in its initial state.
  rule terminal_without_stop(mod, state, func) do
    state_function(mod, state, func)
    has_transition_graph(mod)
    has_way_in(mod, state)
    not initial_state(mod, state)
    not has_way_out(mod, state)
  end

  # ── The machine ──────────────────────────────────────────────────

  @doc """
  A state the extractor read in the module (statem_state), other than
  the "stop" and "dynamic" placeholders.
  """
  relation declared_state(mod: module_name, state: symbol)

  rule declared_state(mod, state) do
    statem_state(mod: mod, state: state)
    state != "stop"
    state != "dynamic"
  end

  @doc """
  State-graph checks require state_functions mode and at least one resolved transition
  target. handle_event_function represents states as data, and an empty extracted graph
  cannot establish unreachable or terminal states.
  """
  relation has_transition_graph(mod: module_name)

  rule has_transition_graph(mod) do
    statem_module(mod, "state_functions")
    has_resolved_transition(mod)
  end

  @doc "At least one transition with a concrete target was extracted."
  relation has_resolved_transition(mod: module_name)

  rule has_resolved_transition(mod) do
    statem_transition(mod: mod, to_state: to)
    to != "dynamic"
  end

  rule has_resolved_transition(mod), do: handed_target(mod: mod)

  @doc """
  Require a transition graph with no computed targets. A dynamic target could reach any
  state, preventing sound unreachability claims.
  """
  relation targets_all_known(mod: module_name)

  rule targets_all_known(mod) do
    has_transition_graph(mod)
    not has_dynamic_transition(mod)
  end

  @doc "Some transition's target is runtime-computed, a helper's included."
  relation has_dynamic_transition(mod: module_name)

  rule has_dynamic_transition(mod), do: statem_transition(mod: mod, to_state: "dynamic")

  rule has_dynamic_transition(mod), do: statem_helper_transition(mod: mod, to_state: "dynamic")

  rule has_dynamic_transition(mod), do: unknown_handed_target(mod: mod)

  # A helper taking its target from a parameter whose callers are not all seen (an
  # export, a fun, an apply), or not all literal, may be handed any state (the values
  # stage's param_complete).
  rule has_dynamic_transition(mod) do
    statem_target_param(mod, h, k)
    not param_complete(h, k)
  end

  # ── Targets a helper's callers hand it ───────────────────────────

  @doc """
  A helper whose next_state target is its parameter (ra's `next_state(follower, State,
  Actions)`) enters the state each local call hands it there: the calling function may
  return that transition. The literal is the one the caller spells, through any chain
  of helpers handing it on (the values stage's param_origin).
  """
  relation handed_target(mod: module_name, caller: func_id, callee: func_id, to: symbol)

  rule handed_target(mod: mod, caller: c, callee: h, to: to) do
    handed_literal(mod: mod, caller: c, callee: h, literal: lit)
    state_literal(mod, lit, to)
  end

  @doc "The literal `caller`'s call hands `callee`'s target parameter."
  relation handed_literal(mod: module_name, caller: func_id, callee: func_id, literal: symbol)

  rule handed_literal(mod: mod, caller: c, callee: h, literal: lit) do
    statem_target_param(mod, h, k)
    param_origin(func: h, pos: k, caller: c, site: site, value: lit)
    call_instr(c, h, site)
  end

  @doc """
  A literal naming a state of the module: the atom its function is named by
  (`:follower` names `follower`). Any other names no state the graph knows.
  """
  relation state_literal(mod: module_name, literal: symbol, state: symbol)

  rule state_literal(mod, lit, to) do
    handed_literal(mod: mod, literal: lit)
    statem_state(mod: mod, state: to)
    lit = ":" <> to
  end

  @doc """
  A call whose target argument no state names: a computed one, a literal naming no
  state of the module, or a parameter of a function whose own callers do not choose
  it (a state function's event content).
  """
  relation unknown_handed_target(mod: module_name, caller: func_id, callee: func_id)

  rule unknown_handed_target(mod, c, h) do
    handed_literal(mod: mod, caller: c, callee: h, literal: lit)
    not state_literal(mod: mod, literal: lit)
  end

  rule unknown_handed_target(mod, c, h) do
    statem_target_param(mod, h, k)
    call_instr(c, h, site)
    not call_arg_var(id: site, caller: c, callee: h, arg_pos: k, via: "call")
  end

  rule unknown_handed_target(mod, c, h) do
    statem_target_param(mod, h, k)
    call_arg_var(caller: c, callee: h, arg_pos: k, via: "call", source: s)
    s != {:literal, _}
    s != {:param, _}
  end

  rule unknown_handed_target(mod, c, h) do
    statem_target_param(mod, h, k)
    call_arg_var(caller: c, callee: h, arg_pos: k, via: "call", source: {:param, j})
    not statem_target_param(mod, c, j)
  end

  # Ignore graph self-loops
  #
  # keep_state, repeat_state, and next_state-to-self establish neither incoming reach
  # from another state nor an exit from this state.

  @doc """
  An exported arity-3 state callback recognized by extraction or named by a transition.
  Include callbacks delegating all returns to helpers and follow those return paths. A
  named state without such a function has no callback to inspect.
  """
  relation state_function(mod: module_name, state: symbol, func: func_id)

  rule state_function(mod, state, func) do
    statem_state(mod: mod, state: state)
    function_def(func: func, mod: mod, name: state, arity: 3, exported: 1)
  end

  # ── A way in ─────────────────────────────────────────────────────

  @doc """
  A state has an incoming transition from another state or a helper returning
  next_state on its caller's behalf.
  """
  relation has_way_in(mod: module_name, state: symbol)

  rule has_way_in(mod, state) do
    statem_transition(mod: mod, from_state: from, to_state: state)
    from != state
    state != "stop"
    state != "dynamic"
  end

  # A helper transition provides an incoming edge unless this state callback is its sole
  # caller, in which case it represents a self-loop.
  rule has_way_in(mod, state) do
    statem_helper_transition(mod, h, state)
    state != "stop"
    state != "dynamic"
    call_edge(c, h)
    not state_function(mod, state, c)
  end

  # A state a call hands a helper's target parameter, unless the call is that state's own.
  rule has_way_in(mod, state) do
    handed_target(mod: mod, caller: c, to: state)
    state != "stop"
    not state_function(mod, state, c)
  end

  # A helper with no visible caller may be called externally, so its transition remains a
  # possible entry path.
  rule has_way_in(mod, state) do
    statem_helper_transition(mod, h, state)
    state != "stop"
    state != "dynamic"
    not call_edge(callee: h)
  end

  @doc """
  Use resolved init states when available. Otherwise, treat every transition-source
  state without incoming edges as a possible initial state. This fallback can suppress
  unreachable-state findings when init's result is computed.
  """
  relation initial_state(mod: module_name, state: symbol), prefer: [by: [:mod]]

  # init/1's return names the initial state.
  rule initial_state(mod, state), do: statem_initial(mod, state)

  rule initial_state(mod, state), tier: 1 do
    statem_transition(mod: mod, from_state: state)
    not has_way_in(mod, state)
    statem_state(mod: mod, state: state)
  end

  # The same of a state whose transitions are all a helper's, handed
  # their targets.
  rule initial_state(mod, state), tier: 1 do
    handed_target(mod: mod, caller: c)
    state_function(mod, state, c)
    not has_way_in(mod, state)
  end

  # ── A way out ────────────────────────────────────────────────────

  @doc """
  A state can leave through a transition to another state or stop, directly or through
  a returned helper result.
  """
  relation has_way_out(mod: module_name, state: symbol)

  rule has_way_out(mod, state) do
    statem_transition(mod: mod, from_state: state, to_state: to)
    to != state
  end

  rule has_way_out(mod, state) do
    state_function(mod, state, func)
    may_return_transition(mod, func, to)
    to != state
  end

  @doc """
  Possible transitions returned on a state's behalf, following helper results. Remote
  calls, apply and throw yield unknown (dynamic) transitions.
  """
  relation may_return_transition(mod: module_name, func: func_id, to: symbol)

  rule may_return_transition(mod, func, to), do: statem_helper_transition(mod, func, to)

  rule may_return_transition(mod, c, to) do
    handed_target(mod: mod, caller: c, callee: h, to: to)
    statem_returns_call(mod, c, {:callee, h})
  end

  rule may_return_transition(mod, c, "dynamic") do
    unknown_handed_target(mod, c, h)
    statem_returns_call(mod, c, {:callee, h})
  end

  # An external returned call may transition anywhere. A visible non-machine module's
  # returned result is treated as keeping the state; unseen callees remain dynamic.
  rule may_return_transition(mod, func, "dynamic") do
    statem_returns_call(mod, func, {:dynamic_callee})
    not returns_program_handler(mod, func)
  end

  rule may_return_transition(mod, func, to) do
    statem_returns_call(mod, func, {:callee, callee})
    may_return_transition(mod, callee, to)
  end

  @doc """
  `func` returns, as a tail call, the result of a function of the
  program in another module that is no machine.
  """
  relation returns_program_handler(mod: module_name, func: func_id)

  rule returns_program_handler(mod, func) do
    statem_returns_call(mod, func, {:dynamic_callee})
    call_instr(func, g, id)
    tail_call(id)
    function_def(func: g, mod: m2)
    m2 != mod
    not statem_module(mod: m2)
  end
end
