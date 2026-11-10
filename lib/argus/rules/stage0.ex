defmodule Argus.Rules.Stage0 do
  @moduledoc """
  Stage 0 — the shared derived call graph.

  Every analysis walks `call_edge`. This program derives it once from the
  bytecode, and the analyses take the result as facts (see
  clientlib/imports.dl), so none reads the layer-1 relations
  (`instruction`, `remote_call`, `function_def` and friends) that churn on
  any edit to a function body. The output is far more stable than its
  input: an edit that changes no call leaves call_edge byte-identical, and
  a memoizing driver stops there instead of re-solving every analysis.

  Outputs are written as `.facts` (the fact-file extension and the same
  tab-separated format inputs are read in) so the directory can be handed
  straight back to an analysis run with no renaming step.
  """

  use Herbrand.Rules

  include Argus.Rules.Base

  @doc """
  Only call_edge is staged, never its transitive closure: the closure is
  quadratic in the worst case, and materializing it would trade a cheap
  fixpoint for an expensive write-then-read on every solve. No
  shipped analysis takes the closure either: each walks call_edge from
  the functions it cares about, bounded (clientlib/reach.dl), and
  `call_reachable` in clientlib/imports.dl is left to clients, which
  FlowLog prunes from any program that does not read it.
  """
  relation call_edge(caller: func_id, callee: symbol)
  include Argus.Rules.Clientlib.CallgraphRules
  output call_edge, file: "call_edge.facts"

  @doc """
  The instruction-level sites a supervision analysis can anchor a
  coupling at: calls into functions defined in the project (remote and
  local), the GenServer.call/cast a function performs itself, and the
  few library calls a finding anchors at (anchor_api). Derived once here
  for the same reason as call_edge — it keeps `remote_call` and
  `local_call` out of the input set of analyses that only reason about
  supervision structure, while their findings still point at the
  instruction.
  """
  relation call_site(
             id: instr_id,
             caller: func_id,
             callee_mod: symbol,
             callee_func: symbol,
             arity: number
           )

  rule call_site(id: id, caller: caller, callee_mod: mod, callee_func: func, arity: arity) do
    remote_call(id: id, caller: caller, mod: mod, func: func, arity: arity)
    function_def(mod: mod)
  end

  rule call_site(id: id, caller: caller, callee_mod: mod, callee_func: func, arity: arity) do
    local_call(id: id, caller: caller, target: target, arity: arity)
    function_def(func: target, mod: mod, name: func)
  end

  rule call_site(id: id, caller: caller, callee_mod: mod, callee_func: func, arity: arity) do
    remote_call(id: id, caller: caller, mod: mod, func: func, arity: arity)
    anchor_api(mod, func)
  end

  @doc """
  The library calls findings point at: a synchronous call, a child
  started under a supervisor, a tree started, a socket waited on; the
  call that hands a function's fun to a child, and a task started and
  awaited (runs_elsewhere, in runs_elsewhere.dl).
  """
  relation anchor_api(mod: symbol, func: symbol)

  facts anchor_api: [
          {"GenServer", "call"},
          {"GenServer", "cast"},
          {":gen_server", "call"},
          {":gen_server", "cast"},
          {":gen_statem", "call"},
          {":gen_statem", "cast"},
          {"GenStateMachine", "call"},
          {"GenStateMachine", "cast"},
          {"DynamicSupervisor", "start_child"},
          {"Supervisor", "start_link"},
          {":gen_tcp", "recv"},
          {":ssl", "recv"},
          {"Supervisor", "start_child"},
          {"Task", "async"},
          {"Task", "await"},
          {"Task", "await_many"},
          {"Task", "yield"},
          {"Task", "yield_many"},
          {"Task.Supervisor", "async"},
          {"Task.Supervisor", "async_nolink"}
        ]

  output call_site, file: "call_site.facts"

  @doc """
  The call-graph edges that run on every path through the caller: at
  least one site for the pair is not control-dependent on a branch.
  `conditional_call` and the per-site relations are positional and churn
  on body edits; this pair set is as stable as call_edge, which is why
  the "is the path from init conditional?" question is answered here.
  """
  relation unconditional_call_edge(caller: func_id, callee: symbol)

  rule unconditional_call_edge(caller, callee) do
    remote_call(id: id, caller: caller, mod: mod, func: func, arity: arity)
    not conditional_call(id)
    callee = mod <> ":" <> func <> "/" <> to_string(arity)
  end

  rule unconditional_call_edge(caller, callee) do
    bif_call(id: id, caller: caller, mod: mod, func: func, arity: arity)
    not conditional_call(id)
    callee = mod <> ":" <> func <> "/" <> to_string(arity)
  end

  rule unconditional_call_edge(caller, target) do
    local_call(id: id, caller: caller, target: target)
    not conditional_call(id)
    function_def(func: target)
  end

  output unconditional_call_edge, file: "unconditional_call_edge.facts"

  @doc """
  The message tag a GenServer.call/cast site sends: the first element of
  a tuple, or a bare atom. Derived here, once, over def_use — reaching
  definitions, so it is the write that feeds the call rather than the
  one textually nearest it — and staged as a small, stable relation, so
  that the analyses attributing dynamic-target calls by tag never read
  the positional value-flow relations themselves.
  """
  relation call_tag(id: instr_id, caller: func_id, kind: symbol, tag: symbol)

  rule call_tag(id: id, caller: caller, kind: "call", tag: tag) do
    remote_call(id: id, caller: caller, mod: gs, func: "call")
    (gs = "GenServer") or (gs = ":gen_server")
    def_use(write_id, id)
    tuple_literal(id: write_id, reg: "x1", tag: tag)
  end

  rule call_tag(id: id, caller: caller, kind: "call", tag: tag) do
    remote_call(id: id, caller: caller, mod: gs, func: "call")
    (gs = "GenServer") or (gs = ":gen_server")
    def_use(write_id, id)
    literal_value(write_id, "x1", tag)
    match(":.*", tag)
  end

  rule call_tag(id: id, caller: caller, kind: "cast", tag: tag) do
    remote_call(id: id, caller: caller, mod: gs, func: "cast", arity: 2)
    (gs = "GenServer") or (gs = ":gen_server")
    def_use(write_id, id)
    tuple_literal(id: write_id, reg: "x1", tag: tag)
  end

  rule call_tag(id: id, caller: caller, kind: "cast", tag: tag) do
    remote_call(id: id, caller: caller, mod: gs, func: "cast", arity: 2)
    (gs = "GenServer") or (gs = ":gen_server")
    def_use(write_id, id)
    literal_value(write_id, "x1", tag)
    match(":.*", tag)
  end

  output call_tag, file: "call_tag.facts"

  @doc """
  The shape of the message a call_tag site sends: 0 for the bare atom,
  N for an N-tuple whose first element is the tag. A handler clause that
  takes messages by shape alone (callback_open) takes the request in one
  shape only: `cmd when is_atom(cmd)` takes `:version`, not
  `{:version, n}`.
  """
  relation call_tag_arity(id: instr_id, arity: number)

  rule call_tag_arity(id, n) do
    call_tag(id: id)
    def_use(write_id, id)
    tuple_literal(id: write_id, reg: "x1", size: n)
  end

  rule call_tag_arity(id, 0) do
    call_tag(id: id)
    def_use(write_id, id)
    literal_value(write_id, "x1", tag)
    match(":.*", tag)
  end

  output call_tag_arity, file: "call_tag_arity.facts"

  @doc """
  Which function each call a fun is handed to calls (fun_handed names
  the call by its instruction): `Enum:each/2`, `:telemetry:attach/4`, a
  local helper. runs_elsewhere asks it whether that call runs the fun
  on the caller's stack, starts a process on it or keeps it for later.
  Staged, so the analyses read neither remote_call nor local_call for it.
  """
  relation fun_handed_to(caller: func_id, fun: func_id, callee: symbol)

  rule fun_handed_to(f, g, callee) do
    fun_handed(id: id, caller: f, callee: g)
    remote_call(id: id, caller: f, mod: mod, func: func, arity: arity)
    callee = mod <> ":" <> func <> "/" <> to_string(arity)
  end

  rule fun_handed_to(f, g, callee) do
    fun_handed(id: id, caller: f, callee: g)
    local_call(id: id, caller: f, target: callee)
  end

  output fun_handed_to, file: "fun_handed_to.facts"

  @doc """
  The funs a function builds with make_fun3: a closure, or a local
  capture (`&helper/1`), which names the function itself rather than a
  `-fun-N-` lambda. Their call-graph edges are call_edge's; staged apart
  so runs_elsewhere can tell a fun func builds from a call it makes
  without reading closure_def, and as stable as call_edge.
  """
  relation fun_built(caller: func_id, fun: func_id)

  rule fun_built(f, g), do: closure_def(f, g)

  output fun_built, file: "fun_built.facts"
end
