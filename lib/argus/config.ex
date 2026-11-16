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

  Every key is optional. `analyses` defaults to argus's `:default` set
  (`Argus.Graph.default_analyses/0`); a name is validated against the
  registry, so a typo stops the run instead of silently analyzing
  nothing. A named set (`:all`, `:default`, `:otp`, `:security`,
  `:effects`) stands for its members. Findings report under their
  analysis's code (`[argus.mailbox]`).

  An analysis of a package's own stands in `analyses:` as its module,
  alone or with rows for its program's inputs
  (`Argus.Analysis.Package`):

      argus: [analyses: [:default, MyApp.Analyses.Wide]]
      argus: [analyses: [:default, {MyApp.Analyses.Wide, inputs: %{at_least: [[3]]}}]]

  and a package of several as its module, once, with its options as the
  package words them (`Argus.Package`):

      argus: [analyses: [:default, {MyPkg, unsupported_types: [:c128]}]]

  which stands for the analyses the package runs by default, each given
  the rows the options mean. A package may offer more than it runs by
  default (`c:Argus.Package.default/1`): each of those is known by its
  name too, to `severity:`, `ignore:`, `mix argus NAME`, `--all` and
  `--list`, and runs on every run once it is named beside the package
  (`analyses: [:default, MyPkg, :backend]`). Analyses that name one
  program are given the same rows: two entries that give them different
  ones are an error, not two solves.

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
  analysis that reports it, and a name argus retired in 0.17 and
  stopped reading in 0.20 (`:sync_call_in_init`, `:supervision`) names
  the concerns its findings went to. A name of the `@pure` contract
  checks, which 0.24 removed (`:purity`, `:purity_unprovable`), says so
  and suggests nothing in its place. Configuration under scry's name
  (`scry:`, or the `:scry` compiler) raises with the rename, and so does
  `souffle:`, which 0.22 renamed `engine:` when argus moved from Souffle
  to FlowLog.

  `engine:` says how loud a machine that cannot run the engines is (no
  Rust, or one too old to build them; `Argus.FlowLog.Toolchain`):
  `:warn` (the default) reports it and skips the analyses, `:require`
  fails the run.
  `store:` names the blob store the project's runs keep their facts,
  solves and written programs in: a directory, taken from the project's
  root when it is relative. Without it a run uses the one every project
  of the user shares (`$ARGUS_CACHE_DIR`, else `~/.cache/argus/store`:
  `Argus.Graph.store_root/0`). "What a run writes, and where" in
  `Argus.Run` says what else a run writes.
  """

  alias Argus.Analysis.Package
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
  defstruct @enforce_keys ++ [packaged: %{}, store: nil]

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

  @type t :: %__MODULE__{
          analyses: [atom()],
          # Every analysis of a package's own the configuration knows,
          # by name: those it runs (`analyses`) and those a package it
          # names offers besides.
          packaged: %{optional(atom()) => Argus.Analysis.Package.spec()},
          severity: %{optional(atom()) => :error | :warning | :info},
          ignore_modules: [Regex.t() | module()],
          ignore_files: [String.t()],
          ignore_findings: [ignored_finding()],
          include_deps: boolean(),
          fail_on: :error | :warning,
          engine: :warn | :require,
          store: Path.t() | nil,
          priors: priors(),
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
  @keys [:analyses, :severity, :ignore, :include_deps, :fail_on, :engine, :store, :priors]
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
    unknown_keys!(ctx, [], raw, @keys)

    ignore =
      keyword!(ctx, [:ignore], Keyword.get(raw, :ignore, []), "ignore must be a keyword list")

    unknown_keys!(ctx, [:ignore], ignore, @ignore_keys)

    # The analyses of a package's own the configuration names, by the
    # name each reports under: names `severity:` and `ignore:` take too.
    # A package's are all it offers, whichever of them it runs when none
    # is named (`Argus.Package`).
    {analyses, offered} =
      expand!(ctx, Keyword.get(raw, :analyses, Argus.Graph.default_analyses()))

    packaged = packaged!(ctx, analyses, offered)
    own = Map.keys(packaged)

    %__MODULE__{
      analyses: analyses!(ctx, analyses, packaged),
      packaged: packaged,
      severity: severity!(ctx, Keyword.get(raw, :severity, []), own),
      ignore_modules: ignore_modules!(ctx, Keyword.get(ignore, :modules, [])),
      ignore_files: ignore_files!(ctx, Keyword.get(ignore, :files, [])),
      ignore_findings: ignore_findings!(ctx, Keyword.get(ignore, :findings, []), own),
      include_deps: boolean!(ctx, :include_deps, Keyword.get(raw, :include_deps, false)),
      fail_on: enum!(ctx, [:fail_on], Keyword.get(raw, :fail_on, :error), [:error, :warning]),
      engine: enum!(ctx, [:engine], Keyword.get(raw, :engine, :warn), [:warn, :require]),
      store: store!(ctx, Keyword.get(raw, :store)),
      priors: priors!(ctx, Keyword.get(raw, :priors, :off)),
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
  the configuration (the command line). `packaged` is the analyses of a
  package's own a configuration names (`t:t/0`'s `packaged`), each
  selectable by its name.
  """
  @spec analyses([atom()], origin(), %{optional(atom()) => Argus.Analysis.Package.spec()}) ::
          [atom()]
  def analyses(names, origin \\ :cli, packaged \\ %{}),
    do: analyses!(ConfigError.context(origin), names, packaged)

  defp keyword!(ctx, key, value, expected) do
    if Keyword.keyword?(value),
      do: value,
      else: fail(ctx, key, value, "#{expected}, got: #{show(ctx, value)}")
  end

  defp unknown_keys!(ctx, [], keyword, known) do
    if Keyword.has_key?(keyword, :souffle) do
      fail(
        ctx,
        [:souffle],
        :souffle,
        "#{show(ctx, :souffle)} was renamed #{show(ctx, :engine)} in 0.22, when argus moved " <>
          "from Souffle to FlowLog engines; it takes the same values (:warn or :require)",
        known
      )
    end

    unknown_keys(ctx, [], keyword, known)
  end

  defp unknown_keys!(ctx, key, keyword, known), do: unknown_keys(ctx, key, keyword, known)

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
    unknown_keys!(ctx, [:priors], opts, @prior_opts)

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

  # A package named once (`Argus.Package`: its module, alone or with its
  # user's options) is, where it stands, the analyses it runs when none
  # is named, each with the rows the options give; beside the entries,
  # every analysis the packages offer. Options the package refuses are
  # an error at the entry.
  defp expand!(ctx, entries) when is_list(entries) do
    Enum.flat_map_reduce(entries, [], fn entry, offered ->
      if Argus.Package.package?(entry) do
        try do
          {Argus.Package.default(entry), offered ++ Argus.Package.analyses(entry)}
        rescue
          error in ArgumentError -> fail(ctx, [:analyses], entry, Exception.message(error))
        end
      else
        {[entry], offered}
      end
    end)
  end

  defp expand!(_ctx, other), do: {other, []}

  # The analyses of a package's own among `analyses:`, by name: each a
  # module that implements `Argus.Analysis` with `rules/0`, alone or
  # with `inputs:` (`Argus.Analysis.Package`), and those the packages
  # named there offer.
  defp packaged!(ctx, entries, offered) when is_list(entries) do
    for entry <- entries ++ offered, Package.package?(entry), reduce: %{} do
      packaged ->
        name = package_name!(ctx, entry)
        module = Package.module(entry)

        case packaged do
          %{^name => other} when other != entry ->
            fail(
              ctx,
              [:analyses],
              entry,
              "#{show(ctx, module)} and #{show(ctx, Package.module(other))} both report as " <>
                "#{show(ctx, name)} (or one is named twice): each analysis has a name of its own"
            )

          _ ->
            Map.put(packaged, name, entry)
        end
    end
    |> same_rows!(ctx)
  end

  defp packaged!(_ctx, _other, _offered), do: %{}

  # Analyses over one program are given the same rows
  # (`Argus.Analysis.Package.same_rows!/1`).
  defp same_rows!(packaged, ctx) do
    :ok = Package.same_rows!(Map.values(packaged))
    packaged
  rescue
    error in ArgumentError ->
      fail(ctx, [:analyses], Map.values(packaged), Exception.message(error))
  end

  defp package_name!(ctx, entry) do
    with {_module, opts} <- entry,
         false <- Keyword.keyword?(opts) and Keyword.keys(opts) -- [:inputs] == [] do
      fail(
        ctx,
        [:analyses],
        entry,
        "an analysis module takes `inputs:` (rows by relation) and nothing else, " <>
          "got: #{show(ctx, entry)}"
      )
    end

    Package.name!(Package.module(entry))
  rescue
    error in ArgumentError -> fail(ctx, [:analyses], entry, Exception.message(error))
  end

  defp analyses!(ctx, names, packaged) when is_list(names) do
    known = Argus.Analysis.builtin_analyses() ++ Map.keys(packaged)

    # A package's analysis is selected by the name it reports under.
    names =
      Enum.map(names, fn entry ->
        if Package.package?(entry), do: Package.name!(Package.module(entry)), else: entry
      end)

    case Enum.find(names, &(not (is_atom(&1) and resolvable?(&1, known)))) do
      nil ->
        names |> Enum.flat_map(&resolve/1) |> Enum.uniq()

      unknown ->
        unknowns = Enum.reject(names, &(is_atom(&1) and resolvable?(&1, known)))

        unknown_name!(
          ctx,
          [:analyses],
          unknown,
          "unknown analyses #{show(ctx, unknowns)}; available: #{show(ctx, Enum.sort(known))}, " <>
            "or a set: #{show(ctx, Enum.sort(Map.keys(Argus.Analysis.sets())))}",
          known
        )
    end
  end

  defp analyses!(ctx, other, _packaged),
    do:
      fail(ctx, [:analyses], other, "analyses must be a list of atoms, got: #{show(ctx, other)}")

  # Every name a user may write where an analysis goes: a concern or a
  # set.
  defp selectable(known), do: known ++ Map.keys(Argus.Analysis.sets())

  defp resolvable?(name, known), do: name in known or match?({:ok, _}, Argus.Analysis.set(name))

  # A set is its members; anything else resolvable is a concern.
  defp resolve(name) do
    case Argus.Analysis.set(name) do
      {:ok, members} -> members
      :error -> [name]
    end
  end

  # The names argus retired in 0.17 (and stopped reading in 0.20), each
  # with the concerns its findings went to, as the alias table removed
  # then (632b69ba, `Argus.Analysis.aliases/0`) sent each entry.
  @retired %{
    atom_safety: [:unsafe_input],
    request_surface: [:unsafe_input],
    unbounded_dynamic_children: [:unsafe_input],
    secret_exposure: [:exposure],
    tls_verification: [:exposure],
    transaction_safety: [:effects],
    timeout_chain: [:blocking],
    call_cycle: [:blocking],
    process_bottleneck: [:blocking],
    callback_receive: [:blocking],
    one_for_one_coupling: [:coupling],
    sync_call_in_init: [:startup],
    deferred_startup_deadlock: [:blocking, :startup],
    shutdown_safety: [:shutdown],
    supervision: [:coupling, :structure, :startup, :shutdown],
    distributed: [:blocking, :structure, :startup, :failure],
    unlinked_spawn: [:failure],
    process_registry: [:structure, :failure],
    error_handling: [:blocking, :startup, :shutdown, :failure, :mailbox],
    unsafe_task: [:failure, :mailbox],
    monitor_leak: [:shutdown, :mailbox],
    message_contract: [:mailbox],
    reply_contract: [:mailbox],
    gen_statem: [:mailbox, :state_machine]
  }

  @doc false
  # The retired names and their concerns, for the tests.
  @spec retired() :: %{atom() => [atom()]}
  def retired, do: @retired

  # The names of `@pure` contract checking, which argus removed in 0.24:
  # the analysis retired into `:effects` in 0.17, and the findings that
  # were its own. Nothing reports what they did, so no concern is the one
  # meant; the transaction checks that shared `:effects` with them remain.
  @removed [
    :purity,
    :purity_violated,
    :purity_verified,
    :purity_unprovable,
    :impure_closure_to_pure
  ]

  @doc false
  # The names removed with nothing to stand for them, for the tests.
  @spec removed() :: [atom()]
  def removed, do: @removed

  # An unknown name is most often a typo of a concern or a set, the name
  # of a finding written where its analysis goes (an output relation,
  # `:registry_race`, whose owner is the name that was meant), or a name
  # argus retired in 0.17 (whose concerns are). A name removed with
  # nothing in its place is none of these, whatever it resembles.
  @spec unknown_name!(ConfigError.context(), [atom()], term(), String.t(), [atom()]) ::
          no_return()
  defp unknown_name!(ctx, key, name, expected, _known) when name in @removed do
    fail(
      ctx,
      key,
      name,
      expected <>
        "; #{show(ctx, name)} checked `@pure` contracts, which argus removed in 0.24, " <>
        "and nothing reports it now: leave it out (#{show(ctx, :effects)} still checks " <>
        "effects inside transactions)"
    )
  end

  defp unknown_name!(ctx, key, name, expected, known) do
    candidates = selectable(known)
    owner = relation_owner(name)

    case {ConfigError.closest(name, candidates), owner, Map.fetch(@retired, name)} do
      {_closest, {^name, owner}, retired} ->
        fail(
          ctx,
          key,
          name,
          expected <>
            "; #{show(ctx, name)} is a finding of the #{show(ctx, owner)} analysis, " <>
            "did you mean #{show(ctx, owner)}?" <> retired_too(ctx, name, owner, retired)
        )

      {_closest, _owner, {:ok, [concern]}} ->
        fail(
          ctx,
          key,
          name,
          expected <>
            "; argus retired #{show(ctx, name)} in 0.17, and its findings are the " <>
            "#{show(ctx, concern)} analysis's: did you mean #{show(ctx, concern)}?"
        )

      {_closest, _owner, {:ok, concerns}} ->
        fail(
          ctx,
          key,
          name,
          expected <>
            "; argus retired #{show(ctx, name)} in 0.17, and its findings are reported by " <>
            "the #{Enum.map_join(concerns, ", ", &show(ctx, &1))} analyses: name those instead"
        )

      {nil, {relation, owner}, :error} ->
        fail(
          ctx,
          key,
          name,
          expected <>
            "; #{show(ctx, relation)} is a finding of the #{show(ctx, owner)} analysis, " <>
            "did you mean #{show(ctx, owner)}?"
        )

      {_closest, _owner, :error} ->
        fail(ctx, key, name, expected, candidates)
    end
  end

  # A finding's relation whose name argus also retired as an analysis's
  # (`:monitor_leak`, a relation of `:mailbox` since 0.20): what the
  # retired name reported went to other concerns as well.
  defp retired_too(ctx, name, owner, {:ok, concerns}) when concerns != [owner] do
    " (argus retired #{show(ctx, name)} as an analysis in 0.17; its findings then went to " <>
      "the #{Enum.map_join(concerns, ", ", &show(ctx, &1))} analyses)"
  end

  defp retired_too(_ctx, _name, _owner, _retired), do: ""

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
    known = Argus.Analysis.builtin_analyses() ++ own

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

      Enum.map(resolve(analysis), &{&1, severity})
    end)
    |> Map.new()
  end

  defp severity!(ctx, other, _own),
    do: fail(ctx, [:severity], other, "severity must be a keyword list, got: #{show(ctx, other)}")

  # `{analysis, module}` or `{analysis, {module, function, arity}}`; the
  # analysis a concern or a set, as severity: takes it.
  defp ignore_findings!(ctx, entries, own) when is_list(entries) do
    known = Argus.Analysis.builtin_analyses() ++ own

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
        [%{entry: {analysis, target}, analyses: resolve(analysis), target: target}]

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
