defmodule Argus.Rules.Clientlib.Imports do
  @moduledoc """
  Standard imports for client analyses: generated Layer-1/2 facts and the staged call
  graph. Start with `include Argus.Rules.Clientlib.Imports`.
  `call_edge` is produced once by stage 0 and reused across analyses
  (`Argus.Rules.Staged.Stage0` declares it for both);
  Argus.Analysis.run_rules/3 runs that stage. `call_reachable` is derived on demand
  because its full closure can be large.
  Intra-function control flow is computed in Elixir (`Argus.Cfg`) and exposed through
  facts such as conditional_call and def_use. For site ordering, use
  `Argus.Rules.Clientlib.Order` over site_block/block_flow rather than rebuilding an
  instruction-level CFG.

  It brings every relation of the library into a program's scope, and a relation of
  the program's own may not share a name with one of them (the linker says which
  two modules declare it). A program that reads only the bytecode facts and the call
  graph includes those alone:

      include Argus.Rules.Base               # the bytecode facts
      include Argus.Rules.Staged.Stage0      # call_edge, call_site
      include Argus.Rules.Clientlib.Functions  # func_text
      include Argus.Rules.Clientlib.Reach    # the walks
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

  # The call graph and the other relations stage 0 publishes, each
  # declared once for the stage and its readers.
  include Argus.Rules.Staged.Stage0

  # What the arguments stage publishes: the calls argus knows by name,
  # what each call hands its callee and what it does.
  include Argus.Rules.Staged.Arguments

  # Which literals each parameter may hold, as the values stage publishes
  # them. FlowLog prunes them from a program that reads none, and only an
  # analysis that reads one waits on the stage.
  include Argus.Rules.Staged.Values

  @doc """
  The staged instruction where func calls project function callee. Use it to anchor
  function-level findings without reading remote_call.
  """
  relation call_instr(func: func_id, callee: func_id, id: instr_id)

  rule call_instr(f, g, id) do
    call_site(id: id, caller: f, callee_mod: mod, callee_func: name, arity: arity)
    g = {:mfa, mod, name, arity}
    function_def(func: g)
  end

  @doc "A function and the module it is defined in."
  relation in_module(func: func_id, mod: module_name)

  rule in_module(f, m), do: function_def(func: f, mod: m)

  @doc """
  An exit signal `func` sends at `id` that may stop its target: exit/2 to a process
  other than itself, unless its reason is `:normal`, which stops no process that does
  not trap exits (exit_reason) and reaches one that does as a message.
  """
  relation stopping_exit(id: instr_id, func: func_id, target: exit_target)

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
  relation param_field(func: func_id, pos: symbol, field: symbol)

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
  relation call_reachable(from: func_id, to: func_id), library: true
  include Argus.Rules.Clientlib.CallReachableRules

  # Non-module targets use dynamic, :dynamic, or via:Registry. Definition/behaviour joins
  # naturally reject them; rules carrying target strings into findings must filter all
  # three explicitly.

  # A function's ID as text, for the columns that hold text.
  include Argus.Rules.Clientlib.Functions

  # Reachability components (`Argus.Rules.Clientlib.Reach`).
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
