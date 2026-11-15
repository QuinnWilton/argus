# Modules under `Mix.` are tooling by their name, and a finding in one
# steps down a level, unless the product calls into them. Distilled from
# Anubis, whose `Mix.Interactive.*` modules are the shell its product's
# command line runs. (None is a `Mix.Tasks.` module, so `mix help` lists
# nothing here.)

defmodule Mix.ArgusFixtures.Kinds.Shell do
  @moduledoc "Under `Mix.`, and called by the product: the product's code."
  def run(command), do: Mix.ArgusFixtures.Kinds.Exec.run(command)
end

defmodule Mix.ArgusFixtures.Kinds.Exec do
  @moduledoc """
  Reported at its full severity: under `Mix.`, and reached from the
  product through `Shell`, another module under `Mix.`.
  """
  def run(command), do: :os.cmd(String.to_charlist(command))
end

defmodule Mix.ArgusFixtures.Kinds.Setup do
  @moduledoc "Under `Mix.`, and called by nothing of the product."
  def run(command), do: Mix.ArgusFixtures.Kinds.SetupExec.run(command)
end

defmodule Mix.ArgusFixtures.Kinds.SetupExec do
  @moduledoc "Reported a level lower: the same call, which only tooling reaches."
  def run(command), do: :os.cmd(String.to_charlist(command))
end

defmodule Argus.Test.Fixtures.Kinds.ToolingReach do
  @moduledoc "The product: its command line runs the shell."

  def main(command), do: Mix.ArgusFixtures.Kinds.Shell.run(command)

  @doc "The fixture's modules."
  @spec modules() :: [module()]
  def modules do
    [
      __MODULE__,
      Mix.ArgusFixtures.Kinds.Shell,
      Mix.ArgusFixtures.Kinds.Exec,
      Mix.ArgusFixtures.Kinds.Setup,
      Mix.ArgusFixtures.Kinds.SetupExec
    ]
  end
end
