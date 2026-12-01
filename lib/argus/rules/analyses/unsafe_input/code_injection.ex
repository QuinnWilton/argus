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
             guard_param: number,
             guard_value: symbol,
             sink: instr_id,
             sink_func: func_id
           ),
           private: true

  rule template_source_need(
         func: func,
         param: param,
         guard_param: guard_param,
         guard_value: guard_value,
         sink: sink,
         sink_func: func
       ) do
    code_template_site(id: sink, func: func)
    call_arg_param(id: sink, func: func, arg_pos: 0, param_pos: param)
    code_site_gate(id: sink, func: func, param: guard_param, value: guard_value)
  end

  @doc """
  Translate the callee's required literal at this exact invocation. Once a
  literal satisfies it, the caller's own necessary condition may take its place.
  """
  relation template_gate_at(
             id: instr_id,
             caller: func_id,
             param: number,
             value: symbol,
             outer_param: number,
             outer_value: symbol
           ),
           private: true

  relation template_gate_conflict(id: instr_id, caller: func_id, param: number, value: symbol),
    private: true

  rule template_gate_conflict(id: id, caller: caller, param: param, value: value) do
    code_site_gate(id: id, func: caller, param: param, value: required)
    code_site_gate(value: value)
    required != value
  end

  rule template_gate_at(
         id: id,
         caller: caller,
         param: -1,
         value: "",
         outer_param: outer_param,
         outer_value: outer_value
       ) do
    code_site_gate(id: id, func: caller, param: outer_param, value: outer_value)
  end

  rule template_gate_at(
         id: id,
         caller: caller,
         param: param,
         value: value,
         outer_param: outer_param,
         outer_value: outer_value
       ) do
    template_source_need(func: callee, guard_param: param, guard_value: value)
    param >= 0
    code_call(id, caller, callee)
    code_arg_identity(id: id, func: caller, pos: param, kind: "literal", value: value)
    code_site_gate(id: id, func: caller, param: outer_param, value: outer_value)
  end

  rule template_gate_at(
         id: id,
         caller: caller,
         param: param,
         value: value,
         outer_param: outer,
         outer_value: value
       ) do
    template_source_need(func: callee, guard_param: param, guard_value: value)
    param >= 0
    code_call(id, caller, callee)
    call_arg_param(id: id, func: caller, arg_pos: param, param_pos: outer)
    code_arg_identity(id: id, func: caller, pos: param, kind: "param", value: outer_text)
    outer_text = to_string(outer)
    not template_gate_conflict(id: id, caller: caller, param: outer, value: value)
  end

  rule template_gate_at(
         id: id,
         caller: caller,
         param: param,
         value: value,
         outer_param: outer_param,
         outer_value: outer_value
       ) do
    template_source_need(func: callee, guard_param: param, guard_value: value)
    param >= 0
    code_call(id, caller, callee)
    code_arg_identity(id: id, func: caller, pos: param, kind: "unknown")
    code_site_gate(id: id, func: caller, param: outer_param, value: outer_value)
  end

  rule template_source_need(
         func: caller,
         param: outer_source,
         guard_param: outer_param,
         guard_value: outer_value,
         sink: sink,
         sink_func: sink_func
       ) do
    template_source_need(
      func: callee,
      param: source,
      guard_param: param,
      guard_value: value,
      sink: sink,
      sink_func: sink_func
    )

    code_call(id, caller, callee)
    call_arg_param(id: id, func: caller, arg_pos: source, param_pos: outer_source)

    template_gate_at(
      id: id,
      caller: caller,
      param: param,
      value: value,
      outer_param: outer_param,
      outer_value: outer_value
    )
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
      guard_param: guard_param,
      guard_value: guard_value,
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

    template_gate_at(id: id, caller: caller, param: guard_param, value: guard_value)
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
