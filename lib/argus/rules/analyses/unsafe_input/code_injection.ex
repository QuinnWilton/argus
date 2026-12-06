defmodule Argus.Rules.Analyses.UnsafeInput.CodeInjection do
  @moduledoc """
  Template source is code; assigns and bindings are data. Runtime callback origins
  are independent of attacker-input taint and therefore keep a warning severity.
  A necessary literal gate travels backwards with the source demand. Literal
  callers contradicting it cannot reach that evaluation. Unknown arguments do
  not prove a contradiction. Keeping one gate at a time can add false positives,
  but cannot establish an exclusion that does not hold.
  """

  use Herbrand.Rules

  relation template_source_need(
             func: func_id,
             param: number,
             gate: site_gate,
             sink: instr_id,
             sink_func: func_id
           ),
           private: true

  rule template_source_need(func: func, param: param, gate: gate, sink: sink, sink_func: func) do
    code_template_site(id: sink, func: func)
    call_arg_param(id: sink, func: func, arg_pos: 0, param_pos: param)
    code_site_gate(id: sink, func: func, gate: gate)
  end

  @doc """
  Translate the callee's required literal at this exact invocation. Once a
  literal satisfies it, the caller's own necessary condition (`outer`) may take
  its place.
  """
  relation template_gate_at(id: instr_id, caller: func_id, gate: site_gate, outer: site_gate),
    private: true

  @doc """
  The site's own gate names a literal other than `value`, which some gate of the
  program names: a parameter handed on from under it cannot be `value`.
  """
  relation template_gate_conflict(id: instr_id, caller: func_id, param: number, value: symbol),
    private: true

  rule template_gate_conflict(id: id, caller: caller, param: param, value: value) do
    code_site_gate(id: id, func: caller, gate: {:when_equal, param, required})
    code_site_gate(gate: {:when_equal, _, value})
    required != value
  end

  rule template_gate_at(id: id, caller: caller, gate: {:ungated}, outer: outer) do
    code_site_gate(id: id, func: caller, gate: outer)
  end

  rule template_gate_at(id: id, caller: caller, gate: gate, outer: outer) do
    template_source_need(func: callee, gate: gate)
    gate = {:when_equal, param, value}
    code_call(id, caller, callee)
    code_arg_identity(id: id, func: caller, pos: param, value: {:literal, value})
    code_site_gate(id: id, func: caller, gate: outer)
  end

  rule template_gate_at(id: id, caller: caller, gate: gate, outer: {:when_equal, outer, value}) do
    template_source_need(func: callee, gate: gate)
    gate = {:when_equal, param, value}
    code_call(id, caller, callee)
    call_arg_param(id: id, func: caller, arg_pos: param, param_pos: outer)
    code_arg_identity(id: id, func: caller, pos: param, value: {:param, outer})
    not template_gate_conflict(id: id, caller: caller, param: outer, value: value)
  end

  rule template_gate_at(id: id, caller: caller, gate: gate, outer: outer) do
    template_source_need(func: callee, gate: gate)
    gate = {:when_equal, param, _}
    code_call(id, caller, callee)
    code_arg_identity(id: id, func: caller, pos: param, value: {:derived})
    code_site_gate(id: id, func: caller, gate: outer)
  end

  rule template_source_need(
         func: caller,
         param: outer_source,
         gate: outer,
         sink: sink,
         sink_func: sink_func
       ) do
    template_source_need(
      func: callee,
      param: source,
      gate: gate,
      sink: sink,
      sink_func: sink_func
    )

    code_call(id, caller, callee)
    call_arg_param(id: id, func: caller, arg_pos: source, param_pos: outer_source)
    template_gate_at(id: id, caller: caller, gate: gate, outer: outer)
  end

  relation runtime_template_path(
             source: instr_id,
             source_func: func_id,
             sink: instr_id,
             sink_func: func_id
           ),
           private: true

  rule runtime_template_path(
         source: source,
         source_func: source_func,
         sink: sink,
         sink_func: func
       ) do
    code_template_site(id: sink, func: func)
    call_arg_runtime(id: sink, func: func, pos: 0, source: source, source_func: source_func)
  end

  rule runtime_template_path(
         source: source,
         source_func: source_func,
         sink: sink,
         sink_func: sink_func
       ) do
    template_source_need(
      func: callee,
      param: source_param,
      gate: gate,
      sink: sink,
      sink_func: sink_func
    )

    code_call(id, caller, callee)

    call_arg_runtime(
      id: id,
      func: caller,
      pos: source_param,
      source: source,
      source_func: source_func
    )

    template_gate_at(id: id, caller: caller, gate: gate)
  end

  relation runtime_template_evaluation(
             source: instr_id,
             source_func: func_id,
             sink: instr_id,
             sink_func: func_id,
             api: func_id
           )

  output runtime_template_evaluation

  rule runtime_template_evaluation(
         source: source,
         source_func: source_func,
         sink: sink,
         sink_func: sink_func,
         api: api
       ) do
    runtime_template_path(
      source: source,
      source_func: source_func,
      sink: sink,
      sink_func: sink_func
    )

    code_template_site(sink, sink_func, api)
    called_from_api(source_func)
  end
end
