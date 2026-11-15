defmodule Argus.Rules.Staged.Stage0 do
  @moduledoc """
  The relations stage 0 publishes (`Argus.Rules.Stage0`), each declared
  once: for the stage, whose rules derive them, and for every program
  that runs after it and reads them as facts.

  A relation here is `shared: true`, so no module says which of the two
  a program is. The stage's program derives each and writes it to a
  `.facts` file; in any other program nothing derives them, and the
  linker makes each an input read from that file (`Herbrand.Link`).
  FlowLog prunes the ones a program does not read.

  Only what the stage writes for other programs belongs here: a relation
  added here is one the stage must derive and output, which the build
  checks (`Argus.Lints.Closure`).
  """

  use Herbrand.Rules

  @doc """
  The call graph, derived once by stage 0 and read by every analysis.

  Only call_edge is staged, never its transitive closure: the closure is
  quadratic in the worst case, and materializing it would trade a cheap
  fixpoint for an expensive write-then-read on every solve. No
  shipped analysis takes the closure either: each walks call_edge from
  the functions it cares about, bounded (clientlib/reach.dl), and
  `call_reachable` in clientlib/imports.dl is left to clients, which
  FlowLog prunes from any program that does not read it.
  """
  relation call_edge(caller: func_id, callee: func_id), shared: true

  @doc """
  The instruction-level sites a supervision analysis can anchor a
  coupling at: calls into functions defined in the project (remote and
  local), the GenServer.call/cast a function performs itself, and the
  few library calls a finding anchors at (anchor_api). Derived once in
  stage 0 for the same reason as call_edge — it keeps `remote_call` and
  `local_call` out of the input set of analyses that only reason about
  supervision structure, while their findings still point at the
  instruction.
  """
  relation call_site(
             id: instr_id,
             caller: func_id,
             callee_mod: module_name,
             callee_func: symbol,
             arity: number
           ),
           shared: true

  @doc """
  The call-graph edges that run on every path through the caller: at
  least one site for the pair is not control-dependent on a branch.
  `conditional_call` and the per-site relations are positional and churn
  on body edits; this pair set is as stable as call_edge, which is why
  the "is the path from init conditional?" question is answered in
  stage 0.
  """
  relation unconditional_call_edge(caller: func_id, callee: func_id), shared: true

  @doc """
  The message tag a GenServer.call/cast site sends: the first element of
  a tuple, or a bare atom. Derived in stage 0, once, over def_use —
  reaching definitions, so it is the write that feeds the call rather
  than the one textually nearest it — and staged as a small, stable
  relation, so that the analyses attributing dynamic-target calls by tag
  never read the positional value-flow relations themselves.
  """
  relation call_tag(id: instr_id, caller: func_id, kind: symbol, tag: symbol), shared: true

  @doc """
  The shape of the message a call_tag site sends: 0 for the bare atom,
  N for an N-tuple whose first element is the tag. A handler clause that
  takes messages by shape alone (callback_open) takes the request in one
  shape only: `cmd when is_atom(cmd)` takes `:version`, not
  `{:version, n}`.
  """
  relation call_tag_arity(id: instr_id, arity: number), shared: true

  @doc """
  Which function each call a fun is handed to calls (fun_handed names
  the call by its instruction): the caller, the fun, and the callee
  (`mod:func/arity`: `Enum:each/2`, `:telemetry:attach/4`, a local
  helper). runs_elsewhere asks it whether that call runs the fun on the
  caller's stack, starts a process on it or keeps it for later. Staged,
  so the analyses read neither remote_call nor local_call for it.
  """
  relation fun_handed_to(caller: func_id, fun: func_id, callee: func_id), shared: true

  @doc """
  The funs a function builds with make_fun3: a closure, or a local
  capture (`&helper/1`), which names the function itself rather than a
  `-fun-N-` lambda. Their call-graph edges are call_edge's; staged apart
  so runs_elsewhere can tell a fun func builds from a call it makes
  without reading closure_def, and as stable as call_edge.
  """
  relation fun_built(caller: func_id, fun: func_id), shared: true

  @doc """
  The function a text spells (`Mod:name/arity`), for a rule that holds only the
  text: a column that holds a function beside something that is none
  (`process_start.runs`, a dependence's `source`) gives the function as text, and
  nothing else in the rule names it. A function is found by its text when a fact
  relation of the bytecode names it: one the program defines, calls, starts a
  process on, refers to, hands on or builds as a closure. A text that spells a
  function no such fact names has no row. Staged, so that the analyses read none
  of those relations for it.
  """
  relation function_of_text(text: symbol, func: func_id), shared: true
end
