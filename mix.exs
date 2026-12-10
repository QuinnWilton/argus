defmodule Argus.MixProject do
  use Mix.Project

  @version "0.28.0"
  @source_url "https://github.com/QuinnWilton/argus"

  def project do
    [
      app: :argus_beam,
      version: @version,
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      erlc_paths: erlc_paths(Mix.env()),
      # `:herbrand` links and checks the Datalog programs (`Argus.Programs`)
      # from the rule modules `:elixir` has just built.
      compilers: Mix.compilers() ++ [:herbrand],
      # The fixture projects' sources live under test/projects but are
      # compiled by their own Mix projects, never loaded as tests; the
      # report's sources are text a renderer reads; the corpus pairs, the
      # milestone's checkouts, and the named exceptions and regressions of
      # the metamorphic and API-form tests are data.
      test_ignore_filters: [
        &String.starts_with?(&1, "test/fixtures/"),
        &String.starts_with?(&1, "test/projects/"),
        &String.starts_with?(&1, "test/argus/report/sources/"),
        &(&1 in ["test/corpus/pairs.exs", "test/corpus/milestone.exs"]),
        &String.ends_with?(&1, ["_exceptions.exs", "_regressions.exs"])
      ],
      deps: deps(),
      escript: escript(),
      dialyzer: dialyzer(),
      # The test fixtures deliberately call into applications argus does not
      # depend on (they are what the analyses detect).
      elixirc_options: [no_warn_undefined: [:ssl, :mnesia, :telemetry, Plug.Crypto]],
      description:
        "Whole-program BEAM analysis via incremental Datalog (FlowLog): supervision, " <>
          "GenServer and OTP bug detectors over compiled beams (the Argus modules).",
      package: package(),
      source_url: @source_url,
      homepage_url: @source_url,
      name: "Argus",
      docs: docs(),

      # Test
      test_coverage: [
        summary: [threshold: 80]
      ]
    ]
  end

  # The corpus tally runs where the corpus gate does: the facts cache is
  # keyed on the dependencies on the code path, so a tally in another
  # environment would extract every checkout a second time.
  def cli do
    [preferred_envs: ["argus.corpus": :test, "escript.build": :prod]]
  end

  def application do
    [
      # inets, ssl and public_key: Argus.Priors.Jev's HTTP client. They are
      # OTP's own and start only when a prior is asked.
      extra_applications: [:logger, :inets, :ssl, :public_key]
    ]
  end

  defp deps do
    [
      # BEAM file analysis: disassembly and the corrected Line-chunk table
      # that line_info resolution depends on (0.2.0+).
      {:beam_spy, "~> 0.2.2"},
      # The incremental query graph (memos, the manifest, the blob store).
      {:roux, "~> 0.4", roux_options()},
      {:telemetry, "~> 1.0"},
      # Findings rendered as source frames.
      {:pentiment, "~> 0.2"},
      # Interactive debug bundles. Consumers opt in; normal analysis does not
      # start a terminal session or Breeze's application.
      {:breeze, "~> 0.5.5", optional: true, runtime: false},
      # Pentiment's lexers: syntax highlighting of the frames on a terminal.
      # Optional, because a hard dependency collides with the `only: :dev`
      # or `only: :docs` restriction most projects put on makeup through
      # ex_doc; a project that wants highlighting adds the lexers itself.
      {:makeup_elixir, "~> 1.0", optional: true},
      {:makeup_erlang, "~> 1.0", optional: true},

      # Dev/Test
      {:stream_data, "~> 1.0", only: [:test, :dev]},
      # Fixtures for the GenStage-shaped rules `use GenStage`.
      {:gen_stage, "~> 1.2", only: :test},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: :dev, runtime: false},
      {:ex_doc, "~> 0.31", only: :dev, runtime: false},
      # Optional: `Argus.Design.Presubmit` compiles where a build has it.
      {:presubmit, "~> 0.2.0", optional: true, runtime: false}
    ]
  end

  # Exercise unreleased query-runtime changes without changing the package's
  # dependency or sharing a modified deps/ checkout with other builds.
  defp roux_options do
    case System.get_env("ARGUS_ROUX_PATH") do
      nil -> []
      path -> [path: path]
    end
  end

  # Herbrand's tests that need neither FlowLog nor argus's rules are one
  # tree, test/herbrand, with the support they need under it.
  #
  # What only work on argus itself needs is under dev, compiled here in
  # :dev and :test and never in a project that depends on argus (which
  # builds it in :prod, as the escript is built): the corpus, which
  # reads this repository's test tree, the record of what moved in a
  # program, and the generator of the checked-in rule modules.
  defp elixirc_paths(:test),
    do: ["lib", "dev", "test/fixtures", "test/support", "test/herbrand/support"]

  defp elixirc_paths(:dev), do: ["lib", "dev"]
  defp elixirc_paths(_), do: ["lib"]

  # The race paper's examples are Erlang, and are kept in the paper's words.
  defp erlc_paths(:test), do: ["test/fixtures/erl"]
  defp erlc_paths(_), do: []

  # The `argus` escript (`Argus.CLI`): argus over a rebar3, Gleam or
  # erlang.mk project, or bare ebins, with Elixir inside it. Built in
  # :prod (`mix escript.build`), so the dev and test dependencies stay
  # out; the Datalog rules travel in its code as they do in every build
  # (`Argus.RuleTree.Embedded`), and so do the FlowLog toolchain's sources it
  # builds its engines from (`Argus.FlowLog.Native`).
  defp escript do
    [main_module: Argus.CLI, name: "argus", app: nil]
  end

  # Hex knows this package as `argus_beam` (`argus` was taken; it was
  # `panoptes` until 0.20); the modules keep the `Argus` namespace.
  defp package do
    [
      name: "argus_beam",
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      files:
        ~w(lib native/flowlog/tool/Cargo.toml native/flowlog/tool/Cargo.lock native/flowlog/tool/src
           native/flowlog/engine/Cargo.toml native/flowlog/engine/Cargo.lock native/flowlog/engine/src/main.rs
           native/flowlog/engine/src/host.rs docs/bug-classes.md docs/glossary.md docs/analyses docs/design docs/guides
           docs/herbrand examples/contributor
           mix.exs README.md CONTRIBUTING.md LICENSE CHANGELOG.md .formatter.exs) ++
          Enum.filter(["priv/flowlog/prebuilt.json"], &File.exists?/1)
    ]
  end

  defp docs do
    [
      main: "readme",
      source_ref: "v#{@version}",
      source_url: @source_url,
      extras:
        [
          "README.md",
          "CONTRIBUTING.md",
          "docs/bug-classes.md",
          "docs/glossary.md",
          "CHANGELOG.md"
        ] ++
          Enum.map(Path.wildcard("docs/{guides,herbrand,analyses,design}/*.md"), fn path ->
            {path, filename: String.replace(Path.rootname(path), "/", "-")}
          end),
      groups_for_extras: [
        "Start here": ~r{^docs/guides/},
        "The rule language": ~r{^docs/herbrand/},
        Analyses: ~r{^docs/(analyses/|bug-classes)},
        Design: ~r{^docs/(design/|glossary)}
      ],
      groups_for_modules: groups_for_modules(),
      nest_modules_by_prefix: [
        Argus.Rules,
        Argus.Schema,
        Argus.Extractor,
        Herbrand.IR
      ],
      assets: %{"images" => "images"},
      # The documented modules name internal ones in their text, for a
      # reader of the source: those have no page to link to.
      skip_code_autolink_to: &hidden?/1,
      # Old changelog entries name functions later removed or made
      # private; they render as plain code, which is right for a
      # changelog.
      skip_undefined_reference_warnings_on: ["CHANGELOG.md"]
    ]
  end

  # The modules by who is meant to call them (`Argus`, "What is the
  # API"): a module is in the first group that names it. Only what a
  # caller is meant to rest on is documented; every other module says
  # `@moduledoc false`, has no page, and keeps its documentation as a
  # comment for a reader of the source (`Argus.TiersTest`).
  defp groups_for_modules do
    [
      "Running argus": [
        Argus,
        Argus.Config,
        Argus.ConfigError,
        Argus.Store,
        Argus.Env,
        Argus.Offline,
        Argus.Priors,
        Mix.Tasks.Argus,
        Mix.Tasks.Compile.Argus,
        Mix.Tasks.Argus.Gc,
        Mix.Tasks.Argus.Flowlog,
        Mix.Tasks.Argus.Priors,
        Mix.Tasks.Argus.Debug,
        Mix.Tasks.Argus.Facts
      ],
      "Findings and reports": [
        Argus.Findings,
        Argus.Located,
        Argus.Report,
        ~r/^Argus\.Report\./,
        Argus.Driver,
        Argus.Driver.Result,
        Argus.FlowLog.Refusal,
        Argus.MissingRelationError
      ],
      "Writing analyses": [
        Argus.Analysis,
        Argus.Package,
        Argus.Extractor,
        ~r/^Argus\.Extractor\./,
        Argus.Instr,
        Argus.InstrId,
        Argus.Cfg,
        ~r/^Argus\.Cfg\./,
        Argus.FlowLog,
        Argus.Debug
      ],
      "Reading facts": [
        Argus.Facts,
        ~r/^Argus\.Facts\./,
        Argus.Values,
        Argus.Values.Renaming,
        Argus.Pipeline,
        Argus.FactsDir,
        Argus.Tsv,
        Argus.Transcript.Function
      ],
      "The rule language": [
        Herbrand,
        ~r/^Herbrand\./,
        Mix.Tasks.Compile.Herbrand,
        Mix.Tasks.Herbrand.Nominal
      ],
      "Argus's rules": [Argus.Rules, ~r/^Argus\.Rules\./],
      "The fact schema": [Argus.Schema, ~r/^Argus\.Schema\./],
      "Working on argus": [
        Mix.Tasks.Argus.Corpus,
        Mix.Tasks.Argus.Changes,
        Mix.Tasks.Argus.Coverage,
        Mix.Tasks.Argus.Gen.Rules
      ]
    ]
  end

  # Whether a reference in a document's code is to what has no page: a
  # module with `@moduledoc false`, or a function or type of one, or a
  # function with `@doc false`. Asked as the documents are written, when
  # the project's modules are compiled.
  defp hidden?(reference) do
    case Regex.run(
           ~r/^(?:[ct]:)?((?:[A-Z][A-Za-z0-9]*)(?:\.[A-Z][A-Za-z0-9]*)*)(?:\.([a-z_][A-Za-z0-9_]*[?!]?)\/(\d+))?$/,
           reference
         ) do
      [_, module] -> hidden_module?(Module.concat([module]))
      [_, module, name, arity] -> hidden_function?(Module.concat([module]), name, arity)
      nil -> false
    end
  end

  defp hidden_module?(module) do
    match?({:docs_v1, _, _, _, :hidden, _, _}, Code.fetch_docs(module))
  end

  defp hidden_function?(module, name, arity) do
    case Code.fetch_docs(module) do
      {:docs_v1, _, _, _, :hidden, _, _} ->
        true

      {:docs_v1, _, _, _, _, _, docs} ->
        Enum.any?(docs, fn {{_kind, found, found_arity}, _, _, doc, _} ->
          doc == :hidden and Atom.to_string(found) == name and
            Integer.to_string(found_arity) == arity
        end)

      _error ->
        false
    end
  end

  defp dialyzer do
    [
      # presubmit is optional: `Argus.Design.Presubmit` is checked where
      # the build has it.
      plt_add_apps: [:mix, :breeze, :presubmit],
      plt_file: {:no_warn, "priv/plts/dialyzer.plt"}
    ]
  end
end
