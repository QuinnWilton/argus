defmodule Argus.Rules.Clientlib.CallReachableRules do
  @moduledoc """
  Transitive call-reachability rules. Declare `call_reachable(from: symbol, to:
  symbol)` first; requires `call_edge`.
  """

  use Herbrand.Rules

  rule call_reachable(a, b), do: call_edge(a, b)

  rule call_reachable(a, c) do
    call_reachable(a, b)
    call_edge(b, c)
  end
end
