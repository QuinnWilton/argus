defmodule Mix.Tasks.Argus.Gc do
  @shortdoc "Collects what argus keeps and will not read again"

  @moduledoc """
  Collects argus's store and its engine toolchain (`Argus.Store.collect/2`).

      mix argus.gc [--grace SECONDS] [--keep SECONDS]

  Removed, and said:

    * from the blob store: entries no manifest retains, untouched for a
      day (`--grace`), traces and kept solves unused for a week
      (`--keep`), and the programs rule modules were written as that no
      run used for a week. The store is the one this project's runs use:
      `store:` in its `argus:` configuration, else `ARGUS_CACHE_DIR`,
      else the user's;
    * from the toolchain directory (`ARGUS_FLOWLOG_DIR`): the toolchains
      no run has used for a month, whichever version of argus or of
      Rust built them (a toolchain another checkout runs on stays), the
      rule trees of other versions, the prebuilt bundles of other
      releases a month old, and under each toolchain the plans of
      programs no run solved for a week and the logs as old;
    * from the scratch directory (`scratch` under `ARGUS_HOME`) and the
      store: the scratch directories of argus runs that were killed.

  Each line says how many went and the directory they were in. Nothing
  outside those directories is ever removed.

  No run of argus collects (`mix argus`, the `:argus` compiler): a
  collection of a large store can take minutes (it reads every entry's
  name), and this is where it happens. One holds
  the store's lock, so a second over the same store stops and says so,
  and stamps the store as it ends. A run over a store not collected for
  a month says so.

  The project is not compiled, and its configuration is read for its
  `store:` alone.
  """

  use Mix.Task

  @impl Mix.Task
  def run(args) do
    {opts, rest, invalid} = OptionParser.parse(args, strict: [grace: :integer, keep: :integer])

    unless rest == [] and invalid == [] and Enum.all?(opts, fn {_key, value} -> value >= 0 end) do
      Mix.raise("usage: mix argus.gc [--grace SECONDS] [--keep SECONDS]")
    end

    Mix.Task.run("loadpaths")
    {raw, _origin} = Argus.Config.Source.mix()
    project = Argus.Driver.mix_project()

    roots = [
      store: Argus.CLI.store_of(raw, project.root) || Argus.Store.root(),
      flowlog: Argus.FlowLog.Toolchain.root(),
      scratch: Argus.Store.scratch_root()
    ]

    case Argus.CLI.collect(roots, opts) do
      0 -> :ok
      _status -> Mix.raise("argus: nothing was collected")
    end
  end
end
