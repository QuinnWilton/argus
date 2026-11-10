defmodule Argus.Rules.Clientlib.CallgraphRules do
  @moduledoc """
  Shared call_edge rules. Declare call_edge(caller: symbol, callee: symbol) first.
  Requires remote_call, bif_call, local_call, function_def, closure_def, fun_ref and
  resolved_apply from base.dl.
  """

  use Herbrand.Rules

  # Remote call: caller function -> "mod:func/arity" string.
  rule call_edge(caller_func, callee) do
    remote_call(caller: caller_func, mod: mod, func: func, arity: arity)
    callee = mod <> ":" <> func <> "/" <> to_string(arity)
  end

  # BIF call: caller function -> "mod:func/arity".
  rule call_edge(caller_func, callee) do
    bif_call(caller: caller_func, mod: mod, func: func, arity: arity)
    callee = mod <> ":" <> func <> "/" <> to_string(arity)
  end

  # Local call: target is an MFA string matching a function_def's func field.
  rule call_edge(caller_func, target) do
    local_call(caller: caller_func, target: target)
    function_def(func: target)
  end

  # Call relations carry their caller directly. Avoid joining positional `instruction`
  # rows so call-graph inputs remain stable across unrelated body edits.

  # Closure construction adds a possible execution edge to the lifted closure function.
  # This lets call reachability include bodies passed to higher-order APIs.
  rule call_edge(parent, child), do: closure_def(parent, child)

  # A fun reference passed to another call adds a possible execution edge. Same-process
  # walks can exclude it when execution is deferred or detached. Direct calls retain
  # their own edges and need no fun_ref row.
  rule call_edge(f, g), do: fun_ref(f, g)

  # Treat a resolved apply target as a call edge, even when the compiler could not
  # identify the target statically.
  rule call_edge(f, g), do: resolved_apply(caller: f, target: g)
end
