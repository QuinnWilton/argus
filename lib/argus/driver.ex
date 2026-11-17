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
  (`Argus.Graph.store/0`), shared by every project and worktree on the
  machine, unless the project's configuration names one of its own
  (`store:`, `Argus.Config`).

  The beams are synced with `Roux.Sources`: a beam whose size and
  modification time match the last run's is not read, unless it was
  written within the last two seconds (a fast edit-compile-edit can
  rewrite one in the same second with the same size); anything else is
  read and hashed without the chunks extraction never reads, so a beam
  Elixir rewrote only to refresh its type checker table moves nothing.
  The modules the `ignore` patterns keep out of analysis are synced too:
  never analyzed, but their specs are read by their callers'
  extraction, which depends on their beams.

  Without the engines (no Rust to build them: `Argus.FlowLog.available?/0`)
  nothing is solved: no analysis is demanded, and the result says so
  (`:engine_unavailable`). What failed is never kept — a
  solve that failed, a module extraction lost to a timeout, and every
  query that read one (`transient:`, `Roux.Query`) — so the next run
  tries it again.
  """

  alias Argus.Analysis.Package
  alias Argus.Driver.Result
  alias Argus.Graph
  alias Roux.Input

  @program :project

  @typedoc """
  The project a run analyzes: where it is (`root`, the `project_root`
  input: where a beam compiled elsewhere finds its source) and where its
  state lives (`state_dir`, the manifest's directory). A frontend's
  project adapter builds it; a Mix project's is `mix_project/0`.
  """
  @type project :: %{
          required(:root) => Path.t(),
          required(:state_dir) => Path.t(),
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

    * `:project` — the project (`t:project/0`: an `Argus.Project`, whose
      program's and dependencies' ebins the scan reads), default the
      current Mix project;
    * `:manifest` — the manifest to keep the graph in, default
      `manifest_file/1`;
    * `:store` — the blob store, default the configuration's (`store:`,
      a directory taken from the project's root), else
      `Argus.Graph.store/0`;
    * `:force` — start cold, ignoring the manifest (it is written
      afresh).

  Under `ARGUS_NO_CACHE` (`Argus.Dirs.keep?/0`) the defaults keep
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
      if Argus.Dirs.keep?(),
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

      solver? = Argus.FlowLog.available?()

      {located, timings, notices} =
        if solver? do
          :ok = Graph.set_priors(db, @program, config.priors)
          {entries, unwritten, loads} = packaged(db, config)
          {located, took} = Graph.located_timed(db, @program, entries)

          {Map.merge(located, unwritten), timings(config.analyses, located, took, loads),
           extraction_notices(db, discovered) ++ points_to_notices(db)}
        else
          {%{}, [], [:engine_unavailable]}
        end

      changed? = force? or moved?(session)
      {_status, _session} = Roux.Session.commit(session, meta)
      _ = collect(session.blob)

      %Result{
        located: located,
        notices: notices ++ Enum.map(duplicates, &{:duplicate, &1}),
        changed?: changed?,
        timings: timings
      }
    after
      Roux.Session.close(session)
    end
  end

  # What each analysis that reported cost the run, in the run's order:
  # the time to write its program (a package's, written before anything
  # is solved) and then to solve, build and place.
  defp timings(names, located, took, loads) do
    for name <- names, match?(%{^name => {:ok, _}}, located) do
      {:ok, findings} = Map.fetch!(located, name)
      load = Map.get(loads, name, 0)

      %{
        analysis: name,
        duration_ms: div(load + Map.fetch!(took, name), 1000),
        load_ms: div(load, 1000),
        finding_count: length(findings)
      }
    end
  end

  defp configured_store(%Argus.Config{store: nil}, _project), do: nil
  defp configured_store(%Argus.Config{store: dir}, project), do: Path.expand(dir, project.root)

  # The run's analyses as the graph is asked for them: argus's own by
  # name, and each of a package's own (`config.packaged`,
  # `Argus.Analysis.Package`) by its name and its key, its program
  # written and the session extended with its extractors and its
  # module. One whose program cannot be written degrades with the
  # reason, as one whose solve fails does, and the others still report.
  # Beside them, the microseconds each program took to write.
  #
  # A kept session may hold the extension of a run before, which a
  # configuration that names no package's analysis any more clears.
  defp packaged(db, config) do
    named = for name <- config.analyses, spec = config.packaged[name], do: {name, spec}
    loaded = Package.load_each(Enum.map(named, &elem(&1, 1)), store: db.blob)

    {packages, unwritten} =
      for {{name, _spec}, loaded} <- Enum.zip(named, loaded), reduce: {[], %{}} do
        {packages, unwritten} ->
          case loaded do
            {:ok, package} -> {[package | packages], unwritten}
            {:error, reason} -> {packages, Map.put(unwritten, name, {:error, reason})}
          end
      end

    packages = Enum.reverse(packages)

    if packages != [] or Graph.Extension.get(db) != nil do
      Graph.extend(db,
        producers: packages |> Enum.flat_map(& &1.extractors) |> Enum.uniq(),
        analyses: Enum.map(packages, & &1.module)
      )
    end

    keys = Map.new(packages, &{&1.name, Package.key(&1)})

    entries =
      for name <- config.analyses, not is_map_key(unwritten, name) do
        case keys do
          %{^name => key} -> {name, key}
          _ -> name
        end
      end

    {entries, unwritten, Map.new(packages, &{&1.name, &1.load_us})}
  end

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
  defp extraction_notices(db, discovered) do
    by_path = Map.new(discovered, fn {module, path} -> {Path.expand(path), module} end)

    for error <- Graph.Findings.extraction_errors(db, @program) do
      module = error.module || Map.get(by_path, error.source)
      name = if error.module == nil and module != nil, do: inspect(module), else: error.source

      {:extraction_error, %{module: module, name: name, step: error.step, reason: error.reason}}
    end
  end

  # The points-to stage ran selective or field-insensitive, when an
  # analysis read it: the hub objects its field-insensitive pass
  # resolved. The values stage ran knowing no value.
  defp points_to_notices(db) do
    values =
      case Roux.Memo.get(db, {:stage, {@program, :values}}) do
        {:ok, %Roux.Memo.Entry{value: {:ok, %{mode: :unknown}}}} -> [:values_unknown]
        _ -> []
      end

    values ++ points_to_mode_notices(db)
  end

  defp points_to_mode_notices(db) do
    case Roux.Memo.get(db, {:stage, {@program, :points_to}}) do
      {:ok, %Roux.Memo.Entry{value: {:ok, %{mode: {:selective, hubs}}}}} ->
        [{:points_to_selective, hubs}]

      {:ok, %Roux.Memo.Entry{value: {:ok, %{mode: {:field_insensitive, objects}}}}} ->
        [{:points_to_field_insensitive, objects}]

      _ ->
        []
    end
  end

  # The store, collected when a day has passed since its last collection
  # and no other run is collecting it (`Roux.Blob.maybe_gc/2`): what no
  # manifest retains, untouched for a day, and traces and kept solves
  # unused for a week. Every frontend runs here, so a store in use is
  # collected by the runs that use it; a temporary one goes as it
  # closes.
  defp collect(%Roux.Blob{temporary?: true}), do: :skipped
  defp collect(%Roux.Blob{} = store), do: Roux.Blob.maybe_gc(store)
end
