defmodule Argus.Programs do
  @moduledoc """
  The Datalog programs argus ships, each declared as a module
  (`Herbrand.Program`) so that the `:herbrand` compiler links and checks
  it on every build: `Argus.Programs.Blocking` is the program linked
  from `Argus.Rules.Analyses.Blocking`, `Argus.Programs.Stage0` the one
  from `Argus.Rules.Stage0`.

  One is declared for each entry of `Argus.Rules.entries/0`, so a
  program added there is checked with no second list to keep. Each
  names argus's lints (`Argus.Lints`, `Argus.Lints.Closure`), which the
  same build runs.
  """

  # argus's own rules about its rules, checked with each program.
  @lints [Argus.Lints, Argus.Lints.Closure]

  for entry <- Argus.Rules.entries() do
    Module.create(
      Module.concat(__MODULE__, entry |> Module.split() |> List.last()),
      quote do
        @moduledoc false
        use Herbrand.Program, entry: unquote(entry), lints: unquote(@lints)
      end,
      Macro.Env.location(__ENV__)
    )
  end

  @doc "The program module of every program argus ships, in `Argus.Rules.entries/0`'s order."
  @spec modules() :: [module()]
  def modules do
    for entry <- Argus.Rules.entries(),
        do: Module.concat(__MODULE__, entry |> Module.split() |> List.last())
  end
end
