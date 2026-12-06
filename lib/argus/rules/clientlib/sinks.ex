defmodule Argus.Rules.Clientlib.Sinks do
  @moduledoc """
  Deserialization classes still considered unsafe. [:safe] prevents some new runtime
  objects but does not guarantee safe use of the decoded term; loaded-module funs may
  still be invoked. It lowers severity without clearing the finding. Only validated
  term-walking decoders clear it. Requires `Argus.Rules.Clientlib.Imports`.
  """

  use Herbrand.Rules

  # How safe a decode's options leave it: `unsafe` with none, `atoms_only`
  # with `[:safe]`, which keeps new atoms out and nothing else, `dynamic`
  # where the options are not a literal. No fact holds one (the staged
  # `unsafe_deserialization` also says `validated`), so it is declared here.
  type decode_safety :: one_of("unsafe", "atoms_only", "dynamic")

  relation unsafe_safety_class(safety: decode_safety)

  facts unsafe_safety_class: [{"unsafe"}, {"atoms_only"}, {"dynamic"}]
end
