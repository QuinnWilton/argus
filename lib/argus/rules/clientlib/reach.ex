defmodule Argus.Rules.Clientlib.Reach do
  @moduledoc """
  Seeded call-graph reachability components. Backward variants find callers of relevant
  sites; forward variants find work reached from selected entries. Seeds reach
  themselves; seed the first caller hop to exclude the source function.
  Plain reach follows call, closure, and fun-reference edges. SameProcess excludes
  detached/deferred execution and requires runs_elsewhere.dl. IntraModule restricts
  traversal to one module. Each variant traverses call_edge directly rather than
  copying the graph per instance.
  Instantiate the needed component, populate seed/root, and read reaches. Indented
  component declarations are not schema relations and add no inputs.
  """

  # A program outside argus instantiates these over relations of its own
  # (`examples/contributor/reachability.exs`), so every relation here is a
  # library relation: its columns stay the `symbol` they are declared.
  use Herbrand.Rules, library: true

  # ── Backward: which functions reach a seeded (func, target) ──────────

  component Backward do
    relation seed(func: symbol, target: symbol)
    relation reaches(func: symbol, target: symbol)
    rule reaches(f, t), do: seed(f, t)
  end

  component CallReach, extends: Backward do
    rule reaches(f, t) do
      call_edge(f, g)
      reaches(g, t)
    end
  end

  # Follow the caller's own work. Exclude functions started in another process; retain
  # inline closures, such as those passed to Enum.each.
  component SameProcessReach, extends: Backward do
    rule reaches(f, t) do
      call_edge(f, g)
      not runs_elsewhere(f, g)
      reaches(g, t)
    end
  end

  # SameProcessReach with instance-defined cut edges excluded. Use cuts to bound a phase,
  # such as init before acknowledgement, or to exclude side paths.
  component SameProcessReachCut, extends: Backward do
    relation cut(func: symbol, callee: symbol)

    rule reaches(f, t) do
      call_edge(f, g)
      not runs_elsewhere(f, g)
      not cut(f, g)
      reaches(g, t)
    end
  end

  # Work the caller waits for: its own stack plus tasks it awaits. See awaits_task in
  # runs_elsewhere.dl.
  component HoldingReach, extends: Backward do
    rule reaches(f, t) do
      call_edge(f, g)
      not runs_elsewhere(f, g)
      reaches(g, t)
    end

    rule reaches(f, t) do
      awaits_task(func: f, runs: g)
      reaches(g, t)
    end
  end

  component IntraModuleReach, extends: Backward do
    rule reaches(f, t) do
      call_edge(f, g)
      function_def(func: f, mod: m)
      function_def(func: g, mod: m)
      reaches(g, t)
    end
  end

  # Backward parameter flow through `call_arg_derived`. A caller parameter reaches a
  # target when data derived from it enters a callee parameter that reaches the target.
  # Closure captures are trailing parameters, so no separate closure edge is needed. Seed
  # only relevant sink arguments.

  component ParamReach do
    relation seed(func: symbol, pos: number, target: symbol)
    relation reaches(func: symbol, pos: number, target: symbol)
    rule reaches(f, p, t), do: seed(f, p, t)

    rule reaches(f, p, t) do
      call_arg_derived(caller: f, callee: g, arg_pos: k, param_pos: p)
      reaches(g, k, t)
    end
  end

  # Broader backward data flow using `call_arg_reads` plus `call_arg_derived` for closure
  # elements. Runtime call results are treated as derived from their arguments even
  # without a known propagator. Suitable for conservative caller-input checks, not exact
  # taint claims. Positions use symbols.
  component ParamReadsReach do
    relation seed(func: symbol, pos: symbol, target: symbol)
    relation reaches(func: symbol, pos: symbol, target: symbol)
    rule reaches(f, p, t), do: seed(f, p, t)

    rule reaches(f, p, t) do
      call_arg_reads(caller: f, callee: g, arg_pos: k, kind: "param", source: p)
      reaches(g, k_text, t)
      k_text = to_string(k)
    end

    rule reaches(f, to_string(p), t) do
      call_arg_derived(caller: f, callee: g, arg_pos: k, param_pos: p)
      reaches(g, k_text, t)
      k_text = to_string(k)
    end
  end

  # ── Backward, as a set: which functions reach any seed ───────────────

  component BackwardSet do
    relation seed(func: symbol)
    relation reaches(func: symbol)
    rule reaches(f), do: seed(f)
  end

  component CallReachSet, extends: BackwardSet do
    rule reaches(f) do
      call_edge(f, g)
      reaches(g)
    end
  end

  component SameProcessReachSet, extends: BackwardSet do
    rule reaches(f) do
      call_edge(f, g)
      not runs_elsewhere(f, g)
      reaches(g)
    end
  end

  # The same, less the edges the instance names `cut` (another phase's,
  # or a side path's, as SameProcessReachCut).
  component SameProcessReachSetCut, extends: BackwardSet do
    relation cut(func: symbol, callee: symbol)

    rule reaches(f) do
      call_edge(f, g)
      not runs_elsewhere(f, g)
      not cut(f, g)
      reaches(g)
    end
  end

  # ── Forward: what each root reaches ──────────────────────────────────

  component Forward do
    relation root(root: symbol, func: symbol)
    relation reaches(root: symbol, func: symbol)
    rule reaches(r, f), do: root(r, f)
  end

  component ForwardCallReach, extends: Forward do
    rule reaches(r, h) do
      reaches(r, g)
      call_edge(g, h)
    end
  end

  # ForwardCallReach, less the edges the instance names `cut` (effects:
  # the edge into what a start runs in a new process).
  component ForwardCallReachCut, extends: Forward do
    relation cut(func: symbol, callee: symbol)

    rule reaches(r, h) do
      reaches(r, g)
      call_edge(g, h)
      not cut(g, h)
    end
  end

  # Forward same-process reachability, excluding instance-defined cut edges such as side
  # paths.
  component ForwardSameProcessReachCut, extends: Forward do
    relation cut(func: symbol, callee: symbol)

    rule reaches(r, h) do
      reaches(r, g)
      call_edge(g, h)
      not runs_elsewhere(g, h)
      not cut(g, h)
    end
  end

  # Forward, staying inside the root's module: a server's own stack.
  component ForwardIntraModuleReach, extends: Forward do
    rule reaches(r, h) do
      reaches(r, g)
      call_edge(g, h)
      function_def(func: g, mod: m)
      function_def(func: h, mod: m)
    end
  end

  # Forward reach within the root's module and process. Exclude closures handed to tasks,
  # spawns or registrars (runs_elsewhere); their receives and monitors belong to other
  # execution contexts.
  component ForwardIntraModuleSameProcessReach, extends: Forward do
    rule reaches(r, h) do
      reaches(r, g)
      call_edge(g, h)
      not runs_elsewhere(g, h)
      function_def(func: g, mod: m)
      function_def(func: h, mod: m)
    end
  end

  # ForwardIntraModuleSameProcessReach, less the edges the instance names
  # `cut` (mailbox: a call back into the server's handle_info/2).
  component ForwardIntraModuleSameProcessReachCut, extends: Forward do
    relation cut(func: symbol, callee: symbol)

    rule reaches(r, h) do
      reaches(r, g)
      call_edge(g, h)
      not runs_elsewhere(g, h)
      not cut(g, h)
      function_def(func: g, mod: m)
      function_def(func: h, mod: m)
    end
  end

  # The same, and a task the process waits for (awaits_task,
  # runs_elsewhere.dl): what holds the root up until it returns.
  component ForwardIntraModuleHoldingReach, extends: ForwardIntraModuleSameProcessReach do
    rule reaches(r, h) do
      reaches(r, g)
      awaits_task(func: g, runs: h)
      function_def(func: g, mod: m)
      function_def(func: h, mod: m)
    end
  end

  component ForwardSet do
    relation root(func: symbol)
    relation reaches(func: symbol)
    rule reaches(f), do: root(f)
  end

  component ForwardCallReachSet, extends: ForwardSet do
    rule reaches(h) do
      reaches(g)
      call_edge(g, h)
    end
  end

  # Functions reached on any root's own stack, excluding detached work and
  # instance-defined cut edges.
  component ForwardSameProcessReachSetCut, extends: ForwardSet do
    relation cut(func: symbol, callee: symbol)

    rule reaches(h) do
      reaches(g)
      call_edge(g, h)
      not runs_elsewhere(g, h)
      not cut(g, h)
    end
  end

  # Depth-bounded reachability for nearby dependencies. For example, limit(3) covers
  # terminate, its cleanup helper and that helper's API call. `calls` holds the functions
  # one call or more from a root, at the fewest calls; `reaches` adds the roots.
  component ForwardBoundedCallReach do
    relation root(root: symbol, func: symbol)
    relation limit(calls: number)
    relation calls(root: symbol, func: symbol, depth: min(number))
    relation reaches(root: symbol, func: symbol)

    rule calls(r, h, 1) do
      root(r, g)
      limit(n)
      n > 0
      call_edge(g, h)
    end

    rule calls(r, h, d + 1) do
      calls(r, g, d)
      limit(n)
      d < n
      call_edge(g, h)
    end

    rule reaches(r, f), do: root(r, f)
    rule reaches(r, f), do: calls(root: r, func: f)
  end

  # Forward reach along paths without a guard of the requested kind. `guarded` cuts call
  # sites; `guarded_edge` cuts closure edges; fun references are followed. The complement
  # identifies functions guarded on every entry path.
  component ForwardUnguardedSet do
    relation root(func: symbol, kind: symbol)
    relation guarded(call: symbol, kind: symbol)
    relation guarded_edge(func: symbol, callee: symbol, kind: symbol)
    relation reaches(func: symbol, kind: symbol)

    rule reaches(f, k), do: root(f, k)

    rule reaches(g, k) do
      reaches(f, k)
      call_instr(f, g, call)
      not guarded(call, k)
    end

    rule reaches(g, k) do
      reaches(f, k)
      closure_def(f, g)
      not guarded_edge(f, g, k)
    end

    rule reaches(g, k) do
      reaches(f, k)
      fun_ref(f, g)
    end
  end

  # Walk backward through edges the instance does not mark guarded. For fun_handed, test
  # the receiving call's guard; other edges without call instructions remain open. If all
  # incoming paths are guarded, a seed reaches only itself.
  component BackwardUnguarded do
    relation seed(func: symbol, target: symbol)
    relation guarded(call: symbol)
    relation reaches(func: symbol, target: symbol)

    rule reaches(f, t), do: seed(f, t)

    rule reaches(f, t) do
      reaches(h, t)
      call_instr(f, h, id)
      not guarded(id)
    end

    rule reaches(f, t) do
      reaches(h, t)
      fun_handed(id: id, caller: f, callee: h)
      not guarded(id)
    end

    rule reaches(f, t) do
      reaches(h, t)
      call_edge(f, h)
      not call_instr(func: f, callee: h)
      not fun_handed(caller: f, callee: h)
    end
  end

  # BackwardUnguarded restricted to one process's stack. Exclude detached or deferred
  # work, such as task closures, spawned functions and registered callbacks
  # (runs_elsewhere).
  component BackwardUnguardedSameProcess do
    relation seed(func: symbol, target: symbol)
    relation guarded(call: symbol)
    relation reaches(func: symbol, target: symbol)

    rule reaches(f, t), do: seed(f, t)

    rule reaches(f, t) do
      reaches(h, t)
      call_instr(f, h, id)
      not guarded(id)
    end

    rule reaches(f, t) do
      reaches(h, t)
      fun_handed(id: id, caller: f, callee: h)
      not guarded(id)
      not runs_elsewhere(f, h)
    end

    rule reaches(f, t) do
      reaches(h, t)
      call_edge(f, h)
      not runs_elsewhere(f, h)
      not call_instr(func: f, callee: h)
      not fun_handed(caller: f, callee: h)
    end
  end

  # The same, walked against the edges: from a few interesting functions
  # to the callers that reach them within `limit` calls.
  component BackwardBoundedCallReach do
    relation root(root: symbol, func: symbol)
    relation limit(calls: number)
    relation calls(root: symbol, func: symbol, depth: min(number))
    relation reaches(root: symbol, func: symbol)

    rule calls(r, g, 1) do
      root(r, h)
      limit(n)
      n > 0
      call_edge(g, h)
    end

    rule calls(r, g, d + 1) do
      calls(r, h, d)
      limit(n)
      d < n
      call_edge(g, h)
    end

    rule reaches(r, f), do: root(r, f)
    rule reaches(r, f), do: calls(root: r, func: f)
  end
end
