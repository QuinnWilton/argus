defmodule Argus.Rules.Analyses.Mailbox.Shared do
  @moduledoc """
  Helpers several mailbox families read: which callback takes a call or a cast, the
  state key a returned timer reference ends up under, linked task starts, same-process
  work that reaches a flushing demonitor, and sites decided by a callback's state.
  """

  use Herbrand.Rules

  relation returns_to_key(func: func_id, key: symbol)

  rule returns_to_key(f, key), do: timer_store(key: key, callee: f)

  rule returns_to_key(f, key) do
    returns_call(g, f)
    returns_to_key(g, key)
  end

  @doc """
  The call at `start` in `func` starts a task linked to the calling
  process (task_start_api "linked", `Argus.Rules.Clientlib.RunsElsewhere`).
  """
  relation starts_linked_task(func: func_id, start: instr_id)

  rule starts_linked_task(func, id) do
    remote_call(id: id, caller: func, mod: m, func: a)
    task_start_api(m, a, "linked")
  end

  # Same-process work excluding logging and telemetry. For unhandled_info, any reachable
  # demonitor with :flush can consume the monitor's DOWN.
  instance flush = BackwardSet

  rule flush.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule flush.seed(func), do: demonitor_call(func: func, flush: "flush")

  relation kind_callback(kind: symbol, callback: server_handler)

  facts kind_callback: [{"call", "handle_call"}, {"cast", "handle_cast"}]

  relation state_param(func: func_id, pos: number), private: true

  rule state_param(e, a - 1) do
    again_root(e, "callback")
    function_def(func: e, arity: a)
  end

  rule state_param(g, k) do
    state_param(f, j)
    call_arg_forward(caller: f, callee: g, arg_pos: k, forward_pos: j)
  end

  relation state_decided(site: instr_id)

  rule state_decided(s) do
    param_decided(s, f, k)
    state_param(f, k)
  end
end
