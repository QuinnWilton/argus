defmodule Argus.Run do
  @moduledoc """
  `Argus.run_analyses/2`, `Argus.analyze/3` and `Argus.Analysis.extract_facts/3`
  over the query graph (`Argus.Graph`).

  Each call opens a session of its own over the blob store
  (`Argus.Graph.store/0`, or `store:`), sets the modules as one program
  (`:batch`), demands what it answers and closes it: without a
  `manifest:` nothing is kept but the store, which is what the next
  call finds again — each module's facts by its content and the code
  extracting it, each solve by the digests of what it reads. Under
  `ARGUS_NO_CACHE` the store is a temporary one, removed when the call
  returns.

  `locate/3` places findings a caller built itself, from the rows of
  `analyze/3` (`Argus.Findings.build/3`): the same modules over the
  same store are extracted by no one, and only their line tables are
  read.

  Each finding and related frame says where it is (`file`, `line`,
  `end_line`: `Argus.Located`), refined by its source as every
  frontend's report is (`Argus.Located.refine/1`): the line a fragment
  names, the end of an open span, and the keyword in place of `{guard}`
  in the prose.

  ## Options

  Besides `:analyses`, `:timeout`, `:workers`, `:concurrency`,
  `:priors` and `:priors_opts` (`Argus.Findings.run/2`):

    * `:store` — the blob store: a `Roux.Blob`, or the root of one.
      Everything the call keeps is under it ("What a run writes, and
      where", below).
    * `:dependencies` — the modules among the program's that are a
      fetched dependency's, not the program's own code
      (`dependency_module`, `Argus.Schema.Project`): what `mix argus`
      says with `include_deps`. None by default.
    * `:manifest` — where the graph is kept between calls: the call
      restores it, and keeps it there after (`Roux.Session`). A beam
      whose file has not moved is not read again, and only what an edit
      reached runs. Without one (the default) nothing is kept but the
      store.
    * `:extractors`, `:inputs` — for a rule module, the extractors of
      its package's own and rows for inputs of its own
      (`Argus.Analysis`, "With an extractor and options of its own").
      `analyze/3` takes both and `extract_facts/3` the first.
      `run_analyses/2` takes neither: an analysis of a package's own
      named there brings its extractors and its inputs itself
      (`Argus.Analysis.Package`).
    * `:stamps` — the code directories' stamps
      (`Argus.Graph.set_environment/2`): read when the call keeps a
      manifest, unless given (`Argus.Graph.Environment.stamps/1`, read
      once for many calls in one VM).
    * `:inline_helpers` — false to run over the modules as compiled.
      By default the analyses read a straight-line private helper
      where it is called (`Argus.Pipeline.Forwarders`), and a finding
      at one stands at its caller. A program held row for row to one
      written for the compiled modules (a port compared with its
      original) asks for those: every function of the file is then a
      function, and `inlined` is empty. `locate/3` is given what the
      call that made its findings was given.

  ## What a run writes, and where

  | What | Where | Moved by |
  |---|---|---|
  | each module's facts, each solve's outputs, the traces that find them again, and a rule module's program as it is written for the engine (`dl/rules/`) | the blob store | `store:` on a call, `store:` in a project's `argus:`, else `ARGUS_CACHE_DIR`; default `~/.cache/argus/store` (`$XDG_CACHE_HOME/argus/store`) |
  | the graph between calls | the manifest | `manifest:`; a project's is in its build directory |
  | the engine toolchain: the tool, argus's own programs' compiled engines, and for each program solved a directory under `engines/` named by the digest of its text (its plan for the generic engine, and its compiled engine once built) and a run log under `logs/` | the toolchain directory (`Argus.FlowLog.Toolchain`) | `ARGUS_FLOWLOG_DIR`; default `~/.cache/argus/flowlog` |
  | a solve's scratch files, removed when it returns | the system's temporary directory, or the store's `scratch/` | `TMPDIR` |

  So a call with `store:` (or a VM with `ARGUS_CACHE_DIR`) keeps what
  it extracts, solves and writes in that store and reads no other,
  which is how a package's tests and a CI run keep to themselves; under
  `ARGUS_NO_CACHE` the store is a temporary one. The toolchain
  directory is deliberately not the store's: it is a build cache, and
  building it again for each store would take minutes. What it holds of
  a program is keyed by the program's text and says nothing of the
  modules analyzed; a run that must leave nothing of its programs there
  either sets `ARGUS_FLOWLOG_DIR`, and builds (or fetches) the
  toolchain once for that directory.

  `Argus.Analysis.run_rules/3` solves over a facts directory and opens
  no store, but a rule module's program is still written under one: its
  `store:`, else the default, and under `ARGUS_NO_CACHE` a temporary
  one that goes with the call.

  The batch pipeline's options went with it in 0.20, and Souffle's with
  it in 0.22: each raises, naming what replaces it (`check_options!/1`).
  """

  alias Argus.Analysis
  alias Argus.Analysis.Package
  alias Argus.Analysis.Selection
  alias Argus.Analysis.Sets
  alias Argus.Findings
  alias Argus.Findings.Degradation
  alias Argus.Graph
  alias Argus.Located
  alias Argus.Pipeline.Disassemble

  @program :batch

  @doc "`Argus.run_analyses/2` over the graph."
  @spec run_analyses([atom() | String.t()], keyword()) :: {:ok, Findings.t()} | {:error, term()}
  def run_analyses(modules, opts) do
    check_options!(opts)
    Argus.Priors.check!(opts)
    {selection, opts} = Keyword.pop(opts, :analyses, :all)

    # The selection as a configuration reads one: sets and names, and a
    # package as the analyses it runs by default, each with its
    # options' rows (`Argus.Analysis.Selection`).
    case Selection.resolve(selection) do
      {:ok, %Selection{analyses: names, packaged: packaged}} ->
        {own, builtin} = Enum.split_with(names, &is_map_key(packaged, &1))
        run_selected(modules, builtin, Enum.map(own, &{&1, Map.fetch!(packaged, &1)}), opts)

      {:error, fault} ->
        Selection.error(fault)
    end
  end

  # `own` is the analyses of packages' own, each by its name. One whose
  # program cannot be written degrades with the reason, as one whose
  # solve fails does, and the others still report: what a project's run
  # does too (`Argus.Driver`).
  defp run_selected(modules, builtin, own, opts) do
    with_store(opts, fn store, opts ->
      with {:ok, requests} <- Sets.resolve(builtin),
           :ok <- ensure_engine() do
        loaded = Package.load_each(Enum.map(own, &elem(&1, 1)), store: store)
        packages = for {:ok, package} <- loaded, do: package

        unwritten =
          for {{name, _spec}, {:error, reason}} <- Enum.zip(own, loaded) do
            %{analysis: name, reason: reason, detail: Degradation.detail(name, reason)}
          end

        # Each analysis by its name, what the graph knows it by, and
        # the time its program took to write.
        entries =
          Enum.map(requests, &{&1.name(), &1.name(), 0}) ++
            Enum.map(packages, &{&1.name, Package.key(&1), &1.load_us})

        found =
          if entries == [] do
            {:ok, %Findings{}}
          else
            programs = Enum.map(packages, & &1.program)

            in_session(modules, programs, packages, opts, fn db ->
              findings(db, entries, opts)
            end)
          end

        with {:ok, %Findings{degraded: degraded} = found} <- found do
          {:ok, %{found | degraded: unwritten ++ degraded}}
        end
      end
    end)
  end

  # The call's store, opened before anything is written: a rule
  # module's program is written under the store of the run that solves
  # it (`Argus.Analysis.Catalog.written/3`), before the session over it
  # opens. `fun` takes it, and the options naming it.
  #
  # A temporary store of the call's own (`ARGUS_NO_CACHE`) goes with the
  # call whether or not a session opened over it.
  defp with_store(opts, fun) do
    given = Keyword.get(opts, :store)

    store =
      case given do
        nil -> Graph.store()
        %Roux.Blob{} = store -> store
        root when is_binary(root) -> Roux.Blob.open!(root)
      end

    try do
      fun.(store, Keyword.put(opts, :store, store))
    after
      if given == nil and store.temporary?, do: Roux.Blob.destroy(store)
    end
  end

  @doc "`Argus.analyze/3` over the graph: the analysis's output rows."
  @spec analyze([atom() | String.t()], Analysis.analysis() | Package.spec(), keyword()) ::
          {:ok, Analysis.result()} | {:error, term()}
  def analyze(modules, analysis, opts) do
    if Package.package?(analysis),
      do: analyze_package(modules, analysis, opts),
      else: analyze_program(modules, analysis, opts)
  end

  # An analysis module of a package's own: its program, with the
  # extractors and the inputs it declares. The call's `inputs:` replace
  # the module's by relation, as a spec's do.
  defp analyze_package(modules, analysis, opts) do
    {inputs, opts} = Keyword.pop(opts, :inputs)

    if Keyword.has_key?(opts, :extractors) do
      raise ArgumentError,
            ":extractors: #{inspect(Package.module(analysis))} names its own extractors " <>
              "(`extractors/0`): `extractors:` goes with a rule module (`{:rules, module}`)"
    end

    check_options!(opts)
    Argus.Priors.check!(opts)

    spec =
      case {analysis, inputs} do
        {spec, nil} ->
          spec

        {{module, given}, inputs} ->
          {module, Keyword.update(given, :inputs, inputs, &merge(&1, inputs))}

        {module, inputs} ->
          {module, inputs: inputs}
      end

    with_store(opts, fn store, opts ->
      with {:ok, package} <- Package.load(spec, store: store) do
        in_session(modules, [package.program], [package], opts, fn db ->
          Graph.Findings.results(db, @program, package.program)
        end)
      end
    end)
  end

  defp merge(under, over) do
    name = fn inputs ->
      Map.new(inputs, fn {relation, rows} -> {to_string(relation), rows} end)
    end

    Map.merge(name.(under), name.(over))
  end

  defp analyze_program(modules, analysis, opts) do
    {extractors, opts} = own_extractors(opts)
    {inputs, opts} = Keyword.pop(opts, :inputs)
    check_options!(opts)
    Argus.Priors.check!(opts)
    if inputs, do: check_inputs!(inputs, extractors)

    with_store(opts, fn store, opts ->
      with {:ok, analysis} <- Analysis.Catalog.written(analysis, inputs, store: store),
           {:ok, _path} <- Analysis.Catalog.rules_path(analysis) do
        in_session(modules, [analysis], extractors, opts, fn db ->
          Graph.Findings.results(db, @program, analysis)
        end)
      end
    end)
  end

  @doc """
  `Argus.locate/3` over the graph: each finding placed by the modules'
  line tables.
  """
  @spec locate([atom() | String.t()], [Findings.finding()], keyword()) ::
          {:ok, [Located.t()]} | {:error, term()}
  def locate(modules, findings, opts) when is_list(findings) do
    check_options!(opts)

    in_session(modules, [], [], opts, fn db ->
      {:ok, Graph.Locate.place_all(db, @program, findings)}
    end)
  end

  @doc """
  `Argus.facts/3` over the graph: one fact relation of the modules, as
  rows with every value read (`Argus.Graph.Relations.rows/3`).
  """
  @spec facts([atom() | String.t()], atom(), keyword()) ::
          {:ok, [[String.t() | Argus.Values.value()]]} | {:error, term()}
  def facts(modules, relation, opts) when is_atom(relation) and is_list(opts) do
    {extractors, opts} = own_extractors(opts)
    check_options!(opts)
    fact_relation!(relation, extractors)

    in_session(modules, [], extractors, opts, fn db ->
      {:ok, Graph.Relations.rows(db, @program, relation)}
    end)
  end

  # A relation the modules' extraction gives rows: the schema's, or one
  # an extractor of the caller's declares. Any other name would be
  # answered from inside a query, as a fault of the graph's.
  defp fact_relation!(relation, extractors) do
    own = for extractor <- extractors, name <- extractor.relations(), do: name

    cond do
      relation in own or match?({:ok, _entry}, Argus.Schema.fetch(relation)) ->
        :ok

      Argus.Staged.columns(Atom.to_string(relation)) != :error ->
        raise ArgumentError,
              "`#{relation}` is a relation a stage derives, and no fact: its rows are read " <>
                "by a program (`Argus.analyze/3` with a rule module that outputs what it " <>
                "reads of it)"

      true ->
        raise ArgumentError,
              "`#{relation}` is no fact relation: `Argus.Schema.names/0` lists argus's, " <>
                "and `extractors:` brings a package's"
    end
  end

  # The extractors of a caller's own (`extractors:`): modules that
  # implement `Argus.Extractor` and are none of argus's, which run for
  # every analysis whatever is asked.
  defp own_extractors(opts) do
    {extractors, opts} = Keyword.pop(opts, :extractors, [])
    {check_extractors!(extractors), opts}
  end

  @doc false
  # The extractors of a package's own, each once: raises for one of
  # argus's, and for a module the graph cannot run as an extractor.
  @spec check_extractors!([module()]) :: [module()]
  def check_extractors!(extractors) when is_list(extractors) do
    shipped = Graph.Extraction.extractors()

    for extractor <- extractors do
      cond do
        extractor in shipped ->
          raise ArgumentError,
                ":extractors: #{inspect(extractor)} is one of argus's own, which run for " <>
                  "every analysis: `extractors:` names the extractors of a package's own"

        not (is_atom(extractor) and Code.ensure_loaded?(extractor) and
               function_exported?(extractor, :extract, 1) and
                 function_exported?(extractor, :declarations, 0)) ->
          raise ArgumentError,
                ":extractors: #{inspect(extractor)} is no extractor the query graph can run: " <>
                  "it implements `Argus.Extractor` and declares its relations " <>
                  "(`declarations/0`, which `Argus.Extractor.Declarations.from_rules/2` answers)"

        true ->
          :ok
      end
    end

    Enum.uniq(extractors)
  end

  @doc false
  # Rows are given to inputs of the program's own. A relation the facts
  # or a stage holds has its rows from them, and a program handed others
  # under its name would be solved over two answers to one question.
  @spec check_inputs!(Analysis.inputs(), [module()]) :: :ok
  def check_inputs!(inputs, extractors) do
    extracted = for extractor <- extractors, relation <- extractor.relations(), do: relation

    for {name, _rows} <- inputs do
      relation = to_string(name)

      source =
        cond do
          Enum.any?(Argus.Schema.names(), &(Atom.to_string(&1) == relation)) -> "argus's facts"
          Argus.Staged.columns(relation) != :error -> "a stage"
          Enum.any?(extracted, &(Atom.to_string(&1) == relation)) -> "an extractor"
          true -> nil
        end

      if source do
        raise ArgumentError,
              ":inputs: `#{relation}` is a relation of #{source}, which gives its rows: " <>
                "`inputs:` gives rows to inputs of the program's own"
      end
    end

    :ok
  end

  @doc """
  `Argus.Analysis.extract_facts/3` over the graph: a directory holding a
  file for every relation of the schema, each with the rows of the
  producers `analyses` run, as `Argus.Pipeline.run/3` writes them (the
  same rows, in an order of the graph's own; `line_info` included, the
  imprecision trace only for `:coverage`), stage 0's call graph, the
  arguments stage's relations, and —
  unless `points_to: :deferred`, and when an analysis reads it — the
  points-to stage, each a hard link into the store. The relations only
  the in-process passes read (`Argus.Schema.in_process_only/0`) have a
  file only when a `{:custom, path}` program among `analyses` reads
  them, holding the base's rows (the graph extracts them for it): a
  program reading one over a directory made for other analyses fails
  on the missing file, never solving over an empty relation. The
  caller removes the directory (and its parent) as any other.
  """
  @spec extract_facts([atom() | String.t()], [Analysis.analysis()], keyword()) ::
          {:ok, Path.t()} | {:error, term()}
  def extract_facts(modules, analyses, opts) do
    {extractors, opts} = own_extractors(opts)
    check_options!(opts)
    Argus.Priors.check!(opts)

    with_store(opts, fn store, opts ->
      with {:ok, analyses} <- Analysis.Catalog.written_each(analyses, store: store) do
        in_session(modules, analyses, extractors, opts, fn db ->
          materialize(db, analyses, extractors, opts)
        end)
      end
    end)
  end

  # ── Options ─────────────────────────────────────────────────────────

  # What the batch pipeline took, gone with it in 0.20, and what a
  # caller does instead.
  @gone [
    backend: "argus has one backend since 0.20, the query graph: drop `backend:`",
    facts_dir:
      "a facts directory is no longer read back: write one with " <>
        "Argus.Analysis.extract_facts/3 (or by hand) and solve it with Argus.Analysis.run_rules/3",
    cache:
      "facts and solves are kept in the blob store: `store:` names one (a Roux.Blob, or " <>
        "its root), and `manifest:` keeps the graph between calls",
    solve_cache: "solves are kept in the blob store's action cache: `store:` names one",
    extractors:
      "every built-in extractor runs, once for every analysis: an extractor of a package's " <>
        "own is given to Argus.analyze/3 with the rule module that reads its relations",
    relations:
      "a solve reads every relation its program reads: for a facts directory, use " <>
        "Argus.Analysis.extract_facts/3",
    souffle_bin:
      "argus solves on FlowLog engines since 0.22, built with the Rust toolchain " <>
        "(Argus.FlowLog.Toolchain): drop `souffle_bin:`",
    souffle_timeout: "argus solves on FlowLog engines since 0.22: `timeout:` bounds a solve"
  ]

  @doc """
  Raises `ArgumentError` for an option the batch pipeline took and 0.20
  removed with it (`:backend`, `:facts_dir`, `:cache`, `:solve_cache`,
  `:extractors`, `:relations`), or one Souffle took and 0.22 removed
  (`:souffle_bin`, `:souffle_timeout`), naming what replaces it.

      iex> Argus.Run.check_options!(analyses: [:mailbox], store: "store")
      :ok
  """
  @spec check_options!(keyword()) :: :ok
  def check_options!(opts) when is_list(opts) do
    case Enum.find(opts, fn {key, _value} -> Keyword.has_key?(@gone, key) end) do
      nil -> :ok
      {key, _value} -> raise ArgumentError, "#{inspect(key)}: " <> Keyword.fetch!(@gone, key)
    end
  end

  # A session over the modules as the program, with the environment and
  # the priors set; `fun` runs with its database. With a manifest the
  # session is restored from it and kept in it after `fun`.
  #
  # `extension` is what the session runs beyond argus's own: the
  # extractors of a caller's own, or the package analyses a run names
  # (their extractors, and their modules: `Argus.Graph.extend/2`).
  defp in_session(modules, analyses, extension, opts, fun) do
    {extractors, own} = extension(extension)

    with {:ok, beams} <- Disassemble.resolve_paths(modules) do
      manifest = Keyword.get(opts, :manifest)
      session = Graph.open(store: Keyword.get(opts, :store), manifest: manifest)
      # The session ends with the run, which solves each program once.
      :ok = Argus.FlowLog.Pool.keep(session.db.supervisor, false)

      try do
        db = session.db

        meta =
          if manifest do
            {_keys, meta} = Graph.sync_program(db, @program, beams, session.sources)
            meta
          else
            _keys = Graph.set_program(db, @program, beams)
            %{}
          end

        trees = for {:custom, path} <- analyses, do: Graph.Programs.tree({:custom, path})

        # A session never kept has no use for the code directories'
        # stamps (`Argus.Graph.set_environment/2`); a kept one reads
        # them, unless the caller read them already.
        stamps = Keyword.get(opts, :stamps, manifest != nil)

        _moved =
          Graph.set_environment(
            db,
            [trees: trees, stamps: stamps] ++
              Keyword.take(opts, [:timeout, :workers, :inline_helpers])
          )

        # A kept session may hold the extension of the call before.
        _moved = Graph.run_extension(db, extractors, own)

        :ok = Graph.set_priors(db, @program, priors(opts))
        :ok = Graph.set_dependencies(db, @program, Keyword.get(opts, :dependencies, []))
        answer = fun.(db)
        {_status, _session} = Roux.Session.commit(session, meta)
        answer
      after
        Roux.Session.close(session)
      end
    end
  end

  defp extension([%Package{} | _] = packages), do: Package.extension(packages)
  defp extension(extractors), do: {extractors, []}

  defp priors(opts) do
    case Keyword.get(opts, :priors, :off) do
      :off -> :off
      mode -> %{mode: mode, opts: Keyword.get(opts, :priors_opts, [])}
    end
  end

  defp findings(db, entries, opts) do
    outcomes =
      entries
      |> Task.async_stream(&run_one(db, &1),
        max_concurrency: Keyword.get(opts, :concurrency, min(System.schedulers_online(), 4)),
        ordered: true,
        timeout: :infinity
      )
      |> Enum.flat_map(fn {:ok, outcomes} -> outcomes end)

    # Every analysis's findings refined by their sources in one pass, each
    # file read once for all of them (`Argus.Locate.Source.within/1`).
    outcomes =
      Argus.Locate.Source.within(fn ->
        Enum.map(outcomes, fn
          {:ran, entry, located} ->
            {:ran, entry, Enum.map(located, &(&1 |> Located.refine() |> Located.to_finding()))}

          degraded ->
            degraded
        end)
      end)

    errors = Graph.Findings.extraction_errors(db, @program)

    # Of the stages the analyses that reported read.
    reported =
      for {:ran, %{analysis: name}, _findings} <- outcomes,
          {^name, key, _load_us} <- entries,
          uniq: true,
          do: {name, key}

    notices = Graph.stage_notices(db, @program, reported)
    {:ok, %{collect(outcomes) | extraction_errors: errors, notices: notices}}
  end

  # One analysis, by its name and what the graph knows it by: a
  # built-in's name, a package's module and program.
  #
  # Its duration is what it cost the run: writing its program (a
  # package's, which is written before the session opens) and then
  # solving, building and placing.
  defp run_one(db, {name, key, load_us}) do
    {elapsed_us, result} =
      :timer.tc(fn ->
        {Graph.Locate.located(db, {@program, key}), findings_of(db, key)}
      end)

    case result do
      {{:ok, located}, {:ok, _findings, failures}} ->
        # Placed; refined by the caller (`findings/3`).
        entry = %{
          analysis: name,
          duration_ms: div(load_us + elapsed_us, 1000),
          load_ms: div(load_us, 1000),
          finding_count: length(located)
        }

        ran = {:ran, entry, located}

        [ran | Degradation.rows(name, failures)]

      {{:error, reason}, _} ->
        [{:degraded, %{analysis: name, reason: reason, detail: Degradation.detail(name, reason)}}]
    end
  rescue
    exception ->
      reason = {:crashed, Exception.format_banner(:error, exception, __STACKTRACE__)}
      [{:degraded, %{analysis: name, reason: reason, detail: Degradation.detail(name, reason)}}]
  end

  # The findings `located` placed, read again for the rows a builder
  # raised on: a hit, the query having just run.
  defp findings_of(db, key), do: Graph.Findings.findings(db, {@program, key})

  defp collect(outcomes) do
    findings =
      outcomes
      |> Enum.flat_map(fn
        {:ran, _entry, findings} -> findings
        {:degraded, _note} -> []
      end)
      |> Enum.sort_by(fn finding ->
        {Findings.severity_rank(finding.severity), finding.analysis, finding.title,
         finding.detail}
      end)

    ran = for {:ran, entry, _findings} <- outcomes, do: entry
    degraded = for {:degraded, note} <- outcomes, do: note

    %Findings{findings: findings, ran: ran, degraded: degraded}
  end

  defp ensure_engine do
    case Argus.FlowLog.availability() do
      :ok -> :ok
      {:error, reason} -> {:error, {:flowlog_unavailable, reason}}
    end
  end

  # ── Facts directory ────────────────────────────────────────────────

  # The directory `analyses` read: every relation of the schema, each
  # holding the rows of the producers those analyses run (the base, the
  # call-argument extractor and each one's extractors), `line_info`
  # among them, the imprecision trace only for `:coverage`; of the
  # relations only the in-process passes read
  # (`Argus.Schema.in_process_only/0`), the ones a custom program among
  # the analyses reads, and no other.
  defp materialize(db, analyses, extractors, opts) do
    in_process = Argus.Schema.in_process_only()
    traced? = :coverage in analyses

    # The types and relations of the call's own extractors, with the
    # schema's.
    %{types: types, columns: columns} = Graph.Extension.declared(db)
    own = Enum.sort(Map.keys(columns) -- Map.keys(Argus.Schema.valued()))

    # The rows of each constructor the facts' values are of: what a
    # program over the directory is given them from (`Argus.Values`).
    given = for %{name: name} <- Argus.Values.given(types), do: name

    with {:ok, read} <- in_process_read(analyses, in_process) do
      extracted = (Argus.Schema.names() -- in_process) ++ own ++ read ++ given
      producers = producers(analyses) ++ extractors
      materialize(db, analyses, opts, extracted, producers, traced?)
    end
  end

  defp materialize(db, analyses, opts, extracted, producers, traced?) do
    {relations, empty} =
      Enum.reduce(extracted, {[], []}, fn
        :imprecision, {relations, empty} when not traced? ->
          {relations, [:imprecision | empty]}

        :line_info, {relations, empty} ->
          {[{:line_info, Graph.Relations.line_info(db, @program)} | relations], empty}

        relation, {relations, empty} ->
          {[{relation, Graph.Relations.relation(db, {@program, relation})} | relations], empty}
      end)

    with {:ok, work} <- work_dir() do
      dir = Path.join(work, "facts")

      filled =
        with :ok <- File.mkdir_p(dir),
             {:ok, files} <-
               Graph.Relations.files(db, @program, Enum.reverse(relations), producers),
             :ok <- link_all(db, files, dir),
             :ok <- empty_files(empty, dir),
             :ok <- Argus.Facts.Format.mark(dir),
             :ok <- stage(db, :stage0, dir),
             :ok <- stage(db, :arguments, dir),
             :ok <- points_to(db, analyses, dir, opts) do
          values(db, analyses, dir)
        end

      # The caller removes the directory it is answered. One that a
      # failed step left half written is nobody's, and goes here.
      case filled do
        :ok ->
          {:ok, dir}

        {:error, _} = error ->
          _ = File.rm_rf(work)
          error
      end
    end
  end

  # The in-process relations the custom programs among `analyses` read,
  # as FlowLog resolves each program's inputs.
  defp in_process_read(analyses, in_process) do
    for({:custom, path} <- analyses, do: path)
    |> Enum.reduce_while({:ok, []}, fn path, {:ok, read} ->
      case Argus.FlowLog.input_relations(path) do
        {:ok, names} ->
          {:cont, {:ok, read ++ Enum.filter(in_process, &(Atom.to_string(&1) in names))}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, read} -> {:ok, read |> Enum.uniq() |> Enum.sort()}
      error -> error
    end
  end

  # The producers `analyses` read: the base, the argument facts the
  # arguments stage derives what a call hands its callee from, which every analysis reads
  # through, and each built-in's own.
  defp producers(analyses) do
    extractors =
      for {:ok, module} <- Enum.map(analyses, &analysis_module/1),
          extractor <- module.extractors(),
          do: extractor

    Enum.uniq([:base, Argus.Extractors.Arguments | extractors])
  end

  defp analysis_module({:custom, _path}), do: :error
  defp analysis_module(name), do: Analysis.Catalog.fetch(name)

  defp link_all(db, files, dir) do
    Enum.reduce_while(files, :ok, fn {relation, digest}, :ok ->
      case Roux.Blob.link(db.blob, digest, Path.join(dir, "#{relation}.facts")) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, {:link_failed, relation, reason}}}
      end
    end)
  end

  defp empty_files(relations, dir) do
    Enum.reduce_while(relations, :ok, fn relation, :ok ->
      case File.write(Path.join(dir, "#{relation}.facts"), "") do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, {:write_failed, relation, reason}}}
      end
    end)
  end

  defp stage(db, stage, dir) do
    case Graph.Solve.stage(db, {@program, stage}) do
      {:ok, %{outputs: outputs} = staged} ->
        outputs
        |> Enum.filter(fn {file, _} -> Path.extname(file) == ".facts" end)
        |> Enum.reduce_while(:ok, fn {file, digest}, :ok ->
          target = Path.join(dir, file)
          _ = File.rm(target)

          case Roux.Blob.link(db.blob, digest, target) do
            :ok -> {:cont, :ok}
            {:error, reason} -> {:halt, {:error, {stage, {:link_failed, file, reason}}}}
          end
        end)
        |> handed_on(db, stage, staged, dir)

      {:error, {:points_to, _}} = error ->
        error

      {:error, {:values, _}} = error ->
        error

      {:error, reason} ->
        {:error, {stage, reason}}
    end
  end

  # A stage that publishes ids hands the rows of the values they stand
  # for on with them: each constructor's rows it wrote, put with the
  # given rows the directory holds (`Argus.FlowLog.Values.hand_on/3`).
  defp handed_on(:ok, db, stage, %{outputs: outputs, values: %{plan: plan, files: files}}, dir) do
    written = fn relation ->
      with {:ok, file} <- Map.fetch(files, relation),
           {:ok, digest} <- Map.fetch(outputs, file) do
        Roux.Blob.get(db.blob, digest)
      else
        :error -> {:ok, ""}
      end
    end

    with {:error, reason} <- Argus.FlowLog.Values.hand_on(plan, written, dir),
         do: {:error, {stage, reason}}
  end

  defp handed_on(:ok, _db, _stage, %{values: nil}, _dir), do: :ok
  defp handed_on({:error, _} = error, _db, _stage, _staged, _dir), do: error

  defp points_to(db, analyses, dir, opts) do
    if Keyword.get(opts, :points_to, :derive) == :derive and
         Enum.any?(analyses, &Analysis.Extraction.reads_points_to?/1),
       do: stage(db, :points_to, dir),
       else: :ok
  end

  defp values(db, analyses, dir) do
    if Enum.any?(analyses, &Analysis.Extraction.reads_values?/1),
      do: stage(db, :values, dir),
      else: :ok
  end

  defp work_dir do
    dir =
      Path.join(System.tmp_dir!(), "argus_#{:os.getpid()}_#{System.unique_integer([:positive])}")

    case File.mkdir_p(dir) do
      :ok -> {:ok, dir}
      {:error, reason} -> {:error, {:mkdir_failed, reason}}
    end
  end
end
