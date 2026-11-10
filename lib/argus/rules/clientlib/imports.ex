defmodule Argus.Rules.Clientlib.Imports do
  @moduledoc """
  Standard imports for client analyses: generated Layer-1/2 facts and the staged call
  graph. Start with `.include "../clientlib/imports.dl"`.
  `call_edge` is produced once by stage0.dl and reused across analyses;
  Argus.Analysis.run_rules/3 runs that stage. `call_reachable` is derived on demand
  because its full closure can be large.
  Intra-function control flow is computed in Elixir (`Argus.Cfg`) and exposed through
  facts such as conditional_call and def_use. For site ordering, use order.dl over
  site_block/block_flow rather than rebuilding an instruction-level CFG.
  """

  use Herbrand.Rules

  include Argus.Rules.Base

  # Generated Layer-2 declarations from Argus.Schema. Include the full layer; FlowLog
  # prunes unused relations and their inputs.
  include Argus.Rules.Layer2

  # Layer-3 priors contain optional classifier results from Argus.Priors. Declare them
  # for every program; rules may use them only as positive premises.
  include Argus.Rules.Priors

  # Layer-4 project facts say what the build tool says about the modules (whose code
  # each is). Empty without a project: every module is the program's own.
  include Argus.Rules.Project

  @doc "Call graph, derived once by stage0.dl."
  relation call_edge(caller: func_id, callee: symbol), mode: :mutable
  input call_edge

  @doc """
  Stage-0 call sites cover project calls, GenServer calls and selected library calls,
  providing finding anchors without reading remote_call.
  """
  relation call_site(
             id: instr_id,
             caller: func_id,
             callee_mod: symbol,
             callee_func: symbol,
             arity: number
           ),
           mode: :mutable

  input call_site

  @doc """
  Stage-0 as well: call-graph edges with at least one site that is not
  control-dependent on a branch in the caller.
  """
  relation unconditional_call_edge(caller: func_id, callee: symbol), mode: :mutable
  input unconditional_call_edge

  @doc "The message tag each GenServer.call/cast site sends (stage 0)."
  relation call_tag(id: instr_id, caller: func_id, kind: symbol, tag: symbol), mode: :mutable
  input call_tag

  @doc """
  The shape of the message each call_tag site sends: 0 for the bare
  atom, N for an N-tuple tagged with it (stage 0).
  """
  relation call_tag_arity(id: instr_id, arity: number), mode: :mutable
  input call_tag_arity

  # Which literals each parameter may hold, derived once by values.dl.
  include Argus.Rules.Clientlib.StagedValues

  @doc """
  The function each call handed a fun calls (stage 0, from fun_handed):
  the caller, the fun, and the callee (`mod:func/arity`).
  """
  relation fun_handed_to(caller: func_id, fun: func_id, callee: symbol), mode: :mutable
  input fun_handed_to

  @doc """
  The funs a function builds, closures and local captures alike (stage
  0, from closure_def).
  """
  relation fun_built(caller: func_id, fun: func_id), mode: :mutable
  input fun_built

  @doc """
  The staged instruction where func calls project function callee. Use it to anchor
  function-level findings without reading remote_call.
  """
  relation call_instr(func: func_id, callee: func_id, id: instr_id)

  rule call_instr(f, g, id) do
    call_site(id: id, caller: f, callee_mod: mod, callee_func: name, arity: arity)
    g = mod <> ":" <> name <> "/" <> to_string(arity)
    function_def(func: g)
  end

  @doc "A function and the module it is defined in."
  relation in_module(func: func_id, mod: symbol)

  rule in_module(f, m), do: function_def(func: f, mod: m)

  @doc """
  An exit signal `func` sends at `id` that may stop its target: exit/2 to a process
  other than itself, unless its reason is `:normal`, which stops no process that does
  not trap exits (exit_reason) and reaches one that does as a message.
  """
  relation stopping_exit(id: symbol, func: symbol, target: symbol)

  rule stopping_exit(id, f, t) do
    exit_call(id, f, t)
    t != "self"
    not exit_reason(id, ":normal")
  end

  @doc """
  Parameter `pos` of `func` holds what some caller read from a map under the literal
  key `field` (`start_timer(ms, state.ref)`), handed down through any chain of callers
  forwarding it: which piece of a caller's state a helper is handed.
  """
  relation param_field(func: symbol, pos: symbol, field: symbol)

  rule param_field(g, p, s) do
    call_arg_field(callee: g, arg_pos: n, key: s)
    p = to_string(n)
  end

  rule param_field(g, p, s) do
    call_arg_forward(caller: c, callee: g, arg_pos: n, forward_pos: m)
    param_field(c, q, s)
    q = to_string(m)
    p = to_string(n)
  end

  @doc """
  Full transitive reach over staged call edges, retained for custom programs and pruned
  when unused. Built-in analyses instead seed targeted propagation to avoid a
  potentially quadratic closure.
  """
  relation call_reachable(from: symbol, to: symbol), library: true
  include Argus.Rules.Clientlib.CallReachableRules

  # Non-module targets use dynamic, :dynamic, or via:Registry. Definition/behaviour joins
  # naturally reject them; rules carrying target strings into findings must filter all
  # three explicitly.

  # Reachability components: see reach.dl.
  include Argus.Rules.Clientlib.Reach
  # Closure ownership, receives by shape, what try handlers take, the
  # effect model's categories and its sinks.
  include Argus.Rules.Clientlib.Closures
  include Argus.Rules.Clientlib.Receive
  include Argus.Rules.Clientlib.Exceptions
  include Argus.Rules.Clientlib.EffectModel
  include Argus.Rules.Clientlib.Sinks
  # Ways in from outside the program: api_export, library_face.
  include Argus.Rules.Clientlib.WaysIn
  # Code the program did not write: library_written.
  include Argus.Rules.Clientlib.Generated
end
