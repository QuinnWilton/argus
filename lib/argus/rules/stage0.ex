defmodule Argus.Rules.Stage0 do
  @moduledoc """
  Stage 0 — the shared derived call graph.

  Every analysis walks `call_edge`. This program derives it once from the
  bytecode, and the analyses take the result as facts (the relations are
  declared once for both, in `Argus.Rules.Staged.Stage0`), so none reads
  the layer-1 relations (`instruction`, `remote_call`, `function_def` and
  friends) that churn on any edit to a function body. The output is far more stable than its
  input: an edit that changes no call leaves call_edge byte-identical, and
  a memoizing driver stops there instead of re-solving every analysis.

  Outputs are written as `.facts` (the fact-file extension and the same
  tab-separated format inputs are read in) so the directory can be handed
  straight back to an analysis run with no renaming step.
  """

  use Herbrand.Rules

  include Argus.Rules.Base
  include Argus.Rules.Staged.Stage0

  # Each staged relation is declared, with what it means, in
  # Argus.Rules.Staged.Stage0; its rules and its output are here.

  # call_edge.
  include Argus.Rules.Clientlib.CallgraphRules
  output call_edge, file: "call_edge.facts"

  # call_site.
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
  relation anchor_api(mod: module_name, func: symbol)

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

  # unconditional_call_edge.
  rule unconditional_call_edge(caller, callee) do
    remote_call(id: id, caller: caller, mod: mod, func: func, arity: arity)
    not conditional_call(id)
    callee = {:mfa, mod, func, arity}
  end

  rule unconditional_call_edge(caller, callee) do
    bif_call(id: id, caller: caller, mod: mod, func: func, arity: arity)
    not conditional_call(id)
    callee = {:mfa, mod, func, arity}
  end

  rule unconditional_call_edge(caller, target) do
    local_call(id: id, caller: caller, target: target)
    not conditional_call(id)
    function_def(func: target)
  end

  output unconditional_call_edge, file: "unconditional_call_edge.facts"

  # call_tag.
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

  # call_tag_arity.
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

  # fun_handed_to.
  rule fun_handed_to(f, g, callee) do
    fun_handed(id: id, caller: f, callee: g)
    remote_call(id: id, caller: f, mod: mod, func: func, arity: arity)
    callee = {:mfa, mod, func, arity}
  end

  rule fun_handed_to(f, g, callee) do
    fun_handed(id: id, caller: f, callee: g)
    local_call(id: id, caller: f, target: callee)
  end

  output fun_handed_to, file: "fun_handed_to.facts"

  # fun_built.
  rule fun_built(f, g), do: closure_def(f, g)

  output fun_built, file: "fun_built.facts"

  # function_of_text.
  include Argus.Rules.Clientlib.Functions

  @doc "A function the bytecode's facts name."
  relation named_function(func: func_id), inline: true

  rule named_function(f), do: function_def(func: f)
  rule named_function({:mfa, m, n, a}), do: remote_call(mod: m, func: n, arity: a)
  rule named_function({:mfa, m, n, a}), do: bif_call(mod: m, func: n, arity: a)
  # A spawn whose function the bytecode does not name names no function.
  rule named_function({:mfa, m, n, a}) do
    spawn_call(mod: spelled, func: n, arity: a)
    module_named(spelled, m)
  end

  rule named_function(f), do: local_call(target: f)
  rule named_function(f), do: fun_ref(callee: f)
  rule named_function(f), do: fun_handed(callee: f)
  rule named_function(f), do: closure_def(closure_func: f)
  rule named_function(f), do: resolved_apply(target: f)

  rule function_of_text(text, f) do
    named_function(f)
    func_text(f, text)
  end

  output function_of_text, file: "function_of_text.facts"
end
