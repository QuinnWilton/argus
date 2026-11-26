defmodule Argus.Rules.Clientlib.Sinks do
  @moduledoc """
  Deserialization classes still considered unsafe. [:safe] prevents some new runtime
  objects but does not guarantee safe use of the decoded term; loaded-module funs may
  still be invoked. It lowers severity without clearing the finding. Only validated
  term-walking decoders clear it. Requires `Argus.Rules.Clientlib.Imports`.
  """

  use Herbrand.Rules

  relation unsafe_safety_class(safety: symbol)

  facts unsafe_safety_class: [{"unsafe"}, {"atoms_only"}, {"dynamic"}]
end
