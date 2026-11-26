defmodule Argus.Rules.Clientlib.Specs do
  @moduledoc """
  Return shapes claimed by specs. Prefer analyzed modules' own specs over installed
  code-path copies; use code-path specs for external functions. These unverified claims
  may suppress or confirm findings, never create them alone. No row means unknown, not
  unable to fail. Requires `Argus.Rules.Clientlib.Imports`.
  """

  use Herbrand.Rules

  relation callee_returns(func: func_id, shape: spec_shape)

  rule callee_returns(f, shape), do: spec_return(f, shape, "analyzed")

  rule callee_returns(f, shape) do
    spec_return(f, shape, "installed")
    not function_def(func: f)
  end
end
