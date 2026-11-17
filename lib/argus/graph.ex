defmodule Argus.Graph do
  @moduledoc """
  Argus as a roux query graph: extraction, the shared stages, every
  solve and the findings, each a memoized query keyed by what it read,
  so a run computes again only what an edit reached.

  ## The graph

      program(p) ─ beam(k) … [inputs: Argus.Graph.Inputs]
           │
      module_facts(k)            each producer's segment in the blob
           │                     store, found by the module's trace
      module_semantic(k)         ── cutoff: line_info left out
           │
      program_relations(p)       a Merkle digest per relation, over the
           │                     program's modules as one fan-out
           │                     (program_in_process(p) over each
           │                     module_in_process(k): the in-process
           │                     relations, for a program that reads one)
      relation({p, r})           ── cutoff: per relation
           │
      stage({p, :stage0})  ─ stage_output({p, :stage0, f})    ── cutoff
      stage({p, :arguments}) ─ stage_output({p, :arguments, f}) ── cutoff
      stage({p, :points_to}) ─ stage_output({p, :points_to, f}) ── cutoff
      stage({p, :values})  ─ stage_output({p, :values, f})    ── cutoff
           │
      analysis_inputs({p, a}) ─ program_digest(a) ← program_io(a) ← program_files(a)
           │
      solve({p, a})              one engine commit, kept by its key
           │
      findings({p, a})           line-free (store: :blob); an instruction
           │                     is found by site_fences(p), site_table(k)
      located({p, a})            placed: line_table(k), declaration_line(k)

  A program is any term naming a set of beams (`:project` for a Mix
  project, `:batch` for `Argus.run_analyses/2`); one database can hold
  several, sharing every module's facts.

  ## What a query is keyed by

  By the inputs it reads (`Argus.Graph.Inputs`), the queries it
  demands, and the code it runs: each query's code version is the
  digest of the code its module reaches (`Roux.Code`), so the queries
  are split into role modules whose closures are each as tight as their
  job. An edit to an extractor moves `module_facts` alone; to the
  findings' prose, `findings` alone; to a rule, the programs that
  include it (through `dl_tree`); to the driver, the report or the
  config, nothing. The schema's modules are data, left out of every
  closure: a query depends on the entries it read instead
  (`Argus.Graph.Reads`), and on the specs it read from the code path.
  `Argus.Graph.CodeClosureTest` runs each role and fails if it executes
  code outside its closure.

  ## Storage

  Facts stay text: each module's rows are one segment per producer in a
  `Roux.Blob` store (`Argus.Graph.Pack`), a relation's file is made only
  when a solve that is not kept needs it, and a solve is kept in the
  store's action cache by the digests of what it reads. A frontend opens a session over a store (`open/1`),
  whose manifest keeps the graph between runs; a run without a manifest
  keeps nothing but the store.
  """

  alias Argus.Graph.Code, as: GraphCode
  alias Argus.Graph.{Environment, Extension, Priors, Programs}
  alias Roux.Blob
  alias Roux.Input

  @modules [
    Argus.Graph.Inputs,
    Argus.Graph.Frontend,
    Argus.Graph.Reads,
    Argus.Graph.Code,
    Argus.Graph.Functions,
    Argus.Graph.Captures,
    Argus.Graph.FunctionPack,
    Argus.Graph.Relations,
    Argus.Graph.Programs,
    Argus.Graph.Solve,
    Argus.Graph.Sites,
    Argus.Graph.Findings,
    Argus.Graph.Locate
  ]

  @doc "The modules of the graph's queries and inputs, to register (`Roux.Session.open/1`)."
  @spec modules() :: [module()]
  def modules, do: @modules

  @doc """
  The analyses the frontends run unconfigured: argus's `:default` set.
  """
  @spec default_analyses() :: [atom()]
  def default_analyses do
    {:ok, analyses} = Argus.Analysis.set(:default)
    analyses
  end

  @doc """
  Opens a session over the graph (`Roux.Session.open/1`).

  ## Options

    * `:store` — the blob store: a `Roux.Blob`, the root of one, or nil
      for `store/0`'s;
    * `:manifest` — where the graph is kept between runs, or nil (the
      default) to keep nothing but the store;
    * `:force` — start cold, ignoring the manifest;
    * `:frontend` — the module answering the frontend contract's queries
      (`Argus.Graph.Frontend`'s, by name) in its place: a frontend that
      compiles in memory. What it reads of a module's specs is tracked
      through the `beam` input of the module's path, or the `app_code`
      of its directory (`Argus.Graph.Reads`): it sets one of them for
      every beam it puts on the code path.
  """
  @spec open(keyword()) :: Roux.Session.t()
  def open(opts \\ []) do
    opts =
      Keyword.validate!(opts,
        store: nil,
        manifest: nil,
        force: false,
        frontend: nil
      )

    modules =
      case opts[:frontend] do
        nil -> @modules
        frontend -> List.replace_at(@modules, 1, frontend)
      end

    session_opts = [
      modules: modules,
      blob: opts[:store] || store(),
      manifest: opts[:manifest],
      force: opts[:force]
    ]

    Roux.Session.open(session_opts)
  end

  @doc """
  The blob store a run keeps its facts and solves in: a temporary one
  under `ARGUS_NO_CACHE`, removed when its session closes; else the one
  `ARGUS_CACHE_DIR` names, else `$XDG_CACHE_HOME/argus/store`, else
  `~/.cache/argus/store` (`Argus.Dirs.open_store/0`: a temporary one
  when that cannot be made). Shared by every run on the machine, every
  worktree and every VM: entries are immutable and named by content.
  """
  @spec store() :: Blob.t()
  def store do
    if Argus.Dirs.keep?(), do: Argus.Dirs.open_store(), else: Blob.temporary()
  end

  @doc "The root of `store/0`'s store (see there)."
  @spec store_root() :: Path.t()
  def store_root do
    case System.get_env("ARGUS_CACHE_DIR") do
      dir when dir not in [nil, ""] -> Path.expand(dir)
      _ -> Path.join([Argus.Dirs.cache_home(), "argus", "store"])
    end
  end

  @doc """
  Sets what the graph runs on beyond the program's beams: the engine
  settings (`Argus.Graph.Environment.solver/2`), the code path's
  index and each directory's stamp, the Datalog trees the programs are
  read from, and the project's root. Returns whether any of them moved.

  ## Options

    * `:project_root` — default `File.cwd!/0`;
    * `:specs_source` — where the specs of the modules the program calls
      are read from (`Argus.Specs.Source`), default nil: the VM's code
      path;
    * `:trees` — the Datalog trees besides argus's own (a custom
      program's directory);
    * `:timeout` — milliseconds a solve's commit may run;
    * `:workers` — dataflow worker threads per engine, or `:auto` (the
      default) by each solve's inputs (`Argus.FlowLog.workers/2`);
    * `:own_ebins` — the directories whose every beam is an input (a
      project's own ebins): not stamped (`Environment.code_index/2`);
    * `:stamps` — each directory's stamp (`app_code`): true (the
      default) to read them, false to leave them unset, or the stamps
      `Environment.stamps/1` read earlier over the same index, for a
      caller opening many sessions in one VM. Stamping reads every
      beam's file status in every directory the specs are read from
      (thousands, on a test VM's code path); a stamp only tells a kept
      graph that a directory was rebuilt since. A session never kept
      (no manifest), whose queries all run afresh, has no use for it:
      what it finds in the store it verifies through the files
      themselves (`Roux.Stamp`).
  """
  @spec set_environment(Roux.Database.t(), keyword()) :: boolean()
  def set_environment(db, opts \\ []) do
    source = Keyword.get(opts, :specs_source)
    index = Environment.code_index(source, Keyword.get(opts, :own_ebins, []))
    trees = Enum.uniq([Programs.tree(:stage0) | Keyword.get(opts, :trees, [])])

    [
      set(db, :solver, :all, Environment.solver(db.blob, opts)),
      set(db, :specs_source, :all, source),
      set(db, :code_index, :all, index),
      set(db, :project_root, :all, Keyword.get_lazy(opts, :project_root, &File.cwd!/0))
      | stamps(db, index, Keyword.get(opts, :stamps, true)) ++
          Enum.map(trees, &set(db, :dl_tree, &1, Programs.tree_digests(&1)))
    ]
    |> Enum.any?()
  end

  defp stamps(_db, _index, false), do: []
  defp stamps(db, index, true), do: stamps(db, index, Environment.stamps(index))

  defp stamps(db, index, %{} = stamps) do
    for {dir, name} <- index do
      stamp = Map.get_lazy(stamps, name, fn -> Environment.app_code(dir) end)
      set(db, :app_code, name, stamp)
    end
  end

  @doc """
  Sets the beams of `program`: each key's `beam` input from its file (or
  its bytes), and the program's sorted keys. A beam key is the absolute
  path of a `.beam` file, or `{:data, digest}` for a beam held in memory
  (`beam_key/1`). Returns the keys.
  """
  @spec set_program(Roux.Database.t(), term(), [Path.t() | binary()]) :: [term()]
  def set_program(db, program, beams) do
    {data, paths} = Enum.split_with(beams, &match?(<<"FOR1", _::binary>>, &1))
    paths = paths |> Enum.map(&Path.expand/1) |> Enum.uniq() |> Enum.sort()

    # The program's digests kept whole by every file's stamp: a warm call
    # stats its beams and reads one entry; a call after an edit falls to
    # each beam's own (`beam_input/2`) and reads only what moved.
    digests =
      Roux.Stamp.memo(
        {__MODULE__, :program_beams, paths},
        paths,
        fn -> Map.new(paths, &{&1, elem(beam_input(&1, db.blob), 1)}) end,
        store: db.blob
      )

    keys =
      for {path, value} <- digests do
        :ok = Input.set(db, :beam, path, value)
        path
      end

    keys =
      keys ++
        for beam <- data do
          {key, value} = beam_input(beam)
          :ok = Input.set(db, :beam, key, value)
          key
        end

    keys = keys |> Enum.uniq() |> Enum.sort()
    :ok = Input.set(db, :program, program, keys)
    keys
  end

  @doc """
  Sets the beams of `program` as a kept session does (`Roux.Sources.sync/5`
  against the sources `sources` its manifest holds): a beam file whose
  stamp has not moved is not read again, and one gone since is removed.
  A beam held in memory is set as `set_program/3` sets it. Returns the
  program's sorted keys and the sources' metadata to commit.
  """
  @spec sync_program(Roux.Database.t(), term(), [Path.t() | binary()], map()) ::
          {[term()], map()}
  def sync_program(db, program, beams, sources) do
    {data, paths} = Enum.split_with(beams, &match?(<<"FOR1", _::binary>>, &1))
    files = Map.new(paths, fn path -> {Path.expand(path), Path.expand(path)} end)

    %{meta: meta} =
      Roux.Sources.sync(db, :beam, files, sources,
        hash: &hash/1,
        value: fn %{hash: hash} -> %{hash: hash} end
      )

    in_memory =
      for beam <- data do
        {key, value} = beam_input(beam)
        :ok = Input.set(db, :beam, key, value)
        key
      end

    # A beam gone between the caller's listing and the sync is not in
    # the program.
    keys = files |> Map.keys() |> Enum.filter(&Map.has_key?(meta, &1))
    keys = Enum.sort(Enum.uniq(keys ++ in_memory))
    :ok = Input.set(db, :program, program, keys)
    {keys, meta}
  end

  @doc """
  A beam's key and its `beam` input: `{path, %{hash: digest}}` for a
  file, `{{:data, digest}, %{hash: digest, data: bytes}}` for bytes.
  The digest is of the beam without the chunks extraction never reads
  (`Roux.Code.canonical_beam/1`).
  """
  @spec beam_input(Path.t() | binary(), Blob.t() | nil) :: {term(), map()}
  def beam_input(beam, store \\ nil)

  def beam_input(<<"FOR1", _::binary>> = data, _store) do
    hash = hash(data)
    {{:data, hash}, %{hash: hash, data: data}}
  end

  # A file's digest kept by its stamp, in the VM and (given one) the
  # store: a call over a program's beams stats each, and reads and
  # hashes only one that moved.
  def beam_input(path, store) when is_binary(path) do
    path = Path.expand(path)

    digest =
      Roux.Stamp.memo({__MODULE__, :beam, path}, [path], fn -> read_hash(path) end, store: store)

    {path, %{hash: digest}}
  end

  # Raw: the file server would queue it behind the rest of the VM's file
  # work.
  defp read_hash(path) do
    case :file.read_file(path, [:raw]) do
      {:ok, bytes} -> hash(bytes)
      {:error, reason} -> raise File.Error, reason: reason, action: "read file", path: path
    end
  end

  @doc "The digest a beam's `beam` input holds for its bytes."
  @spec hash(binary()) :: String.t()
  def hash(bytes) do
    :sha256 |> :crypto.hash(Roux.Code.canonical_beam(bytes)) |> Base.encode16(case: :lower)
  end

  @doc """
  Sets the session's extension (`Argus.Graph.Extension`): producers and
  stages of the caller's own, beside what argus ships.

    * `:producers` — extractor modules, run over every module; the
      relations and union types each declares
      (`c:Argus.Extractor.declarations/0`) become relations a program
      may read;
    * `:stages` — program files, solved in this order as stages: each
      reads the facts and what the stages before it publish, and any
      other program reads what they publish;
    * `:analyses` — analysis modules of a package's own
      (`Argus.Analysis.Package`), each held by the digest of its code:
      what `located/4` builds a package's findings with.

  Also sets each stage's `dl_tree`. Returns whether anything moved.
  Raises `ArgumentError` for declarations that cannot stand beside the
  schema's.
  """
  @spec extend(Roux.Database.t(),
          producers: [module()],
          stages: [Path.t()],
          analyses: [module()]
        ) :: boolean()
  def extend(db, opts) do
    extension =
      Extension.new(
        opts,
        &GraphCode.digest(GraphCode.producer_roots(&1), db),
        &GraphCode.digest([&1], db)
      )

    trees = Enum.map(extension.stages, &Programs.tree({:custom, &1}))

    [
      set(db, :extension, :all, extension)
      | Enum.map(trees, &set(db, :dl_tree, &1, Programs.tree_digests(&1)))
    ]
    |> Enum.any?()
  end

  @doc """
  What the stages the analyses read ran as, where one did not run in
  full (`Argus.Graph.Solve.stage_notices/3`). `analyses` are named as
  `located/4` takes them: a built-in's name, or a package's analysis by
  its name and its key.
  """
  @spec stage_notices(Roux.Database.t(), term(), [
          atom() | {atom(), Argus.Analysis.Package.key()}
        ]) :: [Argus.Findings.notice()]
  def stage_notices(db, program, analyses) do
    programs =
      Enum.map(analyses, fn
        {_name, {_module, analysis}} -> analysis
        {_name, name} when is_atom(name) -> name
        name when is_atom(name) -> name
      end)

    Argus.Graph.Solve.stage_notices(db, program, Enum.uniq(programs))
  end

  @doc """
  Sets the extension of a run that names these extractors and analysis
  modules of packages' own (`extend/2`), and clears the one a kept
  session holds from a run before when it names none. A session that
  holds none and is given none is left as it is, with no input set.
  Returns whether anything moved.

  Every run sets its session's extension here, so that what a kept
  session runs is what this run named and never what the last one did.
  """
  @spec run_extension(Roux.Database.t(), [module()], [module()]) :: boolean()
  def run_extension(db, producers, analyses) when is_list(producers) and is_list(analyses) do
    if producers != [] or analyses != [] or Extension.get(db) != nil,
      do: extend(db, producers: producers, analyses: analyses),
      else: false
  end

  @doc """
  Sets how the session's facts hold union values: the salt and the
  width of their ids (`t:Argus.Values.ids/0`, or the options a lowering
  takes). Every producer that hands a value writes its ids so, and a
  program reads them only when it was lowered with the same: the tree
  argus ships is lowered with no salt at every bit
  (`Argus.Rules.tree/1`), so another setting is for a tree lowered to
  match. Returns whether it moved.
  """
  @spec set_value_ids(Roux.Database.t(), Argus.Values.ids() | keyword()) :: boolean()
  def set_value_ids(db, ids), do: set(db, :value_ids, :all, Argus.Values.ids(ids))

  @doc "Sets the program's priors (`Argus.Graph.Priors.sync/3`)."
  @spec set_priors(Roux.Database.t(), term(), Priors.config()) :: :ok
  defdelegate set_priors(db, program, config), to: Priors, as: :sync

  @doc """
  Sets which of the program's modules are a fetched dependency's
  (`dependency_module`, `Argus.Schema.Project`): none, every module the
  program's own, unless a frontend says so.
  """
  @spec set_dependencies(Roux.Database.t(), term(), [module()]) :: :ok
  def set_dependencies(db, program, modules) do
    rows = modules |> Enum.map(&[inspect(&1)]) |> Enum.sort() |> Enum.dedup()

    Input.set(
      db,
      :project,
      {program, :dependency_module},
      IO.iodata_to_binary(Argus.Tsv.encode(rows))
    )
  end

  @doc """
  Each of `analyses` placed (`Argus.Graph.Locate`'s `located`), solved
  side by side: `{:ok, [Argus.Located]}` or why the analysis degraded.
  An analysis that raises — rules and code out of step, a bug — is
  degraded with `{:crashed, banner}`, and the others still report.

  An analysis is a built-in's name, or `{name, key}` for one of a
  package's own (`Argus.Analysis.Package.key/1`), which the session's
  extension names (`extend/2`); the answer is by name.

  `:concurrency` bounds how many analyses solve at once (default: the
  schedulers).
  """
  @spec located(
          Roux.Database.t(),
          term(),
          [atom() | {atom(), Argus.Analysis.Package.key()}],
          keyword()
        ) ::
          %{optional(atom()) => {:ok, [Argus.Located.t()]} | {:error, term()}}
  def located(db, program, analyses, opts \\ []) do
    {located, _microseconds} = located_timed(db, program, analyses, opts)
    located
  end

  @doc """
  `located/4`, and beside its answer the microseconds each analysis
  took of the run, by name: solving, building and placing, or finding
  again what a run before kept. The analyses run side by side, so one
  may wait on a solve another started, and the times do not add up to
  the run's.
  """
  @spec located_timed(
          Roux.Database.t(),
          term(),
          [atom() | {atom(), Argus.Analysis.Package.key()}],
          keyword()
        ) ::
          {%{optional(atom()) => {:ok, [Argus.Located.t()]} | {:error, term()}},
           %{optional(atom()) => non_neg_integer()}}
  def located_timed(db, program, analyses, opts \\ []) do
    timed =
      analyses
      |> Enum.map(fn
        {name, key} -> {name, key}
        name -> {name, name}
      end)
      |> Task.async_stream(
        fn {name, key} ->
          {microseconds, located} = :timer.tc(fn -> located_one(db, program, key) end)
          {name, located, microseconds}
        end,
        max_concurrency: Keyword.get(opts, :concurrency, System.schedulers_online()),
        ordered: true,
        # Each solve is bounded by the solver's own timeout.
        timeout: :infinity
      )
      |> Enum.map(fn {:ok, result} -> result end)

    {Map.new(timed, fn {name, located, _microseconds} -> {name, located} end),
     Map.new(timed, fn {name, _located, microseconds} -> {name, microseconds} end)}
  end

  defp located_one(db, program, analysis) do
    Argus.Graph.Locate.located(db, {program, analysis})
  rescue
    exception -> {:error, {:crashed, Exception.format_banner(:error, exception, __STACKTRACE__)}}
  end

  # Sets an input; true when its value moved.
  defp set(db, input, key, value) do
    moved? = Input.fetch(db, input, key) != {:ok, value}
    :ok = Input.set(db, input, key, value)
    moved?
  end
end
