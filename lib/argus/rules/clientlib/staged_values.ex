defmodule Argus.Rules.Clientlib.StagedValues do
  @moduledoc """
  The values stage's outputs (values.dl), derived once and read as facts.
  Included by imports.dl; FlowLog prunes them from a program that reads
  none, and only an analysis that reads one waits on the stage.

  Positions are spelled as term-flow spells a parameter variable ("0").
  """

  use Herbrand.Rules

  @doc """
  Literal `value` may be what parameter `pos` of the program's function
  `func` holds, from some caller, through any chain of callers passing it
  on unchanged.
  """
  relation param_value(func: func_id, pos: symbol, value: symbol), mode: :mutable
  input param_value

  @doc """
  Every value parameter `pos` of `func` may hold is a param_value: every
  caller is seen, and each hands a literal or a parameter whose own set
  is complete. A parameter with no row may hold a value no literal names.
  """
  relation param_complete(func: func_id, pos: symbol), mode: :mutable
  input param_complete

  @doc """
  `caller` hands the program's function `callee` the literal `value` at
  `pos`: its own literal, or one the parameter it passes on, or a result
  it hands on, may hold.
  """
  relation arg_value(caller: func_id, callee: func_id, pos: symbol, value: symbol), mode: :mutable
  input arg_value

  @doc "Every value `caller` hands `callee` at `pos` is an arg_value."
  relation arg_complete(caller: func_id, callee: func_id, pos: symbol), mode: :mutable
  input arg_complete

  @doc """
  Literal `value` reaches parameter `pos` of `func` from the call at
  `site` in `caller`, which spells it (or hands on a result holding it),
  through any chain of calls passing it on unchanged: the caller a rule
  credits the value to.
  """
  relation param_origin(
             func: func_id,
             pos: symbol,
             caller: func_id,
             site: instr_id,
             value: symbol
           ),
           mode: :mutable

  input param_origin

  @doc """
  Which values program wrote the relations: "full", or "unknown" when
  the full one outgrew its budget and none of the relations above has a
  row.
  """
  relation values_mode(mode: symbol), mode: :mutable
  input values_mode
end
