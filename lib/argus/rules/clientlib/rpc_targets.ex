defmodule Argus.Rules.Clientlib.RpcTargets do
  @moduledoc """
  RPC targets by site. Resolve literal module, function, and argument-list length
  through rpc_callee. For wrappers, propagate consecutive MFA parameters and join
  caller mfa_arg values, including captured closure arguments. Invalid names or arities
  fail remotely with undef. Requires `Argus.Rules.Clientlib.Imports`.
  """

  use Herbrand.Rules

  @doc """
  Parameters pos, pos + 1 and pos + 2 supply the RPC's module, function and argument
  list. The wrapper either calls the RPC directly or forwards them at the same
  positions to another wrapper.
  """
  relation forwards_to_rpc(wrapper: func_id, pos: number, rpc: instr_id), private: true

  rule forwards_to_rpc(wrapper, pos, rpc), do: rpc_mfa_param(rpc, wrapper, pos)

  rule forwards_to_rpc(wrapper, pos, rpc) do
    forwards_to_rpc(inner, inner_pos, rpc)
    call_arg_forward(caller: wrapper, callee: inner, arg_pos: inner_pos, forward_pos: pos)
    call_arg_forward(caller: wrapper, callee: inner, arg_pos: inner_at, forward_pos: at)
    inner_at = inner_pos + 1
    at = pos + 1
    call_arg_forward(caller: wrapper, callee: inner, arg_pos: inner_next, forward_pos: next)
    inner_next = inner_pos + 2
    next = pos + 2
  end

  @doc """
  Resolve literal RPC module/function targets at the RPC or a forwarding wrapper call.
  `anchor` identifies that local call.
  """
  relation rpc_runs(
             rpc: instr_id,
             callee: func_id,
             module: module_name,
             func: func_id,
             anchor: instr_id
           )

  rule rpc_runs(rpc: rpc, callee: callee, module: module, func: func, anchor: rpc) do
    rpc_callee(id: rpc, func: func, mod: module, callee: callee)
  end

  rule rpc_runs(rpc: rpc, callee: callee, module: module, func: func, anchor: anchor) do
    mfa_arg(id: anchor, caller: func, callee: wrapper, pos: pos, mod: module, target: callee)
    forwards_to_rpc(wrapper, pos, rpc)
  end
end
