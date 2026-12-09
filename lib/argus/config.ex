defmodule Argus.Config do
  @moduledoc """
  A project's argus configuration, validated loudly, wherever it was
  written.

  One validator (`load/2`) reads every source (`Argus.Config.Source`):

  | Project | Where |
  |---|---|
  | Mix | `argus:` in `mix.exs`'s `project/0` |
  | rebar3 | `{argus, [...]}` in `rebar.config` (consulted, never evaluated) |
  | Gleam, erlang.mk, bare beams | `argus.config`, a file of Erlang terms |

  In Elixir:

      def project do
        [
          compilers: Mix.compilers() ++ [:argus],
          argus: [
            analyses: [:coupling, :mailbox],
            severity: [mailbox: :error],
            ignore: [
              modules: [~r/^MyApp\\.Gen/],
              files: ["lib/legacy/**"],
              findings: [{:shutdown, MyApp.Writer}, {:races, {MyApp.Reading, :retry, 2}}]
            ],
            include_deps: false,
            fail_on: :error,
            engine: :warn,
            store: "_build/argus"
          ]
        ]
      end

  In Erlang terms (`rebar.config`, or `argus.config` without the outer
  tuple — a list, or one `{Key, Value}` term per key):

      {argus, [
          {analyses, [coupling, mailbox]},
          {severity, [{mailbox, error}]},
          {ignore, [{modules, [my_gen, "^my_app_gen_"]}, {files, ["src/legacy/**"]},
                    {findings, [{shutdown, my_writer}, {races, {my_reading, retry, 2}}]}]}
      ]}.

  Every key is optional. `analyses` defaults to argus's `:default` set,
  which brings the design review's default kinds besides its members
  (`Argus.Design.Analysis`); a name is validated against the
  registry, so a typo stops the run instead of silently analyzing
  nothing. A named set (`:all`, `:default`, `:otp`, `:security`,
  `:effects`) stands for its members. Findings report under their
  analysis's code (`[argus.mailbox]`).

  An analysis of a package's own stands in `analyses:` as its module,
  alone or with rows for its program's inputs
  (`Argus.Analysis.Packaged`):

      argus: [analyses: [:default, MyApp.Analyses.Wide]]
      argus: [analyses: [:default, {MyApp.Analyses.Wide, inputs: %{at_least: [[3]]}}]]

  and a package as its module, once, with its options as the package
  words them (`Argus.Package`):

      argus: [analyses: [:default, {MyPkg, unsupported_types: [:c128]}]]

  which stands for the package's analysis modules, each given the rows
  the options mean. A module may report under several names
  (`c:Argus.Analysis.analyses/1`), some of which run only when asked
  for: each is known by its name to `severity:`, `ignore:`, `mix argus
  NAME`, `--all` and `--list`, and runs on every run once it is named
  beside the package (`analyses: [:default, MyPkg, :backend]`). The
  module's own name stands for all its names, as a set's does for its
  members. One module is one program: two entries that give it
  different rows or options are an error, not two solves.

  It is run, reported and failed on as argus's own are, under its own
  name (`[argus.wide]`), which `severity:`, `ignore: [findings: ...]`
  and `mix argus wide` take. Its module is loaded where the run is made,
  so this is for a Mix project, whose dependencies the `:argus` compiler
  and `mix argus` run beside; the `argus` escript holds argus's code
  alone and knows no such module.

  Severity overrides are keyed the same way: an analysis or a set (each
  member takes the severity); later entries win. `ignore: [modules: ...]`
  takes module names and regexes (in Erlang terms, a string is a regex),
  matched against a module's name (`MyApp.Gen`, `my_app_gen`) — ignored
  modules are never extracted; `ignore: [files: ...]` takes globs over
  the paths findings are reported at — the findings in those files are
  left out, while their facts still feed every analysis. `ignore:
  [findings: ...]` leaves out one analysis's findings in a module
  (`{:shutdown, MyApp.Writer}`) or a function (`{:races, {MyApp.Reading,
  :retry, 2}}`), its analysis named as `severity:` names it (a set stands
  for its members): the finding someone looked at and kept, without
  hiding the rest of the module's. The module and the function are the
  ones the finding is reported in, its first frame, which every
  finding's help names (`ignore_hint/2`); an entry that matches no
  finding of an analysis the run reported is a warning
  (`Argus.Report.Notice`).

  Every key, at every level, is validated: an invalid entry raises
  `Argus.ConfigError` naming where it is (in its source's own syntax),
  what was expected, and the valid name it most resembles. A finding's
  relation written where its analysis goes (`:registry_race`) names the
  analysis that reports it.

  `fail_on:` is the severity at or above which a finding fails the run:
  `:error` (the default) or `:warning`. The `:argus` Mix compiler fails
  the build on it. A run that reports once (`mix argus`, the `argus`
  escript, `rebar3 argus`) exits with status 1 on it where the
  configuration writes the key, and `--fail-on` on the command line
  says otherwise for one run; where the key is not written, such a run
  reports every finding and gates only on what its command line asks
  (`--fail-on`, `--fail-above`).

  `engine:` says what the `:argus` Mix compiler makes of a machine that
  has no engine to run the analyses in (no Rust, or one too old, where
  there is no prebuilt engine; a build or a download of the engines
  that failed; `Argus.FlowLog.Toolchain`): `:warn` (the default) is one
  warning, and the build passes without argus's findings; `:require` is
  an error, and the build fails. The setting is the compiler's alone: a
  run that was asked for the findings (`mix argus`, the `argus`
  escript, `rebar3 argus`) has none to give without an engine, and ends
  with exit status 3 whatever `engine:` says.
  `store:` names the blob store the project's runs keep their facts,
  solves and written programs in: a directory, taken from the project's
  root when it is relative. Without it a run uses the one every project
  of the user shares (`$ARGUS_CACHE_DIR`, else `store` under `$ARGUS_HOME`:
  `Argus.Store.root/0`). "What a run writes, and where" in `Argus`
  says what else a run writes.

  `design:` sets the design review's options (`mix argus.design`,
  `Argus.Design`), each optional:

      argus: [
        design: [
          baseline: ".argus/design.baseline",
          consumers: ["../my_app_web", "../my_cli"],
          kind: :application
        ]
      ]

  `baseline:` is the file the review's ratchet holds findings in, from
  the project's root. `consumers:` are the roots of projects that use
  this one, whose calls of it are uses (without it, the projects beside
  this one that depend on it). `kind:` says whether the project is an `:application`, whose every
  export is its own to take back, or a `:library`, whose documented
  exports are for code the review cannot see; without it, a project
  published as a package is a library.

  `priors:` asks a model questions the bytecode cannot answer and gives
  the analyses the answers as facts (`t:priors/0`): `:off` (the
  default) asks nothing, `:cached_only` reads the answers a run before
  kept, and `:live` asks the service, which needs its key
  (`TYPESAFE_API_KEY`, `Argus.Env`) and the network.
  """

  alias Argus.Analysis.Packaged
  alias Argus.Analysis.Selection
  alias Argus.ConfigError

  @enforce_keys [
    :analyses,
    :severity,
    :ignore_modules,
    :ignore_files,
    :ignore_findings,
    :include_deps,
    :fail_on,
    :engine,
    :priors,
    :origin
  ]
  defstruct @enforce_keys ++ [packaged: %{}, store: nil, fail_on_set?: false, design: %{}]

  @typedoc """
  An `ignore: [findings: ...]` entry: as written (`entry`), and the
  analyses its name stands for (a set, its members) with the module or
  function their findings are left out in.
  """
  @type ignored_finding :: %{
          entry: {atom(), module() | mfa()},
          analyses: [atom()],
          target: module() | mfa()
        }

  @typedoc """
  `priors:` — `:off` (default), `:cached_only` or `:live`, or a keyword
  with `mode:` and `Argus.Priors` options (`cassette:` a JSONL file
  imported into the cache first, `cache_dir:`, `model:`, `oracle:`,
  `batch_size:`). See `Argus.Graph.Priors`.
  """
  @type priors :: %{mode: :off | :cached_only | :live, opts: keyword()}

  @typedoc """
  `design:` — the design review's options, each present only where it
  was written (`Argus.Design`): the baseline's path, the roots of the
  projects that use this one, and the project's kind.
  """
  @type design :: %{
          optional(:baseline) => Path.t(),
          optional(:consumers) => [Path.t()],
          optional(:kind) => :application | :library
        }

  @typedoc """
  The analysis modules of packages' own a configuration knows, each by
  its own name (`c:Argus.Analysis.name/0`): how a run takes it, and the
  names it reports under with what `mix argus --list` shows beside each.
  """
  @type packaged :: %{
          optional(atom()) => %{
            spec: Argus.Analysis.packaged(),
            names: [%{name: atom(), doc: String.t(), default: boolean()}]
          }
        }

  @type t :: %__MODULE__{
          analyses: [atom()],
          # Every analysis module of a package's own the configuration
          # knows, with the names it reports under: those the
          # configuration runs (`analyses`) and those offered besides.
          packaged: packaged(),
          severity: %{optional(atom()) => :error | :warning | :info},
          ignore_modules: [Regex.t() | module()],
          ignore_files: [String.t()],
          ignore_findings: [ignored_finding()],
          include_deps: boolean(),
          fail_on: :error | :warning,
          # Whether the source wrote `fail_on:`, which a run that reports
          # once (`mix argus`, the escript) gates on only then.
          fail_on_set?: boolean(),
          engine: :warn | :require,
          store: Path.t() | nil,
          priors: priors(),
          design: design(),
          origin: origin()
        }

  @typedoc """
  Where a configuration was written: a keyword handed in (`:inline`),
  the command line (`:cli`), a Mix project (its `mix.exs`), a
  `rebar.config`, or an `argus.config` of Erlang terms. It decides how
  an error spells the entry it points at.
  """
  @type origin :: :inline | :cli | {:mix, Path.t()} | {:rebar3, Path.t()} | {:file, Path.t()}

  @severities [:error, :warning, :info]
  @keys [
    :analyses,
    :severity,
    :ignore,
    :include_deps,
    :fail_on,
    :engine,
    :store,
    :priors,
    :design
  ]
  @design_keys [:baseline, :consumers, :kind]
  @ignore_keys [:modules, :files, :findings]

  # Keys the rebar3 plugin reads from `{argus_plugin, [...]}`: written
  # under `{argus, [...]}`, they are in the wrong tuple.
  @plugin_keys [:escript, :version]

  @doc """
  Loads and validates the current Mix project's `argus:` keyword
  (`Argus.Config.Source.mix/0`).
  """
  @spec load() :: t()
  def load do
    {raw, origin} = Argus.Config.Source.mix()
    load(raw, origin)
  end

  @doc """
  Validates a raw configuration — a keyword list, or its Erlang-term
  spelling (a proplist, strings as charlists) — into a config. Raises
  `Argus.ConfigError` naming the offending entry, what was expected
  there, and the closest valid name when it looks like a typo.
  """
  @spec load(keyword() | term(), origin()) :: t()
  def load(raw, origin \\ :inline) do
    ctx = ConfigError.context(origin)
    raw = keyword!(ctx, [], raw, "config must be a keyword list")
    unknown_keys(ctx, [], raw, @keys)

    ignore =
      keyword!(ctx, [:ignore], Keyword.get(raw, :ignore, []), "ignore must be a keyword list")

    unknown_keys(ctx, [:ignore], ignore, @ignore_keys)

    # The analysis modules of packages' own the configuration names,
    # with every name each reports under, whichever of them it runs
    # when none is named: names `severity:` and `ignore:` take too.
    %Selection{analyses: analyses, packaged: packaged} =
      select!(ctx, Keyword.get(raw, :analyses, [:default]), %{})

    %__MODULE__{
      analyses: analyses,
      packaged: packaged,
      severity: severity!(ctx, Keyword.get(raw, :severity, []), packaged),
      ignore_modules: ignore_modules!(ctx, Keyword.get(ignore, :modules, [])),
      ignore_files: ignore_files!(ctx, Keyword.get(ignore, :files, [])),
      ignore_findings: ignore_findings!(ctx, Keyword.get(ignore, :findings, []), packaged),
      include_deps: boolean!(ctx, :include_deps, Keyword.get(raw, :include_deps, false)),
      fail_on: enum!(ctx, [:fail_on], Keyword.get(raw, :fail_on, :error), [:error, :warning]),
      fail_on_set?: Keyword.has_key?(raw, :fail_on),
      engine: enum!(ctx, [:engine], Keyword.get(raw, :engine, :warn), [:warn, :require]),
      store: store!(ctx, Keyword.get(raw, :store)),
      priors: priors!(ctx, Keyword.get(raw, :priors, :off)),
      design: design!(ctx, Keyword.get(raw, :design, [])),
      origin: origin
    }
  end

  @doc """
  How to leave out `finding`'s analysis's findings in the function it is
  reported in (the one a fun or a comprehension is written in), else its
  module, spelled as `config` was written: the
  `ignore: [findings: ...]` entry to add, and what it leaves out. Nil
  for a finding reported in no module.

      iex> config = Argus.Config.load([])
      iex> finding = %{analysis: :shutdown, module: MyApp.Writer, mfa: {MyApp.Writer, :run, 2}}
      iex> Argus.Config.ignore_hint(config, finding)
      "to ignore it, add {:shutdown, {MyApp.Writer, :run, 2}} to argus's ignore: [findings: [...]]; " <>
        "that leaves out every shutdown finding in MyApp.Writer.run/2"

      iex> config = Argus.Config.load([], {:rebar3, "rebar.config"})
      iex> finding = %{analysis: :races, module: :my_reading, mfa: nil}
      iex> Argus.Config.ignore_hint(config, finding)
      "to ignore it, add {races,my_reading} to argus's {ignore, [{findings, [...]}]}; " <>
        "that leaves out every races finding in my_reading"
  """
  @spec ignore_hint(t(), %{analysis: atom(), module: module() | nil, mfa: mfa() | nil}) ::
          String.t() | nil
  def ignore_hint(%__MODULE__{} = config, %{analysis: analysis} = finding) do
    ctx = ConfigError.context(config.origin)

    case ignore_target(finding) do
      nil ->
        nil

      target ->
        under =
          if ctx.erlang?,
            do: "{ignore, [{findings, [...]}]}",
            else: "ignore: [findings: [...]]"

        "to ignore it, add #{show(ctx, {analysis, target})} to argus's #{under}; " <>
          "that leaves out every #{analysis} finding in #{show_target(ctx, target)}"
    end
  end

  defp ignore_target(%{mfa: {module, _, _} = mfa}) do
    case enclosing(mfa) do
      {name, arity} ->
        try do
          {module, String.to_existing_atom(name), arity}
        rescue
          ArgumentError -> mfa
        end

      nil ->
        mfa
    end
  end

  defp ignore_target(%{module: module}) when is_atom(module) and module != nil, do: module
  defp ignore_target(_finding), do: nil

  defp show_target(%{erlang?: false}, {m, f, a}), do: Exception.format_mfa(m, f, a)
  defp show_target(%{erlang?: true} = ctx, {m, f, a}), do: "#{show(ctx, m)}:#{show(ctx, f)}/#{a}"
  defp show_target(ctx, module), do: if(ctx.erlang?, do: show(ctx, module), else: inspect(module))

  @doc """
  Whether `config` leaves out `finding` (`ignore: [findings: ...]`): an
  entry names its analysis and the function it is reported in (or the
  one a fun or a comprehension is written in), or its module.
  """
  @spec ignores_finding?(t(), %{analysis: atom(), module: module() | nil, mfa: mfa() | nil}) ::
          boolean()
  def ignores_finding?(%__MODULE__{ignore_findings: entries}, finding),
    do: Enum.any?(entries, &ignore_matches?(&1, finding))

  @doc "Whether one `ignore: [findings: ...]` entry matches `finding`."
  @spec ignore_matches?(ignored_finding(), %{
          analysis: atom(),
          module: module() | nil,
          mfa: mfa() | nil
        }) ::
          boolean()
  def ignore_matches?(%{analyses: analyses, target: target}, finding) do
    finding.analysis in analyses and
      case {target, finding.mfa} do
        {{_, _, _}, {_, _, _} = mfa} -> target == mfa or within?(target, mfa)
        {{_, _, _}, nil} -> false
        {module, _} -> module == finding.module
      end
  end

  defp within?({module, function, arity}, {module, _, _} = mfa),
    do: enclosing(mfa) == {Atom.to_string(function), arity}

  defp within?(_target, _mfa), do: false

  # A function the compiler makes of a fun or a comprehension
  # (`-run/1-fun-0-`) is named after the one it is written in, which is
  # the function someone ignoring its findings names: that one's name
  # and arity, else nil.
  defp enclosing({_module, function, _arity}) do
    case Regex.run(~r{^-(.+)/(\d+)-[a-z]+[-$]}, Atom.to_string(function)) do
      [_, name, parent] -> {name, String.to_integer(parent)}
      nil -> nil
    end
  end

  @doc """
  The analyses `names` select — concerns and sets, validated as
  `analyses:` is — for a caller that names them apart from the rest of
  the configuration (the command line). `packaged` is the analysis
  modules of packages' own a configuration names (`t:t/0`'s
  `packaged`), each selectable by the names it reports under.
  """
  @spec analyses([atom()], origin(), packaged()) :: [atom()]
  def analyses(names, origin \\ :cli, packaged \\ %{}),
    do: select!(ConfigError.context(origin), names, packaged).analyses

  defp keyword!(ctx, key, value, expected) do
    if Keyword.keyword?(value),
      do: value,
      else: fail(ctx, key, value, "#{expected}, got: #{show(ctx, value)}")
  end

  defp unknown_keys(ctx, key, keyword, known) do
    case Enum.find(Keyword.keys(keyword), &(&1 not in known)) do
      nil ->
        :ok

      unknown ->
        fail(
          ctx,
          key ++ [unknown],
          unknown,
          "unknown #{describe(key)}key #{show(ctx, unknown)}; known: #{show(ctx, known)}" <>
            plugin_hint(ctx, key, unknown),
          known
        )
    end
  end

  defp plugin_hint(%{origin: {:rebar3, _}}, [], key) when key in @plugin_keys,
    do: "; the rebar3 plugin's own keys go under {argus_plugin, [...]}"

  defp plugin_hint(_ctx, _key, _unknown), do: ""

  defp describe([]), do: ""
  defp describe(key), do: Enum.map_join(key, " ", &to_string/1) <> " "

  @prior_modes [:off, :cached_only, :live]
  @prior_opts [:cassette, :cache_dir, :model, :oracle, :oracle_opts, :batch_size, :concurrency]

  defp priors!(ctx, mode) when mode in @prior_modes, do: priors!(ctx, mode: mode)

  defp priors!(ctx, raw) when is_list(raw) do
    raw = keyword!(ctx, [:priors], raw, "priors must be a mode or a keyword with mode:")
    mode = enum!(ctx, [:priors, :mode], Keyword.get(raw, :mode, :off), @prior_modes)
    opts = Keyword.delete(raw, :mode)
    unknown_keys(ctx, [:priors], opts, @prior_opts)

    opts =
      Enum.map(opts, fn
        {key, value} when key in [:cassette, :cache_dir, :model] and value != nil ->
          {key, string!(ctx, [:priors, key], value, "priors #{key} must be a string")}

        other ->
          other
      end)

    # A run that cannot ask fails at configuration, not after extraction.
    Argus.Priors.check!(priors: mode, priors_opts: Keyword.drop(opts, [:cassette]))
    %{mode: mode, opts: opts}
  end

  defp priors!(ctx, other) do
    fail(
      ctx,
      [:priors],
      other,
      "priors must be #{show(ctx, :off)}, #{show(ctx, :cached_only)}, #{show(ctx, :live)} " <>
        "or a keyword with mode:, got: #{show(ctx, other)}",
      @prior_modes
    )
  end

  # What `analyses:` names (`Argus.Analysis.Selection`, the expansion
  # `Argus.run_analyses/2` shares): the names to run, and the analyses
  # of a package's own known by name. An entry a package or an analysis
  # module refuses is an error at the entry.
  defp select!(ctx, entries, packaged) when is_list(entries) do
    Enum.each(entries, &spec_options!(ctx, &1))

    case Selection.resolve(entries, packaged) do
      {:ok, selection} ->
        selection

      {:error, {:refused, entry, message}} ->
        fail(ctx, [:analyses | entry_step(entry)], entry, message)

      {:error, {:unknown, [unknown | _] = unknowns, known}} ->
        unknown_name!(
          ctx,
          [:analyses],
          unknown,
          "unknown analyses #{show(ctx, unknowns)}; available: #{show(ctx, Enum.sort(known))}, " <>
            "or a set: #{show(ctx, Enum.sort(Map.keys(Argus.Analysis.sets())))}" <>
            unloaded(unknowns),
          known
        )
    end
  end

  # One name stands for a list of it, as `Argus.run_analyses/2` takes
  # it (`analyses: :all`).
  defp select!(ctx, entry, packaged) when is_atom(entry) and not is_nil(entry),
    do: select!(ctx, [entry], packaged)

  defp select!(ctx, other, _packaged),
    do:
      fail(ctx, [:analyses], other, "analyses must be a list of atoms, got: #{show(ctx, other)}")

  # A module named where an analysis goes, and not loaded here: a
  # package's analysis whose package is not compiled in this
  # environment reads as a name nobody has, and the list of argus's own
  # names says nothing of why.
  defp unloaded(unknowns) do
    modules =
      for entry <- unknowns,
          is_atom(entry),
          match?("Elixir." <> _, Atom.to_string(entry)),
          not Code.ensure_loaded?(entry),
          do: inspect(entry)

    case modules do
      [] ->
        ""

      modules ->
        ". #{Enum.join(modules, ", ")} #{if length(modules) == 1, do: "is a module that is", else: "are modules that are"} " <>
          "not loaded here: a package's analysis is named by its module, which the " <>
          "environment the run is in must compile (a dependency limited with `only:` " <>
          "is not compiled in the others)"
    end
  end

  # Where a refused entry is: under `analyses:`, at its module, which
  # is how a reader finds it in a list that names several.
  defp entry_step({module, _options}) when is_atom(module), do: [module]
  defp entry_step(module) when is_atom(module), do: [module]
  defp entry_step(_entries), do: []

  # An analysis module of a package's own takes rows and its user's
  # options, and nothing else.
  defp spec_options!(ctx, {module, opts} = entry) when is_atom(module) do
    if Packaged.package?(module) and
         not (Keyword.keyword?(opts) and Keyword.keys(opts) -- [:inputs, :options] == []) do
      fail(
        ctx,
        [:analyses],
        entry,
        "an analysis module takes `inputs:` (rows by relation), `options:` (a keyword " <>
          "list) and nothing else, got: #{show(ctx, entry)}"
      )
    end
  end

  defp spec_options!(_ctx, _entry), do: :ok

  # Every name a user may write where an analysis goes: a concern or a
  # set.
  defp selectable(known), do: known ++ Map.keys(Argus.Analysis.sets())

  defp resolvable?(name, known), do: name in known or match?({:ok, _}, Argus.Analysis.set(name))

  # A set is its members, and the name of a module of a package's own
  # the names it reports under; anything else resolvable is a concern.
  defp resolve(name, packaged) do
    with :error <- Argus.Analysis.set(name),
         :error <- Selection.members(packaged, name),
         do: [name],
         else: ({:ok, members} -> members)
  end

  # Every name of a package's own a severity or an ignore may be
  # written under: each a module reports under, and each module's own.
  defp own_names(packaged), do: Enum.uniq(Selection.names(packaged) ++ Map.keys(packaged))

  # An unknown name is most often a typo of a concern or a set, or the
  # name of a finding written where its analysis goes (an output
  # relation, `:registry_race`, whose owner is the name that was meant).
  @spec unknown_name!(ConfigError.context(), [atom()], term(), String.t(), [atom()]) ::
          no_return()
  defp unknown_name!(ctx, key, name, expected, known) do
    candidates = selectable(known)

    case {ConfigError.closest(name, candidates), relation_owner(name)} do
      {_closest, {^name, owner}} ->
        fail(
          ctx,
          key,
          name,
          expected <>
            "; #{show(ctx, name)} is a finding of the #{show(ctx, owner)} analysis, " <>
            "did you mean #{show(ctx, owner)}?"
        )

      {nil, {relation, owner}} ->
        fail(
          ctx,
          key,
          name,
          expected <>
            "; #{show(ctx, relation)} is a finding of the #{show(ctx, owner)} analysis, " <>
            "did you mean #{show(ctx, owner)}?"
        )

      {_closest, _owner} ->
        fail(ctx, key, name, expected, candidates)
    end
  end

  # The output relation `name` is, or most resembles, with its analysis.
  defp relation_owner(name) when is_atom(name) do
    owners =
      for mod <- Argus.Analysis.builtin_analysis_modules(),
          %{name: relation} <- mod.output_relations(),
          into: %{},
          do: {relation, mod.name()}

    relation =
      if Map.has_key?(owners, name),
        do: name,
        else: ConfigError.closest(name, Map.keys(owners))

    if relation, do: {relation, Map.fetch!(owners, relation)}
  end

  defp relation_owner(_name), do: nil

  # Keys name what `analyses:` accepts: a concern or a set (every member
  # takes the severity). Later entries win, so `[default: :warning, mailbox:
  # :error]` raises one concern above the rest of its set.
  defp severity!(ctx, pairs, own) when is_list(pairs) do
    known = Argus.Analysis.builtin_analyses() ++ own_names(own)

    ctx
    |> keyword!([:severity], pairs, "severity must be a keyword list")
    |> Enum.flat_map(fn {analysis, severity} ->
      unless severity in @severities do
        fail(
          ctx,
          [:severity, analysis],
          severity,
          "severity must be one of #{show(ctx, @severities)}, got: #{show(ctx, severity)}",
          @severities
        )
      end

      unless resolvable?(analysis, known) do
        unknown_name!(
          ctx,
          [:severity, analysis],
          analysis,
          "severity names unknown analysis #{show(ctx, analysis)}; available: " <>
            "#{show(ctx, Enum.sort(known))}, or a set: " <>
            "#{show(ctx, Enum.sort(Map.keys(Argus.Analysis.sets())))}",
          known
        )
      end

      Enum.map(resolve(analysis, own), &{&1, severity})
    end)
    |> Map.new()
  end

  defp severity!(ctx, other, _own),
    do: fail(ctx, [:severity], other, "severity must be a keyword list, got: #{show(ctx, other)}")

  # `{analysis, module}` or `{analysis, {module, function, arity}}`; the
  # analysis a concern or a set, as severity: takes it.
  defp ignore_findings!(ctx, entries, own) when is_list(entries) do
    known = Argus.Analysis.builtin_analyses() ++ own_names(own)

    Enum.flat_map(entries, fn
      {analysis, target} = entry when is_atom(analysis) ->
        unless resolvable?(analysis, known) do
          unknown_name!(
            ctx,
            [:ignore, :findings],
            analysis,
            "ignore findings names unknown analysis #{show(ctx, analysis)}; available: " <>
              "#{show(ctx, Enum.sort(known))}, or a set: " <>
              "#{show(ctx, Enum.sort(Map.keys(Argus.Analysis.sets())))}",
            known
          )
        end

        target = finding_target!(ctx, entry, target)
        [%{entry: {analysis, target}, analyses: resolve(analysis, own), target: target}]

      other ->
        fail(
          ctx,
          [:ignore, :findings],
          other,
          "ignore findings takes {analysis, module} or {analysis, {module, function, arity}}, " <>
            "got: #{show(ctx, other)}"
        )
    end)
  end

  defp ignore_findings!(ctx, other, _own),
    do:
      fail(
        ctx,
        [:ignore, :findings],
        other,
        "ignore findings must be a list, got: #{show(ctx, other)}"
      )

  defp finding_target!(_ctx, _entry, module) when is_atom(module) and module != nil, do: module

  defp finding_target!(_ctx, _entry, {module, function, arity} = mfa)
       when is_atom(module) and is_atom(function) and is_integer(arity) and arity >= 0,
       do: mfa

  defp finding_target!(ctx, entry, _target) do
    fail(
      ctx,
      [:ignore, :findings],
      entry,
      "ignore findings takes {analysis, module} or {analysis, {module, function, arity}}, " <>
        "got: #{show(ctx, entry)}"
    )
  end

  defp ignore_modules!(ctx, patterns) when is_list(patterns) do
    Enum.map(patterns, fn
      %Regex{} = regex ->
        regex

      atom when is_atom(atom) ->
        atom

      other ->
        source =
          string!(
            ctx,
            [:ignore, :modules],
            other,
            "ignore modules must be regexes, strings (a regex's source) or module atoms"
          )

        case Regex.compile(source) do
          {:ok, regex} ->
            regex

          {:error, {reason, at}} ->
            fail(
              ctx,
              [:ignore, :modules],
              other,
              "ignore modules: #{show(ctx, other)} is not a regex: #{reason} at #{at}"
            )
        end
    end)
  end

  defp ignore_modules!(ctx, other),
    do:
      fail(
        ctx,
        [:ignore, :modules],
        other,
        "ignore modules must be a list, got: #{show(ctx, other)}"
      )

  defp ignore_files!(ctx, globs) when is_list(globs) do
    Enum.map(globs, &string!(ctx, [:ignore, :files], &1, "ignore files must be glob strings"))
  end

  defp ignore_files!(ctx, other),
    do:
      fail(ctx, [:ignore, :files], other, "ignore files must be a list, got: #{show(ctx, other)}")

  # A string, as Elixir writes one or as Erlang does (a charlist).
  defp string!(_ctx, _key, value, _expected) when is_binary(value), do: value

  defp string!(ctx, key, value, expected) do
    if is_list(value) and value != [] and :io_lib.printable_unicode_list(value) do
      List.to_string(value)
    else
      fail(ctx, key, value, "#{expected}, got: #{show(ctx, value)}")
    end
  end

  defp design!(ctx, raw) do
    raw = keyword!(ctx, [:design], raw, "design must be a keyword list")
    unknown_keys(ctx, [:design], raw, @design_keys)

    Map.new(raw, fn
      {:baseline, path} ->
        {:baseline, string!(ctx, [:design, :baseline], path, "design baseline must be a path")}

      {:consumers, roots} when is_list(roots) ->
        {:consumers,
         Enum.map(
           roots,
           &string!(ctx, [:design, :consumers], &1, "design consumers must be paths")
         )}

      {:consumers, other} ->
        fail(
          ctx,
          [:design, :consumers],
          other,
          "design consumers must be a list of paths, got: #{show(ctx, other)}"
        )

      {:kind, kind} ->
        {:kind, enum!(ctx, [:design, :kind], kind, [:application, :library])}
    end)
  end

  defp store!(_ctx, nil), do: nil

  defp store!(ctx, value),
    do: string!(ctx, [:store], value, "store must be a directory's path (a string)")

  defp boolean!(_ctx, _key, value) when is_boolean(value), do: value

  defp boolean!(ctx, key, value),
    do: fail(ctx, [key], value, "#{key} must be a boolean, got: #{show(ctx, value)}")

  defp enum!(ctx, key, value, allowed) do
    if value in allowed do
      value
    else
      fail(
        ctx,
        key,
        value,
        "#{Enum.join(key, " ")} must be one of #{show(ctx, allowed)}, got: #{show(ctx, value)}",
        allowed
      )
    end
  end

  defp show(ctx, term), do: ConfigError.show(ctx, term)

  @spec fail(ConfigError.context(), [atom()], term(), String.t()) :: no_return()
  defp fail(ctx, key, value, expected), do: fail(ctx, key, value, expected, [])

  @spec fail(ConfigError.context(), [atom()], term(), String.t(), [atom()]) :: no_return()
  defp fail(ctx, key, value, expected, candidates) do
    raise ConfigError.new(key, value, expected, candidates, ctx.origin)
  end
end
