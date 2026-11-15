defmodule Argus.Rules.Clientlib.Reach do
  @moduledoc """
  Seeded call-graph reachability components. Backward components find the callers of
  relevant sites; forward components find the work reached from selected entries.
  Seeds reach themselves; seed the first caller hop to exclude the source function.

  A component walks an `edge` its instance gives it, an inline relation: what the
  instance gives is written into the walk, so an edge costs no relation, and neither
  does a `seed` or a `root` given whole.

      instance own = Backward, edge: own_stack_edge, seed: blocking_site

  The edges analyses share are named once: `call_edge` itself (call, closure and
  fun-reference edges); in `Argus.Rules.Clientlib.RunsElsewhere` `own_stack_edge`
  (less detached and deferred execution) and `same_module_edge`; in
  `Argus.Rules.Clientlib.StagedProcesses` `holding_edge` (and the tasks a caller
  awaits); and the `same_module_` forms of each. An instance that leaves some edges
  out gives `edge` a rule that says so (`not side_call(f, g)`), and one that follows
  more gives it a second.

  Instantiate the needed component, give it `edge` and `seed` or `root`, and read
  `reaches`. A component's relations are not schema relations and add no inputs.

  A walk's nodes are functions. What it carries beside them (a backward walk's
  `target`, a forward walk's `root`) is whatever the instance seeds: an instruction,
  a name, or a function. The walk is written once, with that column's type left to
  the component that extends it: `Backward` carries text, `BackwardToFunction` a
  function, and so for the others. `BackwardWalk` and `ForwardWalk` leave their
  `node` too, so a program outside argus can walk a graph of its own
  (`examples/contributor/reachability.exs` walks names).

  ## From 0.21

  0.21's `reach.dl` had a component for each walk over each edge, and a `cut` member
  for the edges to leave out. A walk is now one of four (`Backward`, `BackwardSet`,
  `Forward`, `ForwardSet`; `BackwardToFunction` and `ForwardFromFunction` where what
  it carries is a function), and the edge is what its instance gives:

  | 0.21 | now |
  |---|---|
  | `CallReach`, `CallReachSet`, `ForwardCallReach`, `ForwardCallReachSet` | the walk, `edge: call_edge` |
  | `SameProcessReach`, `SameProcessReachSet` | the walk, `edge: own_stack_edge` |
  | `HoldingReach` | `Backward`, `edge: holding_edge` |
  | `IntraModuleReach`, `ForwardIntraModuleReach` | the walk, `edge: same_module_edge` |
  | a `...Cut` component and its `cut` | the walk, and a rule of the instance's `edge` that leaves the cut out: `rule walk.edge(f, g), do: call_edge(f, g) and not cut(f, g)` |

  0.21's `Backward` and `Forward` were the walks with no edge at all, which the
  others extended: `BackwardWalk` and `ForwardWalk` are that now, and `Backward` and
  `Forward` are walks over functions.
  """

  # A program outside argus instantiates these over relations of its own
  # (`examples/contributor/reachability.exs`), so every relation here is a
  # library relation: its columns stay the `symbol` they are declared.
  use Herbrand.Rules, library: true

  # ── Backward: which functions reach a seeded (func, target) ──────────

  component BackwardWalk do
    relation edge(func: node, callee: node), inline: true
    relation seed(func: node, target: target)
    relation reaches(func: node, target: target)
    rule reaches(f, t), do: seed(f, t)

    rule reaches(f, t) do
      edge(f, g)
      reaches(g, t)
    end
  end

  component Backward, extends: BackwardWalk do
    type node :: func_id
    type target :: symbol
  end

  component BackwardToFunction, extends: BackwardWalk do
    type node :: func_id
    type target :: func_id
  end

  # Backward parameter flow through `call_arg_derived`. A caller parameter reaches a
  # target when data derived from it enters a callee parameter that reaches the target.
  # Closure captures are trailing parameters, so no separate closure edge is needed. Seed
  # only relevant sink arguments.

  component ParamReach do
    relation seed(func: func_id, pos: number, target: symbol)
    relation reaches(func: func_id, pos: number, target: symbol)
    rule reaches(f, p, t), do: seed(f, p, t)

    rule reaches(f, p, t) do
      call_arg_derived(caller: f, callee: g, arg_pos: k, param_pos: p)
      reaches(g, k, t)
    end
  end

  # Broader backward data flow using `call_arg_reads` plus `call_arg_derived` for closure
  # elements. Runtime call results are treated as derived from their arguments even
  # without a known propagator. Suitable for conservative caller-input checks, not exact
  # taint claims.
  component ParamReadsReach do
    relation seed(func: func_id, pos: number, target: symbol)
    relation reaches(func: func_id, pos: number, target: symbol)
    rule reaches(f, p, t), do: seed(f, p, t)

    rule reaches(f, p, t) do
      call_arg_reads(caller: f, callee: g, arg_pos: k, origin: {:param, p})
      reaches(g, k, t)
    end

    rule reaches(f, p, t) do
      call_arg_derived(caller: f, callee: g, arg_pos: k, param_pos: p)
      reaches(g, k, t)
    end
  end

  # ── Backward, as a set: which functions reach any seed ───────────────

  component BackwardSet do
    relation edge(func: func_id, callee: func_id), inline: true
    relation seed(func: func_id)
    relation reaches(func: func_id)
    rule reaches(f), do: seed(f)

    rule reaches(f) do
      edge(f, g)
      reaches(g)
    end
  end

  # ── Forward: what each root reaches ──────────────────────────────────

  component ForwardWalk do
    relation edge(func: node, callee: node), inline: true
    relation root(root: root, func: node)
    relation reaches(root: root, func: node)
    rule reaches(r, f), do: root(r, f)

    rule reaches(r, h) do
      reaches(r, g)
      edge(g, h)
    end
  end

  component Forward, extends: ForwardWalk do
    type node :: func_id
    type root :: symbol
  end

  component ForwardFromFunction, extends: ForwardWalk do
    type node :: func_id
    type root :: func_id
  end

  # A root that is what a started process runs: only a function is walked
  # from, and the walk is still asked of the start as a whole.
  component ForwardFromStart, extends: ForwardWalk do
    type node :: func_id
    type root :: runs
  end

  component ForwardSet do
    relation edge(func: func_id, callee: func_id), inline: true
    relation root(func: func_id)
    relation reaches(func: func_id)
    rule reaches(f), do: root(f)

    rule reaches(h) do
      reaches(g)
      edge(g, h)
    end
  end

  # Depth-bounded reachability for nearby dependencies. For example, limit(3) covers
  # terminate, its cleanup helper and that helper's API call. `calls` holds the functions
  # one edge or more from a root, at the fewest edges; `reaches` adds the roots. Over
  # `call_edge` as it stands the walk is forward; over the same edge turned round
  # (`rule near.edge(h, g), do: call_edge(g, h)`) it runs from a few interesting
  # functions to the callers that reach them within `limit` calls.
  component BoundedWalk do
    relation edge(func: func_id, callee: func_id), inline: true
    relation root(root: root, func: func_id)
    relation limit(calls: number)
    relation calls(root: root, func: func_id, depth: min(number))
    relation reaches(root: root, func: func_id)

    rule calls(r, h, 1) do
      root(r, g)
      limit(n)
      n > 0
      edge(g, h)
    end

    rule calls(r, h, d + 1) do
      calls(r, g, d)
      limit(n)
      d < n
      edge(g, h)
    end

    rule reaches(r, f), do: root(r, f)
    rule reaches(r, f), do: calls(root: r, func: f)
  end

  component Bounded, extends: BoundedWalk do
    type root :: symbol
  end

  component BoundedFromFunction, extends: BoundedWalk do
    type root :: func_id
  end

  # Forward reach along paths without a guard of the requested kind. `guarded` cuts call
  # sites; `guarded_edge` cuts closure edges; fun references are followed. The complement
  # identifies functions guarded on every entry path.
  component ForwardUnguardedSet do
    relation root(func: func_id, kind: symbol)
    relation guarded(call: symbol, kind: symbol)
    relation guarded_edge(func: func_id, callee: func_id, kind: symbol)
    relation reaches(func: func_id, kind: symbol)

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
    relation seed(func: func_id, target: func_id)
    relation guarded(call: symbol)
    relation reaches(func: func_id, target: func_id)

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
  component BackwardUnguardedSameProcessWalk do
    relation seed(func: func_id, target: target)
    relation guarded(call: symbol)
    relation reaches(func: func_id, target: target)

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

  component BackwardUnguardedSameProcess, extends: BackwardUnguardedSameProcessWalk do
    type target :: symbol
  end

  component BackwardUnguardedSameProcessToFunction, extends: BackwardUnguardedSameProcessWalk do
    type target :: func_id
  end
end
