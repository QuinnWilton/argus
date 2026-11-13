defmodule Argus.Rules.Clientlib.Passes do
  @moduledoc """
  Functions that return a parameter as they were handed it, for the two
  stages that resolve a call's result from the caller's own argument: the
  points-to stage and the values stage.

  The relation and its base case are here. The stages differ in what
  counts as handing a parameter on (the values stage also follows the
  entries a start, spawn or closure runs, and only into the program's own
  functions), so each writes the step through a callee itself.
  """

  use Herbrand.Rules

  @doc """
  `func` may return its parameter `pos` as it was handed: directly, or as
  a callee's result that hands back what `func` handed it there.
  """
  relation passes(func: func_id, pos: symbol)

  rule passes(g, k), do: return_var(g, "param", k)
end
