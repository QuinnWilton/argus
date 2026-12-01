defmodule Argus.Test.Scenarios.Class do
  @moduledoc """
  What a module that holds the scenario classes of one analysis answers
  (`Argus.Test.Scenarios`, which lists the modules and asks each for its
  classes).

  A class is a flaw that is planted. Its module says which knobs choose
  among the spellings of the flaw, what the planted module must be
  reported as, and writes the module, planted and repaired. Nothing else
  is said of a class anywhere: the properties (planted, repaired, noise,
  once, quiet) are held of every class alike.
  """

  alias Argus.Test.Scenarios

  @doc "The flaws the module plants."
  @callback classes() :: [atom()]

  @doc """
  A class's shape knobs and the values each takes, the plainest first. A
  knob whose values are an API table's forms names the function of
  `Argus.Test.Scenarios` that lists them.
  """
  @callback shapes(class :: atom()) :: keyword([term()] | atom())

  @doc "What the planted module of a scenario must be reported as."
  @callback expectation(Scenarios.knobs()) :: Scenarios.expectation()

  @doc """
  The body of the module a scenario describes: with the flaw
  (`planted?`), or with the repair its knobs choose. `tag` is text no
  other module of the program is written with, for the names that are
  identities across a program.
  """
  @callback body(Scenarios.knobs(), planted? :: boolean(), tag :: String.t()) :: String.t()
end
