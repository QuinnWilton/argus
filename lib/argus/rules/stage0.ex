defmodule Argus.Rules.Stage0 do
  @moduledoc """
  Stage 0 — the shared derived call graph, and the calls argus knows by
  name.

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

  # unconditional_call_edge.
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
    callee = mod <> ":" <> func <> "/" <> to_string(arity)
  end

  rule fun_handed_to(f, g, callee) do
    fun_handed(id: id, caller: f, callee: g)
    local_call(id: id, caller: f, target: callee)
  end

  output fun_handed_to, file: "fun_handed_to.facts"

  # fun_built.
  rule fun_built(f, g), do: closure_def(f, g)

  output fun_built, file: "fun_built.facts"

  # The calls argus knows by name: every call joined with the tables of
  # calls, its arguments read off the argument facts.
  include Argus.Rules.Layer2
  include Argus.Rules.Clientlib.ApiCalls

  output sync_call, file: "sync_call.facts"
  output sync_call_timeout, file: "sync_call_timeout.facts"
  output sync_call_site, file: "sync_call_site.facts"
  output async_cast, file: "async_cast.facts"
  output async_cast_site, file: "async_cast_site.facts"
  output supervisor_call, file: "supervisor_call.facts"
  output unsafe_atom_creation, file: "unsafe_atom_creation.facts"
  output unsafe_deserialization, file: "unsafe_deserialization.facts"
  output unsafe_decompression, file: "unsafe_decompression.facts"
  output code_execution, file: "code_execution.facts"
  output rpc_call, file: "rpc_call.facts"
  output rpc_target, file: "rpc_target.facts"
  output rpc_timeout_param, file: "rpc_timeout_param.facts"
  output rpc_arity, file: "rpc_arity.facts"
  output rpc_callee, file: "rpc_callee.facts"
  output rpc_mfa_param, file: "rpc_mfa_param.facts"
  output global_register, file: "global_register.facts"
  output global_operation, file: "global_operation.facts"
  output node_operation, file: "node_operation.facts"
  output distributed_store_operation, file: "distributed_store_operation.facts"
  output call_imprecision, file: "call_imprecision.facts"

  # What each call hands its callee, by caller and callee.
  include Argus.Rules.Clientlib.CallArguments

  output call_arg, file: "call_arg.facts"
  output call_arg_forward, file: "call_arg_forward.facts"
  output call_arg_field, file: "call_arg_field.facts"
  output call_arg_element, file: "call_arg_element.facts"
  output call_arg_tuple, file: "call_arg_tuple.facts"
  output mfa_arg, file: "mfa_arg.facts"
  output infinity_arg, file: "infinity_arg.facts"

  # What each call does, by the effect model.
  include Argus.Rules.Clientlib.EffectCalls

  output impure_call, file: "impure_call.facts"
  output protocol_dispatch, file: "protocol_dispatch.facts"
  output unknown_call, file: "unknown_call.facts"
  output dispatch_call, file: "dispatch_call.facts"

  # The calls that act on a process.
  include Argus.Rules.Clientlib.ProcessCalls

  output trap_exit, file: "trap_exit.facts"
  output untrap_exit, file: "untrap_exit.facts"
  output trap_flag_unread, file: "trap_flag_unread.facts"
  output exit_call, file: "exit_call.facts"
  output exit_reason, file: "exit_reason.facts"
  output process_link, file: "process_link.facts"
  output started_as, file: "started_as.facts"
  output monitor_call, file: "monitor_call.facts"
  output monitor_type, file: "monitor_type.facts"

  include Argus.Rules.Clientlib.SocketCalls

  output socket_active, file: "socket_active.facts"
  output socket_options_arg, file: "socket_options_arg.facts"
  output socket_wait, file: "socket_wait.facts"
end
