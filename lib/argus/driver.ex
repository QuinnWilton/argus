defmodule Argus.Driver do
  @moduledoc """
  The run every frontend makes over a project: its beams set as the
  graph's program, the environment set, the analyses demanded, the
  graph kept for the next run (`Argus.Graph`).

  One session lives for the duration of a run (`Roux.Session`), opened
  from the project's manifest (`compile.argus` in its state directory)
  and committed back to it only when the run changed something: a warm
  run with nothing moved validates the graph and writes nothing (and
  under `ARGUS_NO_CACHE` there is no manifest and nothing is kept). What a
  run computes lives in the blob store the manifest names by digest
  (`Argus.Store.default/0`), shared by every project and worktree on the
  machine, unless the project's configuration names one of its own
  (`store:`, `Argus.Config`). A run removes nothing from it: `mix
  argus.gc` and `argus gc` collect it (`Argus.Store`).

  The beams are synced with `Roux.Sources`: a beam whose size and
  modification time match the last run's is not read, unless it was
  written within the last two seconds (a fast edit-compile-edit can
  rewrite one in the same second with the same size); anything else is
  read and hashed without the chunks extraction never reads, so a beam
  Elixir rewrote only to refresh its type checker table moves nothing.
  The modules the `ignore` patterns keep out of analysis are synced too:
  never analyzed, but their specs are read by their callers'
  extraction, which depends on their beams.

  Without the engines (none can be built, fetched or run here:
  `Argus.FlowLog.availability/0`) nothing is solved: no analysis is
  demanded, and the result says so, with why
  (`{:engine_unavailable, reason}`). What failed is never kept — a
  solve that failed, a module extraction lost to a timeout, and every
  query that read one (`transient:`, `Roux.Query`) — so the next run
  tries it again.
  """

  alias Argus.Driver.Result
  alias Argus.Graph
  alias Argus.Run.Core
  alias Roux.Input

  @program :project

  @typedoc """
  The project a run analyzes, every path absolute:

    * `root` — where it is (the `project_root` input: where a beam
      compiled elsewhere finds its source, and what a configured
      `store:` is taken from);
    * `state_dir` — where its state lives (the manifest's directory);
    * `apps` — the program: each application of the project's own and
      the directory its beams are in. Their modules are analyzed;
    * `deps` — its dependencies, the same way: analyzed with
      `include_deps`, and otherwise read only for the specs of the
      functions the program calls;
    * `siblings` — the dependencies that are applications of the
      project's own, which its build analyzes apart (a Mix umbrella's
      other children): analyzed with the program, their modules are
      the program's code, not a fetched dependency's;
    * `generated` — patterns of the modules the build tool writes
      itself, which are watched and never analyzed.

  A frontend's project adapter builds it; a Mix project's is
  `mix_project/0`, and argus's own adapters answer a struct with these
  fields. `manifest_file/1` and `state_files/1` read `state_dir` alone.
  """
  @type project :: %{
          required(:root) => Path.t(),
          required(:state_dir) => Path.t(),
          required(:apps) => [{atom(), Path.t()}],
          required(:deps) => [{atom(), Path.t()}],
          required(:siblings) => [atom()],
          required(:generated) => [Regex.t()],
          optional(atom()) => term()
        }

  @doc """
  The current Mix project (`Argus.Project.Mix.current/0`): its directory,
  its ebins, and its manifest path for state.
  """
  @spec mix_project() :: project()
  def mix_project, do: Argus.Project.Mix.current()

  @doc """
  The manifest the graph is kept in between runs, in the project's state
  directory: shared by `mix compile.argus` and `mix argus`, one
  incremental state whichever entry point drives it.
  """
  @spec manifest_file(project()) :: String.t()
  def manifest_file(project \\ mix_project()), do: Path.join(project.state_dir, "compile.argus")

  @doc "The files a run keeps in the project's state directory: the manifest."
  @spec state_files(project()) :: [String.t()]
  def state_files(project \\ mix_project()), do: [manifest_file(project)]

  @doc """
  Runs the configured analyses against the project's compiled beams.

  ## Options

    * `:project` — the project (`t:project/0`, whose program's and
      dependencies' ebins the scan reads), default the current Mix
      project;
    * `:manifest` — the manifest to keep the graph in, default
      `manifest_file/1`;
    * `:store` — the blob store, default the configuration's (`store:`,
      a directory taken from the project's root), else
      `Argus.Store.default/0`;
    * `:force` — start cold, ignoring the manifest (it is written
      afresh).

  Under `ARGUS_NO_CACHE` (`Argus.Store.keep?/0`) the defaults keep
  nothing: no manifest, and a temporary store that goes with the run,
  whatever the configuration's `store:` says. A `:manifest` or a
  `:store` given here is still the one used.
  """
  @spec run(Argus.Config.t(), keyword()) :: Result.t()
  def run(%Argus.Config{} = config, opts) do
    project = Keyword.get_lazy(opts, :project, &mix_project/0)
    force? = Keyword.get(opts, :force, false)

    # Under `ARGUS_NO_CACHE` nothing outlives the run: no manifest is
    # read or written and the store is a temporary one, whatever the
    # project's configuration names. A manifest would name entries of a
    # store that is gone when the run ends.
    {default_manifest, default_store} =
      if Argus.Store.keep?(),
        do: {manifest_file(project), configured_store(config, project)},
        else: {nil, nil}

    manifest = Keyword.get(opts, :manifest, default_manifest)
    store = Keyword.get(opts, :store) || default_store
    session = Graph.open(store: store, manifest: manifest, force: force?)
    # The session ends with the run, which solves each program once.
    :ok = Argus.FlowLog.Pool.keep(session.db.supervisor, false)

    try do
      db = session.db

      %{modules: discovered, ignored: ignored, duplicates: duplicates, dependencies: fetched} =
        Argus.Project.Scan.scan(config, project)

      files =
        Map.new(Map.values(discovered) ++ Map.values(ignored), fn path ->
          path = Path.expand(path)
          {path, path}
        end)

      %{meta: meta} =
        Roux.Sources.sync(db, :beam, files, session.sources,
          hash: &Graph.hash/1,
          value: fn %{hash: hash} -> %{hash: hash} end
        )

      # A beam deleted between the scan and the sync is not part of the
      # project this run.
      keys =
        discovered
        |> Map.values()
        |> Enum.map(&Path.expand/1)
        |> Enum.filter(&Map.has_key?(meta, &1))
        |> Enum.sort()

      :ok = Input.set(db, :program, @program, keys)
      :ok = Graph.set_dependencies(db, @program, fetched)

      _moved =
        Graph.set_environment(db,
          project_root: project.root,
          # Every beam there is an input (`discovered` and `ignored`).
          own_ebins: Enum.map(project.apps, &elem(&1, 1)),
          # The specs of the modules the program calls are read from
          # the project's own ebins and the installed OTP, never from
          # the VM's code path.
          specs_source: Argus.Specs.Source.new(project)
        )

      # The run itself is `Argus.Run.Core`'s, which `Argus.run_analyses/2`
      # shares: a session without the engines demands nothing, and sets
      # no extension (clearing a kept one would only cost the next run
      # what it kept).
      {located, failures, timings, notices} =
        case Argus.FlowLog.availability() do
          :ok ->
            :ok = Graph.set_priors(db, @program, config.priors)
            entries = Argus.Analysis.Selection.entries(config.analyses, config.packaged)
            run = Core.run(db, @program, entries)

            {run.located, run.failures, run.timings,
             extraction_notices(run.extraction_errors, discovered) ++ run.notices}

          {:error, reason} ->
            {%{}, %{}, [], [{:engine_unavailable, reason}]}
        end

      changed? = force? or moved?(session)
      {_status, _session} = Roux.Session.commit(session, meta)

      %Result{
        located: located,
        failures: failures,
        notices: notices ++ Enum.map(duplicates, &{:duplicate, &1}) ++ uncollected(session.blob),
        changed?: changed?,
        timings: timings
      }
    after
      Roux.Session.close(session)
    end
  end

  defp configured_store(%Argus.Config{store: nil}, _project), do: nil
  defp configured_store(%Argus.Config{store: dir}, project), do: Path.expand(dir, project.root)

  # Whether the run moved an input or computed an entry the manifest
  # does not hold. The manifest is also rewritten for a beam whose stamp
  # alone moved (a touch, or one read again once its stamp can be
  # trusted), and for the entries it drops: nothing found moves with it.
  defp moved?(%Roux.Session{restored?: false}), do: true

  defp moved?(%Roux.Session{db: db} = session) do
    Roux.Revision.current(db.revision) != session.revision or
      Roux.Database.writes(db) != session.writes
  end

  # What extraction could not do: each module it could not read at all
  # (named as the scan found its beam: nothing in it says which module it
  # is), and each step it recorded as failing on a module.
  defp extraction_notices(errors, discovered) do
    by_path = Map.new(discovered, fn {module, path} -> {Path.expand(path), module} end)

    for error <- errors do
      module = error.module || Map.get(by_path, error.source)
      name = if error.module == nil and module != nil, do: inspect(module), else: error.source

      {:extraction_error, %{module: module, name: name, step: error.step, reason: error.reason}}
    end
  end

  # A run collects nothing: a collection can take minutes, and a compile
  # is no place to find that out. One over a store not collected for a
  # month says so once a day (`Argus.Store.remind?/2`); a temporary store
  # goes as it closes.
  defp uncollected(%Roux.Blob{temporary?: true}), do: []

  defp uncollected(%Roux.Blob{root: root}),
    do: if(Argus.Store.remind?(root), do: [{:uncollected, root}], else: [])
end
