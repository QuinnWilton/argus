defmodule Herbrand.Test.ForeignRules do
  @moduledoc """
  A rule module of another application, as a project that includes it
  sees it: it is on the code path and not among the project's own
  compiled modules. A program that includes it reads `known` and leaves
  `spare` unread (`Mix.Tasks.Compile.HerbrandTest`).
  """

  use Herbrand.Rules

  input seen(x: symbol)
  relation known(x: symbol)
  relation spare(x: symbol)

  rule known(x), do: seen(x)
  rule spare(x), do: seen(x)
end
