defmodule Argus.Rules.Staged.Values do
  @moduledoc """
  The relations the values stage publishes (`Argus.Rules.Values`, or
  `Argus.Rules.ValuesUnknown` past its budget), each declared once: for
  the stage, whose rules derive them, and for the analyses, which read
  them as facts (`Argus.Rules.Staged.Stage0` says how one declaration
  serves both).

  Positions are spelled as term-flow spells a parameter variable ("0").
  """

  use Herbrand.Rules

  @doc """
  Literal `value` may be what parameter `pos` of the program's function
  `func` holds, from some caller, through any chain of callers passing it
  on unchanged.
  """
  relation param_value(func: func_id, pos: symbol, value: symbol), shared: true

  @doc """
  Every value parameter `pos` of `func` may hold is a param_value: every
  caller is seen, and each hands a literal or a parameter whose own set
  is complete. A parameter with no row may hold a value no literal names.
  """
  relation param_complete(func: func_id, pos: symbol), shared: true

  @doc """
  `caller` hands the program's function `callee` the literal `value` at
  `pos`: its own literal, or one the parameter it passes on, or a result
  it hands on, may hold. Not by call site: a site is renumbered by any
  edit of its function, and the rows would change with it.
  """
  relation arg_value(caller: func_id, callee: func_id, pos: symbol, value: symbol), shared: true

  @doc "Every value `caller` hands `callee` at `pos` is an arg_value."
  relation arg_complete(caller: func_id, callee: func_id, pos: symbol), shared: true

  @doc """
  Literal `value` reaches parameter `pos` of `func` from the call at
  `site` in `caller`, which hands it on from no parameter of its own:
  spelled there, or what a callee it calls there returns of its own (a
  result holding it). This is the caller a rule credits the value to.
  Followed through every call passing its parameter on unchanged, or
  through a callee handing it back, in the caller's own process: a start
  or a spawn runs its entry where no caller waits on it.
  """
  relation param_origin(
             func: func_id,
             pos: symbol,
             caller: func_id,
             site: instr_id,
             value: symbol
           ),
           shared: true

  @doc """
  Which values program wrote the relations: "full", or "unknown" when
  the full one outgrew its budget and none of the relations above has a
  row.
  """
  relation values_mode(mode: symbol), shared: true
end
