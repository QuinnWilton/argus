defmodule Argus.Rules.Clientlib.Passes do
  @moduledoc """
  Functions that return a parameter as they were handed it, for the two
  stages that resolve a call's result from the caller's own argument: the
  points-to stage and the values stage.

  The relation and its rules are here. The stages differ in what counts
  as handing a parameter on (the values stage also follows the entries a
  start, spawn or closure runs, and only into the program's own
  functions), so each says that in a rule for `handed_parameter`, an
  inline relation: the step through a callee reads the stage's own
  relation directly.
  """

  use Herbrand.Rules

  @doc """
  `func` may return its parameter `pos` as it was handed: directly, or as
  a callee's result that hands back what `func` handed it there.
  """
  relation passes(func: func_id, pos: symbol)

  rule passes(g, k), do: return_var(g, {:param, k})

  @doc """
  The call at `site` in `caller` hands `callee`, at `pos`, the caller's
  own parameter `param`. Each stage gives it a rule.
  """
  relation handed_parameter(
             site: instr_id,
             caller: func_id,
             callee: func_id,
             pos: symbol,
             param: symbol
           ),
           inline: true

  rule passes(g, k) do
    return_var(g, {:result, c})
    call_result_var(c, g, h)
    passes(h, i)
    handed_parameter(site: c, caller: g, callee: h, pos: i, param: k)
  end
end
