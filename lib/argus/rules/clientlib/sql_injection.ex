defmodule Argus.Rules.Clientlib.SqlInjection do
  @moduledoc """
  SQL control bytes come from a caller or retained callback state. Safety is
  specific to this construction, input, and lexical context; quoting an identifier
  cannot establish that an enclosing dollar-quoted block is safe.
  """

  use Herbrand.Rules

  relation unsafe_sql_input(id: instr_id, func: func_id, context: symbol), private: true

  rule unsafe_sql_input(id, func, context) do
    sql_input(id: id, func: func, context: context, param: param)
    not sql_input_safe(id: id, func: func, context: context, param: param)
  end

  rule unsafe_sql_input(id, func, context) do
    sql_call_input(id: id, func: func, callee: callee, context: context, param: param)
    generated_sql_api(callee)
    not sql_call_input_safe(id: id, func: func, callee: callee, context: context, param: param)
  end

  relation sql_injection(id: instr_id, func: func_id, context: symbol)
  output sql_injection

  rule sql_injection(id, func, context) do
    unsafe_sql_input(id, func, context)
    not generated_sql_delegate(id, func)
  end

  @doc """
  Ecto's generated Repo.query/query! functions implement the SQL API itself.
  An unchanged statement supplied to that API is not construction of SQL by
  the application. Require the SQL adapter's generated definition, every clause
  to be generated, and unchanged forwarding of SQL, bound values, and options.
  Forwarding facts are per caller/callee, so require exactly one matching call. A
  generated interpolation, an application definition, or a mixed definition
  does not satisfy this boundary classification.
  """
  relation generated_sql_delegate(id: instr_id, func: func_id), private: true

  rule generated_sql_delegate(id, func) do
    macro_written(func)
    macro_generated(func, "Ecto.Adapters.SQL")
    function_def(func: func, name: name, arity: 3)
    (name = "query") or (name = "query!")
    remote_call(id: id, caller: func, mod: "Ecto.Adapters.SQL", func: name, arity: 4)
    tail_call(id)
    not multiple_sql_delegate_calls(func, name)
    callee = {:mfa, "Ecto.Adapters.SQL", name, 4}
    call_arg_forward(caller: func, callee: callee, arg_pos: 1, forward_pos: 0)
    call_arg_forward(caller: func, callee: callee, arg_pos: 2, forward_pos: 1)
    call_arg_forward(caller: func, callee: callee, arg_pos: 3, forward_pos: 2)
  end

  relation multiple_sql_delegate_calls(func: func_id, name: symbol), private: true

  rule multiple_sql_delegate_calls(func, name) do
    remote_call(id: first, caller: func, mod: "Ecto.Adapters.SQL", func: name, arity: 4)
    remote_call(id: second, caller: func, mod: "Ecto.Adapters.SQL", func: name, arity: 4)
    first != second
  end

  @doc """
  The implementation and default-argument shims remain query APIs. Their
  callers are checked using their own statement bytes, not bound parameters.
  """
  relation generated_sql_api(func: func_id), private: true, inline: true
  rule generated_sql_api(func), do: generated_sql_delegate(func: func)

  rule generated_sql_delegate(id, func) do
    macro_written(func)
    macro_generated(func, "Ecto.Adapters.SQL")
    function_def(func: func, name: name, arity: arity)
    (name = "query") or (name = "query!")
    arity >= 1
    arity <= 3
    local_call(id: id, caller: func, target: callee)
    generated_sql_api(callee)
    tail_call(id)
    not multiple_local_sql_calls(func, callee)
    call_arg_forward(caller: func, callee: callee, arg_pos: 0, forward_pos: 0)
  end

  relation multiple_local_sql_calls(func: func_id, callee: func_id), private: true

  rule multiple_local_sql_calls(func, callee) do
    local_call(id: first, caller: func, target: callee)
    local_call(id: second, caller: func, target: callee)
    first != second
  end
end
