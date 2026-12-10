defmodule Argus.Design do
  @moduledoc """
  Design findings for a compiled Mix or rebar3 project (`Argus.Design.Rules`):
  exports nothing uses, exports only their own module or the tests use,
  parameters nothing varies, GenServers that hold nothing, and docs that
  name functions nothing defines.

      mix argus.design PATH_TO_PROJECT

  The project is read as it was last compiled (`_build/ENV/lib`): its
  beams for what calls what, its sources for what they name (a call at
  compile time, in a module attribute or a macro, leaves nothing in a
  beam; a test is in no beam), its dependencies for the callbacks of
  the behaviours it implements, and the projects that use it, for what
  of a library they call. Nothing of the project is run: its modules and its
  dependencies' are put at the end of the code path, after argus's own,
  to read a behaviour's callbacks and a router's routes.

  The findings are a design review's leads, not defects: each says what
  it is evidence of and what to do about it in the report it writes
  (`report.md`).
  """

  alias Argus.Config.Source, as: ConfigSource
  alias Argus.Design.{Ratchet, Sources}

  defmodule Project do
    @moduledoc "A compiled Mix or rebar3 project, as `Argus.Design.project/2` finds it."
    @enforce_keys [:root, :apps, :ebins, :deps, :kind, :repo, :sources, :tests]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            root: Path.t(),
            apps: [String.t()],
            ebins: [Path.t()],
            deps: [Path.t()],
            kind: :application | :library,
            repo: Path.t() | nil,
            sources: [Path.t()],
            tests: [Path.t()]
          }
  end

  @typedoc "What `run/3` answers: each output relation's rows, and what the report needs beside them."
  @type result :: %{
          project: Project.t(),
          rows: %{String.t() => [list()]},
          consumers: [Path.t()],
          report: Path.t(),
          baseline: %{String.t() => String.t() | nil},
          baseline_path: Path.t()
        }

  # Functions something outside the code calls by name in whatever
  # module defines them: a child spec and its start, an escript's main,
  # a Mix task's run, a LiveView hook, a module plug, an error view's
  # render (named in the endpoint's configuration).
  @entries [
    child_spec: 1,
    start_link: 0,
    start_link: 1,
    start_link: 2,
    start_link: 3,
    start: 0,
    start: 2,
    main: 1,
    run: 1,
    init: 1,
    call: 2,
    on_mount: 4,
    render: 1,
    render: 2,
    # Mix asks every module of a compiled project whether it must be
    # recompiled.
    __mix_recompile__?: 0
  ]

  @doc """
  The compiled project at `root`: a Mix project (its `mix.exs`, an
  umbrella's `apps/*/mix.exs`) or a rebar3 one (its `rebar.config`, its
  apps' `src/*.app.src` at the root or under `apps/`). `:env` is the
  build to read: a Mix environment (`dev`), or a rebar3 profile
  (`default`, which `dev` stands for). Raises `ArgumentError` where the
  project has not been compiled, or is neither.
  """
  @spec project(Path.t(), keyword()) :: Project.t()
  def project(root, opts \\ []) do
    root = Path.expand(root)

    cond do
      File.regular?(Path.join(root, "mix.exs")) -> mix_project(root, opts)
      File.regular?(Path.join(root, "rebar.config")) -> rebar3_project(root, opts)
      true -> raise ArgumentError, "#{root} holds no mix.exs and no rebar.config"
    end
  end

  defp rebar3_project(root, opts) do
    profile =
      case Keyword.get(opts, :env, "dev") do
        "dev" -> "default"
        profile -> profile
      end

    app_srcs =
      Path.wildcard(Path.join(root, "src/*.app.src")) ++
        Path.wildcard(Path.join(root, "apps/*/src/*.app.src"))

    if app_srcs == [],
      do: raise(ArgumentError, "#{root} holds a rebar.config but no src/*.app.src")

    lib = Path.join([root, "_build", profile, "lib"])
    apps = Enum.map(app_srcs, &Path.basename(&1, ".app.src"))
    ebins = Enum.map(apps, &ebin!(Path.join([lib, &1, "ebin"]), "rebar3 compile"))
    texts = Enum.map(app_srcs, &File.read!/1)
    # Hex keeps a package's metadata in its .app.src (`licenses`); an
    # umbrella of apps some of which say so builds a release.
    package? = Enum.all?(texts, &Regex.match?(~r/\{\s*licenses\s*,/, &1))
    application? = not package? and Enum.any?(texts, &Regex.match?(~r/\{\s*mod\s*,/, &1))
    bases = app_srcs |> Enum.map(&(&1 |> Path.dirname() |> Path.dirname())) |> Enum.uniq()

    %Project{
      root: root,
      apps: apps,
      ebins: ebins,
      deps: Path.wildcard(Path.join([lib, "*", "ebin"])) -- ebins,
      kind: if(application?, do: :application, else: :library),
      repo: repo(root),
      sources: Enum.flat_map(bases, &dirs(&1, ~w[src include priv])) ++ dirs(root, ~w[config]),
      tests: Enum.flat_map(bases, &dirs(&1, ~w[test]))
    }
  end

  defp ebin!(ebin, compile) do
    unless File.dir?(ebin),
      do: raise(ArgumentError, "#{ebin} does not exist: compile the project (`#{compile}`) first")

    ebin
  end

  defp mix_project(root, opts) do
    env = Keyword.get(opts, :env, "dev")

    mix_files =
      Path.wildcard(Path.join(root, "mix.exs")) ++
        Path.wildcard(Path.join(root, "apps/*/mix.exs"))

    umbrella? = File.dir?(Path.join(root, "apps"))

    app_files =
      if umbrella?,
        do: Path.wildcard(Path.join(root, "apps/*/mix.exs")),
        else: [Path.join(root, "mix.exs")]

    apps =
      for file <- app_files,
          [_, app] <- [Regex.run(~r/\bapp:\s*:([a-z_0-9]+)/, File.read!(file))],
          do: app

    ebins =
      for app <- apps,
          do: ebin!(Path.join([root, "_build", env, "lib", app, "ebin"]), "mix compile")

    # A project published as a package is a library even when it starts an
    # application or builds an escript: its documented exports are for
    # code this review cannot see.
    texts = Enum.map(mix_files, &File.read!/1)
    package? = Enum.any?(texts, &Regex.match?(~r/\bpackage:\s*[\[a-z]/, &1))
    application? = not package? and Enum.any?(texts, &Regex.match?(~r/\bmod:\s*\{/, &1))
    bases = if umbrella?, do: Path.wildcard(Path.join(root, "apps/*")), else: [root]

    %Project{
      root: root,
      apps: apps,
      ebins: ebins,
      deps: Path.wildcard(Path.join([root, "_build", env, "lib", "*", "ebin"])) -- ebins,
      kind: if(application?, do: :application, else: :library),
      repo: repo(root),
      sources:
        Enum.flat_map(bases, &dirs(&1, ~w[lib src bin priv/repo])) ++
          dirs(root, ~w[config rel bin]),
      tests: Enum.flat_map(bases, &dirs(&1, ~w[test]))
    }
  end

  defp dirs(base, names),
    do: for(name <- names, dir = Path.join(base, name), File.dir?(dir), do: dir)

  # The repository's top, spelled as `root` is: git answers a symlinked
  # directory's real path, which the beams compiled under `root` do not
  # name.
  defp repo(root) do
    case System.cmd("git", ["-C", root, "rev-parse", "--show-prefix"], stderr_to_stdout: true) do
      {prefix, 0} ->
        up = prefix |> String.trim() |> Path.split() |> Enum.map(fn _ -> ".." end)
        Path.expand(Path.join([root | up]))

      _ ->
        nil
    end
  end

  @doc """
  The review's options for `project`: its configuration's `design:`
  (`Argus.Config`: `argus:` in `mix.exs`, `{argus, [...]}` in
  `rebar.config`, or `argus.config`), with `given` over it. Paths are
  read from the project's root.
  """
  @spec options(Project.t(), keyword()) :: keyword()
  def options(%Project{} = project, given \\ []) do
    {raw, origin} = config_source(project.root)
    design = if is_list(raw), do: proplist(raw, :design, []), else: []
    configured = Argus.Config.load([design: design], origin).design

    configured
    |> Map.to_list()
    |> Keyword.merge(given)
    |> Keyword.update(:consumers, nil, fn roots ->
      Enum.map(roots, &Path.expand(&1, project.root))
    end)
    |> Keyword.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp proplist(list, key, default) do
    case List.keyfind(list, key, 0) do
      {^key, value} -> value
      nil -> default
    end
  end

  # The current Mix project's configuration as Mix reads it; another's
  # from its files.
  defp config_source(root) do
    mix = Path.join(root, "mix.exs")
    current = Mix.Project.project_file()

    cond do
      current && Path.expand(current) == Path.expand(mix) ->
        ConfigSource.mix()

      File.regular?(mix) ->
        ConfigSource.mix_file(mix)

      File.regular?(Path.join(root, "rebar.config")) ->
        ConfigSource.for_project(root, :rebar3)

      true ->
        ConfigSource.for_project(root, :other)
    end
  end

  @doc """
  The design program's own inputs for `project`, as rows by relation:
  what its beams and sources say that argus's facts do not. What
  `run/3` writes beside the facts, and what the analysis hands its
  program (`Argus.Design.Analysis`). Answered with the consumers read:
  the projects whose calls into a library count as its uses.

  Options: `:kind` (`:application` or `:library`, over what the project
  says it is), `:consumers` (the projects that use it, over its
  siblings that depend on it) and `:cache` (a directory where what each
  source file says is kept for the next read, `cache_dir/1`:
  `Argus.Design.Sources.read/3`).
  """
  @spec inputs(Project.t(), keyword()) ::
          {%{String.t() => [[String.t() | integer()]]}, [Path.t()]}
  def inputs(%Project{} = project, opts \\ []) do
    opts = options(project, opts)
    project = %{project | kind: Keyword.get(opts, :kind, project.kind)}
    for path <- project.deps ++ project.ebins, do: Code.append_path(path)

    beams = read_beams(project, opts[:cache])
    program = MapSet.new(beams, & &1.module)
    project = %{project | sources: Enum.uniq(project.sources ++ compiled_dirs(project, beams))}
    sources = Sources.read(project, program, cache: opts[:cache])
    {consumers, consumed} = consumers(project, program, opts)

    rows =
      %{
        "design_entry" => for({fun, arity} <- @entries, do: [Atom.to_string(fun), arity]),
        "entry_mfa" =>
          for({m, f, a} <- sources.entries, do: [inspect(m), to_string(f), a]) ++
            for(
              %{module: m, on_load: on_load} <- beams,
              {f, a} <- on_load,
              do: [inspect(m), to_string(f), a]
            ) ++ tagged_entries(sources.tagged, beams),
        "written_over" =>
          for({m, f, a} <- sources.overridable, do: [inspect(m), to_string(f), a]),
        "source_ref" =>
          for(
            {m, f, scope} <- MapSet.union(sources.refs, consumed),
            do: [inspect(m), to_string(f), scope]
          ),
        "doctested" => doctested(sources.doctests),
        "source_hidden" => source_hidden(sources.hidden, beams),
        "template_call" => for({m, f} <- sources.template_calls, do: [inspect(m), to_string(f)]),
        "project_kind" => [[Atom.to_string(project.kind)]],
        # Ecto's changeset beside a schema; a `{via, Module, Name}`
        # registry's interface, which OTP's behaviours call by name.
        "convention_entry" => [
          ["__schema__", "changeset", 2],
          ["whereis_name", "whereis_name", 1],
          ["whereis_name", "register_name", 2],
          ["whereis_name", "unregister_name", 1],
          ["whereis_name", "send", 2]
        ],
        "stale_doc" => stale_doc_refs(sources, beams),
        "config_set" =>
          for(
            {app, key, file, line} <- Argus.Design.Config.sets(project.root),
            do: [inspect(app), inspect(key), file, line]
          ),
        "project_app" => for(app <- project.apps, do: [":" <> app]),
        "compile_env_read" =>
          for(
            {app, key} <- Argus.Design.Config.compile_env(project.ebins),
            do: [inspect(app), inspect(key)]
          )
      }
      |> Map.merge(by_name(beams, sources))
      |> Map.merge(from_beams(project, beams, program))

    {rows, consumers}
  end

  @doc """
  Where the project's build keeps what `inputs/2` read of its sources
  (`:cache`): beside the build's `lib`, so a clean build clears it.
  """
  @spec cache_dir(Project.t()) :: Path.t()
  def cache_dir(%Project{ebins: [ebin | _]}), do: Path.expand("../../../argus_design", ebin)

  @doc """
  Extracts the project's facts into `out/facts`, writes the design
  inputs beside them (`inputs/2`), solves `Argus.Design.Rules`, and
  writes `out/report.md`. Takes `inputs/2`'s options, and `:reuse`:
  read `out/facts` as an earlier run left it rather than extracting
  again.
  """
  @spec run(Project.t(), Path.t(), keyword()) :: result()
  def run(%Project{} = project, out, opts \\ []) do
    opts = options(project, opts)
    project = %{project | kind: Keyword.get(opts, :kind, project.kind)}
    out = Path.expand(out)
    facts = Path.join(out, "facts")
    File.mkdir_p!(out)
    extract_unless_fresh(project, facts, opts[:reuse])

    {inputs, consumers} = inputs(project, opts)

    for {relation, rows} <- inputs do
      body = Enum.map_join(rows, "", fn row -> Enum.join(row, "\t") <> "\n" end)
      File.write!(Path.join(facts, "#{relation}.facts"), body)
    end

    {:ok, rows} =
      Argus.FlowLog.solve(Argus.Design.Rules, {:facts, facts}, timeout: :infinity)

    report = Path.join(out, "report.md")
    baseline = Path.expand(opts[:baseline] || Ratchet.default_path(), project.root)

    result = %{
      project: project,
      rows: rows,
      consumers: consumers,
      report: report,
      baseline: Ratchet.entries(baseline),
      baseline_path: baseline
    }

    File.write!(report, Argus.Design.Report.render(result))

    File.write!(
      Path.join(out, "results.etf"),
      :erlang.term_to_binary(Map.delete(result, :project))
    )

    result
  end

  # The facts of an earlier run are read again where they are of the
  # same beams by the same argus (`:reuse` reads them whatever).
  defp extract_unless_fresh(project, facts, reuse?) do
    stamp = Path.join(facts, ".beams")
    digest = beams_digest(project)
    have? = File.exists?(Path.join(facts, "function_def.facts"))

    cond do
      have? and reuse? ->
        :ok

      have? and File.read(stamp) == {:ok, digest} ->
        :ok

      true ->
        extract!(project, facts)
        File.write!(stamp, digest)
    end
  end

  defp beams_digest(project) do
    beams =
      for ebin <- project.ebins,
          path <- ebin |> Path.join("*.beam") |> Path.wildcard() |> Enum.sort(),
          do: {Path.basename(path), :erlang.md5(File.read!(path))}

    version = Application.spec(:argus_beam, :vsn)
    Base.encode16(:crypto.hash(:sha256, :erlang.term_to_binary({version, beams})))
  end

  defp extract!(project, facts) do
    beams = Enum.flat_map(project.ebins, &Path.wildcard(Path.join(&1, "*.beam")))

    case Argus.FactsDir.extract(beams, Argus.Analysis.Catalog.names(), timeout: :infinity) do
      {:ok, dir} ->
        try do
          File.rm_rf!(facts)
          File.cp_r!(dir, facts)
        after
          File.rm_rf(Path.dirname(dir))
        end

      {:error, reason} ->
        raise "argus: extracting #{project.root}'s facts failed: #{inspect(reason)}"
    end
  end

  # ---------------------------------------------------------------------------
  # Beams
  # ---------------------------------------------------------------------------

  # Each program module's source, the behaviours it declares, the
  # functions it defines (`exports` and `locals`, a macro as `MACRO-`),
  # and the remote functions its code takes as values (an external fun,
  # an `{M, :f, args}` tuple).
  #
  # With a cache, each beam's is kept by its bytes (and this module's
  # code), and a beam whose bytes are the same is not read again.
  defp read_beams(project, cache) do
    file = cache && Path.join(cache, "beams-#{digest(project.root)}.etf")
    key = __MODULE__.module_info(:md5)
    kept = kept(file, key)

    read =
      for ebin <- project.ebins, path <- Path.wildcard(Path.join(ebin, "*.beam")) do
        binary = File.read!(path)
        digest = :crypto.hash(:sha256, binary)

        case kept do
          %{^path => {^digest, beam}} -> {path, digest, beam}
          _ -> {path, digest, read_beam(path, binary)}
        end
      end

    keep(file, key, Map.new(read, fn {path, digest, beam} -> {path, {digest, beam}} end))
    Enum.map(read, &elem(&1, 2))
  end

  defp digest(term),
    do: Base.url_encode64(:crypto.hash(:sha256, :erlang.term_to_binary(term)), padding: false)

  defp kept(nil, _key), do: %{}

  defp kept(file, key) do
    with {:ok, binary} <- File.read(file),
         {^key, kept} <- :erlang.binary_to_term(binary) do
      kept
    else
      _ -> %{}
    end
  rescue
    # Another version's cache, or a torn write: read again.
    ArgumentError -> %{}
  end

  defp keep(nil, _key, _kept), do: :ok

  defp keep(file, key, kept) do
    File.mkdir_p!(Path.dirname(file))
    File.write!(file <> ".tmp", :erlang.term_to_binary({key, kept}))
    File.rename!(file <> ".tmp", file)
  end

  defp read_beam(path, binary) do
    {:ok, {module, chunks}} =
      :beam_lib.chunks(binary, [:compile_info, :attributes, :exports, :locals], [
        :allow_missing_chunks
      ])

    # BeamSpy reads a beam another OTP wrote types for, which
    # `:beam_disasm` alone cannot.
    {:ok, %{functions: code}} = BeamSpy.BeamFile.disassemble(path)
    attributes = chunk(chunks, :attributes)

    %{
      module: module,
      source: to_string(Keyword.get(chunk(chunks, :compile_info), :source, ~c"")),
      behaviours:
        List.flatten(
          Keyword.get_values(attributes, :behaviour) ++
            Keyword.get_values(attributes, :behavior)
        ),
      exports: chunk(chunks, :exports),
      locals: chunk(chunks, :locals),
      funs: Enum.uniq(literals(code, [])),
      # `@on_load`: the compiler marks the function with the
      # instruction, and the loader calls it.
      on_load: for({:function, f, a, _, code} <- code, :on_load in code, do: {f, a})
    }
  end

  defp chunk(chunks, name) do
    case Keyword.get(chunks, name) do
      {:missing_chunk, _} -> []
      nil -> []
      value -> List.flatten(List.wrap(value))
    end
  end

  # A literal's remote functions: an external fun, an `{M, :f, args}`
  # tuple.
  defp literals(term, funs) when is_function(term) do
    case Function.info(term, :type) do
      {:type, :external} ->
        info = Function.info(term)
        [{info[:module], info[:name], info[:arity]} | funs]

      _local ->
        funs
    end
  end

  defp literals({m, f, args}, funs)
       when is_atom(m) and not is_nil(m) and is_atom(f) and is_list(args),
       do: Enum.reduce(args, [{m, f, length(args)} | funs], &literals/2)

  defp literals(term, acc) when is_tuple(term),
    do: term |> Tuple.to_list() |> Enum.reduce(acc, &literals/2)

  defp literals(term, acc) when is_list(term), do: Enum.reduce(term, acc, &literals/2)

  defp literals(_term, acc), do: acc

  # ---------------------------------------------------------------------------
  # Inputs
  # ---------------------------------------------------------------------------

  # What the beams and the loaded modules say of what is called by name:
  # the callbacks of the behaviours the program declares or defines, a
  # route's action, an ExMachina factory, a template a controller
  # renders, any function of a module applied by a computed name or
  # handed to a plug, and a function of the name a call through a module
  # held in a value may reach.
  defp by_name(beams, sources) do
    behaviours =
      Enum.uniq(
        Enum.flat_map(beams, & &1.behaviours) ++
          for(%{module: m, exports: e} <- beams, {:behaviour_info, 1} in e, do: m)
      )

    callbacks =
      for behaviour <- behaviours,
          Code.ensure_loaded?(behaviour),
          function_exported?(behaviour, :behaviour_info, 1),
          {fun, arity} <- behaviour.behaviour_info(:callbacks),
          uniq: true,
          do: [inspect(behaviour), Atom.to_string(fun), arity]

    # A router is known by its exports: loading every module to ask it
    # cost most of a warm read.
    routes =
      for %{module: module, exports: exports} <- beams,
          {:__routes__, 0} in exports,
          Code.ensure_loaded?(module),
          route <- module.__routes__(),
          is_atom(route.plug_opts),
          uniq: true,
          do: [inspect(route.plug), Atom.to_string(route.plug_opts)]

    exports =
      for %{module: m, exports: e} <- beams, {f, a} <- e, do: {inspect(m), to_string(f), a}

    # ExMachina builds `insert(:episode)` with `episode_factory/0`, in a
    # module its `use` gave `build/2` and `build_list/3`.
    factories =
      for %{module: m, exports: e} <- beams,
          {:build, 2} in e and {:build_list, 3} in e,
          {f, 0} <- e,
          String.ends_with?(Atom.to_string(f), "_factory"),
          do: [inspect(m), Atom.to_string(f)]

    rendered = MapSet.new(sources.rendered, &Atom.to_string/1)

    templates =
      for {mod, fun, 1} <- exports,
          MapSet.member?(rendered, fun),
          String.ends_with?(mod, ["JSON", "HTML", "View", "XML"]),
          uniq: true,
          do: [mod, fun]

    applied =
      for module when is_atom(module) <- sources.self_applied,
          into: MapSet.new(),
          do: inspect(module)

    spelled =
      for {module, pattern} <- sources.self_applied,
          do: {inspect(module), Regex.compile!(pattern)}

    self_applied =
      for {mod, fun, _} <- exports,
          MapSet.member?(applied, mod) or
            Enum.any?(spelled, fn {m, pattern} -> m == mod and Regex.match?(pattern, fun) end),
          uniq: true,
          do: [mod, fun]

    dynamic =
      MapSet.new(sources.dynamic, fn {fun, arity, scope} ->
        {Atom.to_string(fun), arity, scope}
      end)

    # A call through a value names each export of its name and arity; one
    # whose arity it does not show (`apply(mod, :f, args)`), each of the
    # name.
    dynamic_refs =
      for {mod, fun, arity} <- exports,
          scope <- ["lib", "test"],
          Enum.any?([nil, arity], &MapSet.member?(dynamic, {fun, &1, scope})),
          uniq: true,
          do: [mod, fun, scope]

    %{
      "design_callback" => callbacks,
      "entry_name" => routes ++ factories ++ templates ++ self_applied,
      "dynamic_ref" => dynamic_refs
    }
  end

  # What the beams and their source files say: the program's functions
  # taken as values, where each module is written, and which of those
  # files are generated or tests.
  defp from_beams(project, beams, program) do
    files = files(project, beams)

    %{
      "taken_mfa" =>
        for(
          beam <- beams,
          {m, f, a} <- beam.funs,
          MapSet.member?(program, m),
          uniq: true,
          do: [inspect(m), Atom.to_string(f), a]
        ),
      "module_file" => for({module, file} <- files, do: [inspect(module), file]),
      "test_module" =>
        for(
          {module, file} <- files,
          String.starts_with?(file, "test/") or String.contains?(file, "/test/"),
          do: [inspect(module)]
        ),
      "generated_file" =>
        for(
          {_module, file} <- Enum.uniq_by(files, &elem(&1, 1)),
          generated?(Path.join(project.repo || project.root, file)),
          do: [file]
        )
    }
  end

  # The functions the docs name that no module defines: a reference left
  # behind by a rename or a deletion. An unqualified one (`get/2`) is
  # read against its module, the modules its doc names and its imports,
  # and counts only where its module defines the name at another arity.
  defp stale_doc_refs(sources, beams) do
    defined =
      for %{module: m, exports: e, locals: l} <- beams,
          {name, arity} <- e ++ l,
          into: MapSet.new() do
        case Atom.to_string(name) do
          "MACRO-" <> macro -> {m, macro, arity - 1}
          name -> {m, name, arity}
        end
      end

    arities = Enum.group_by(defined, fn {mod, name, _} -> {mod, name} end, &elem(&1, 2))

    callbacks =
      for %{module: m, exports: e} <- beams,
          {:behaviour_info, 1} in e,
          Code.ensure_loaded?(m),
          callback <- m.behaviour_info(:callbacks),
          into: MapSet.new(),
          do: callback

    known = %{defined: defined, arities: arities, callbacks: callbacks}

    for {from, module, fun, arity, _also} = ref <- sources.doc_refs,
        stale?(ref, known),
        uniq: true do
      name = Atom.to_string(fun)
      others = arities |> Map.get({module, name}, []) |> Enum.uniq() |> Enum.sort()
      exists = Enum.map_join(others, ", ", &"#{name}/#{&1}")
      where = if is_binary(from), do: from, else: inspect(from)

      spelled =
        case inspect(module) do
          ":" <> erlang -> "#{erlang}:#{name}"
          elixir -> "#{elixir}.#{name}"
        end

      [where, "#{spelled}#{if arity, do: "/#{arity}"}", exists]
    end
  end

  # Whether a doc's reference names nothing. Qualified (`also` is nil),
  # it names a function no module defines; unqualified, also one its
  # module has at another arity, that none of the doc's other modules or
  # imports defines, and that is no callback any of the program's
  # behaviours declares (`operator_overloads/0` of `Ash.Type`). A type or
  # a callback of its module's docs is no function to be missing.
  defp stale?({_from, module, fun, arity, also}, known) do
    name = Atom.to_string(fun)
    has? = &defines?(known.defined, &1, &2, &3)
    named? = Map.has_key?(known.arities, {module, name})

    missing? =
      if is_nil(arity),
        do: not named? and not loaded_name?(module, fun),
        else: not has?.(module, name, arity)

    unqualified_stale? =
      is_nil(also) or
        (named? and not Enum.any?(also, &has?.(&1, name, arity)) and
           not MapSet.member?(known.callbacks, {fun, arity}))

    missing? and unqualified_stale? and not callback?(module, fun, arity) and
      not documented_kind?(module, fun, arity)
  end

  # A module of the program defines it as its beam says; any other, as
  # it is loaded.
  defp defines?(defined, module, name, arity) do
    MapSet.member?(defined, {module, name, arity}) or
      (Code.ensure_loaded?(module) and
         (function_exported?(module, String.to_atom(name), arity) or
            macro_exported?(module, String.to_atom(name), arity)))
  end

  defp loaded_name?(module, fun) do
    Code.ensure_loaded?(module) and
      Enum.any?(module.__info__(:functions) ++ module.__info__(:macros), &(elem(&1, 0) == fun))
  rescue
    UndefinedFunctionError -> false
  end

  # A behaviour's docs name its callbacks, often without the `c:` prefix.
  defp callback?(module, fun, arity) do
    Code.ensure_loaded?(module) and function_exported?(module, :behaviour_info, 1) and
      {fun, arity} in module.behaviour_info(:callbacks)
  end

  # The callbacks of a behaviour a module is started as, or tags a tuple
  # with (`{cowboy_rest, Req, State}` from a handler's `init/2`), that the
  # module exports: the behaviour's code calls them. `sys` calls a
  # process's system callbacks.
  @sys_callbacks [
    system_continue: 3,
    system_terminate: 4,
    system_code_change: 4,
    system_get_state: 1,
    system_replace_state: 2,
    format_status: 2
  ]

  defp tagged_entries(tagged, beams) do
    exports = Map.new(beams, &{&1.module, MapSet.new(&1.exports)})

    # Most tags are no module (`next_state`, `reply`): each is looked up once.
    callbacks =
      tagged |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Map.new(&{&1, behaviour_callbacks(&1)})

    for {module, behaviour} <- tagged,
        exported = Map.get(exports, module, MapSet.new()),
        callback <- Map.fetch!(callbacks, behaviour),
        MapSet.member?(exported, callback),
        uniq: true,
        do: [inspect(module), Atom.to_string(elem(callback, 0)), elem(callback, 1)]
  end

  defp behaviour_callbacks(:sys), do: @sys_callbacks

  defp behaviour_callbacks(behaviour) do
    if Code.ensure_loaded?(behaviour) and function_exported?(behaviour, :behaviour_info, 1),
      do: behaviour.behaviour_info(:callbacks),
      else: []
  end

  # A type, a callback or a macro callback of its module's docs: what an
  # ExDoc reference (`Mod.t/0`) may name besides a function.
  defp documented_kind?(module, fun, arity) do
    case Code.fetch_docs(module) do
      {:docs_v1, _, _, _, _, _, docs} ->
        Enum.any?(docs, fn {{kind, name, a}, _, _, _, _} ->
          kind in [:type, :opaque, :callback, :macrocallback] and name == fun and
            (is_nil(arity) or a == arity)
        end)

      _ ->
        false
    end
  end

  # The directories the build compiled code from beyond the usual ones
  # (`dev/`, `support/` in `lib`'s place): where a beam says its source
  # is, outside the tests and the dependencies.
  defp compiled_dirs(project, beams) do
    for %{source: source} <- beams,
        source != "",
        relative = Path.relative_to(source, project.root),
        Path.type(relative) == :relative,
        [top | _] = Path.split(relative),
        top not in ~w[test deps _build],
        dir = Path.join(project.root, top),
        File.dir?(dir),
        uniq: true,
        do: dir
  end

  # The projects that use this one, and what their code names of it: a
  # library's exports are for them. `:consumers` names them; without it,
  # the projects beside this one whose mix.exs depends on one of its apps.
  defp consumers(%Project{} = project, program, opts) do
    roots =
      case Keyword.fetch(opts, :consumers) do
        {:ok, roots} -> roots
        :error -> sibling_consumers(project)
      end

    consumed =
      for root <- roots,
          consumer = %Project{
            project
            | root: root,
              repo: nil,
              sources:
                Enum.flat_map(
                  [root | Path.wildcard(Path.join(root, "apps/*"))],
                  &dirs(&1, ~w[lib src])
                ),
              tests: []
          },
          {module, fun, _scope} <- Sources.read(consumer, program, cache: opts[:cache]).refs,
          into: MapSet.new(),
          do: {module, fun, "lib"}

    {roots, consumed}
  end

  defp sibling_consumers(project) do
    # By one of its apps' names, or by a path to it under any name (gloss
    # names argus `:panoptes`).
    apps = Enum.map_join(project.apps, "|", &Regex.escape/1)
    dir = Regex.escape(Path.basename(project.root))
    depends = ~r/\{:(#{apps})\s*,|path:\s*"\.\.\/#{dir}"/

    # rebar3 writes a dependency `{app, "1.0"}`.
    rebar = ~r/\{\s*(#{apps})\s*,/

    siblings = Path.wildcard(Path.join([Path.dirname(project.root), "*"]))

    for root <- siblings,
        root != project.root,
        depends?(Path.join(root, "mix.exs"), depends) or
          depends?(Path.join(root, "rebar.config"), rebar),
        do: root
  end

  defp depends?(file, pattern) do
    case File.read(file) do
      {:ok, text} -> Regex.match?(pattern, text)
      {:error, _} -> false
    end
  end

  # The exports an Erlang source keeps out of its docs: a function's, or
  # a module's every one.
  defp source_hidden(hidden, beams) do
    for %{module: m, exports: exports} <- beams,
        {f, a} <- exports,
        f != :module_info,
        MapSet.member?(hidden, m) or MapSet.member?(hidden, {m, f, a}),
        do: [inspect(m), Atom.to_string(f), a]
  end

  # The functions whose doc examples a test runs (`doctest Mod`): read
  # from the docs each module was compiled with.
  defp doctested(doctests) do
    for {module, only, except} <- doctests,
        {:docs_v1, _, _, _, _, _, docs} <- [Code.fetch_docs(module)],
        {{kind, name, arity}, _, _, %{"en" => text}, _} <- docs,
        kind in [:function, :macro],
        String.contains?(text, "iex>"),
        only == :all or {name, arity} in only,
        {name, arity} not in except,
        uniq: true,
        do: [inspect(module), Atom.to_string(name), arity]
  end

  # Each module's source file, relative to the repository.
  defp files(project, beams) do
    base = project.repo || project.root

    for %{module: module, source: source} <- beams,
        source != "",
        do: {module, Path.relative_to(source, base)}
  end

  defp generated?(path) do
    # A parser yecc, leex or neotoma writes beside its grammar.
    grammar? = Enum.any?(~w[.yrl .xrl .peg], &File.regular?(Path.rootname(path) <> &1))

    grammar? or written_generated?(path)
  end

  defp written_generated?(path) do
    case File.read(path) do
      {:ok, text} ->
        head = text |> String.split("\n") |> Enum.take(12) |> Enum.join("\n")

        Regex.match?(~r/GENERATED/, head) or
          Regex.match?(
            ~r/do not edit|auto-?generated|(file|module|code) (was|is) generated|should not be (modified|edited)/i,
            head
          )

      _ ->
        false
    end
  end
end
