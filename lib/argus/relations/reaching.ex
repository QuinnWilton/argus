defmodule Argus.Relations.Reaching do
  @moduledoc """
  What the reaching-definitions kernel (`Argus.Kernels.Reaching`) writes
  of a function: for every register an instruction reads, the
  instructions whose write may be the value read, and the parameters
  that may be.
  """

  use Herbrand.Rules, library: true

  include Argus.Rules.Types

  @doc """
  The write of `def` may be what `use` reads from the register `kind`
  `n` (`x` 0, `y` 3, `fr` 1).
  """
  relation reaches(use: instr_id, kind: symbol, n: number, def: instr_id), mode: :mutable
  input reaches

  @doc "Parameter `param`, as the caller passed it, may be what `use` reads from `x` register `n`."
  relation reaches_param(use: instr_id, n: number, param: number), mode: :mutable
  input reaches_param
end
