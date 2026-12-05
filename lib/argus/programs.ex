defmodule Argus.Programs do
  @moduledoc false

  # The Datalog programs argus ships, each declared as a module
  # (`Herbrand.Program`) so that the `:herbrand` compiler links and checks
  # it on every build: `Argus.Programs.Blocking` is the program linked
  # from `Argus.Rules.Analyses.Blocking`, `Argus.Programs.Stage0` the one
  # from `Argus.Rules.Stage0`.
  #
  # One is declared for each entry of `Argus.Rules.entries/0`, so a
  # program added there is checked with no second list to keep, and each
  # is checked with what `Argus.Rules.check_options/0` says, which is what
  # the tree of rules is written under too (`Argus.Rules.tree/0`). Each
  # names argus's lints (`Argus.Lints`, `Argus.Lints.Closure`), which the
  # same build runs.

  # argus's own rules about its rules, checked with each program.
  @lints [Argus.Lints, Argus.Lints.Closure]

  for entry <- Argus.Rules.entries() do
    # A program's options are read as they are written, so the list is
    # made here and written whole.
    declared = [entry: entry, lints: @lints] ++ Argus.Rules.check_options()

    Module.create(
      Module.concat(__MODULE__, entry |> Module.split() |> List.last()),
      quote do
        @moduledoc false
        use Herbrand.Program, unquote(declared)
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
