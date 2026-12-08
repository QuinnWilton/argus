defmodule Mix.Tasks.Argus do
  @shortdoc "Runs argus analyses over the compiled project (one-shot)"

  @moduledoc """
  The credo-style one-shot entry point. Compiles the project first, then
  drives the same incremental core as `mix compile.argus` against the
  same manifest — a checkout that already ran `mix compile` costs a
  validation walk, not a re-analysis.

      mix argus                      # the configured analyses
      mix argus coupling ets         # specific analyses
      mix argus security             # a named set
      mix argus --all                # every analysis: argus's, and the configured packages'
      mix argus --list               # what's available, and the configured packages' analyses
      mix argus --format json        # machine-readable findings
      mix argus --fail-above 0       # fail when findings exceed the count
      mix argus --fail-on warning    # fail on a warning or an error
      mix argus --include-deps       # feed dependency beams to the call graph
      mix argus --force              # ignore the manifest, recompute everything
      mix argus --offline            # make no network call (`Argus.Offline`)
      mix argus --color always       # color the frames even into a pipe
      mix argus --timings            # after the report: what each analysis took

  The command line is the `argus` escript's (`Argus.CLI.Options`), less
  what Mix decides (the project, its ebins, its state), and the report is
  the escript's, byte for byte.

  The gates are `--fail-above` and `--fail-on`, and `fail_on:` in the
  project's configuration where it is written (`--fail-on` says
  otherwise for one run). The severity the `:argus` compiler fails a
  build on when none is written (`:error`) is the compiler's alone: a
  finding at it is reported here like any other.

  A run that could not report in full ends the task with exit status 3,
  as it does the escript, and the report says which it was: an analysis
  that degraded, or whose finding builder raised on a row; a module
  extraction failed on, so that the analyses ran without some of its
  facts; or a machine that has no engine to run the analyses in (no
  Rust, a build of the engines that failed), where a run that was asked
  for the findings has none to give. (The `:argus` compiler fails the
  build for the first, warns for the second, and for the third warns
  and lets the build pass unless `engine: :require`.) A project that
  does not compile is an error.

  The exit statuses are the escript's: 0, 1 for a gate, 2 for a command
  line or a configuration that is wrong, 3 for a run that could not
  report.

  Project configuration (`argus:` — severity overrides, ignores)
  applies to this task too; positional analyses and
  `--all`/`--include-deps` override the corresponding keys for the run.
  """

  use Mix.Task

  alias Argus.CLI.Options
  alias Argus.Project

  @recursive true

  @impl Mix.Task
  def run(args) do
    options =
      case Options.parse(args, :mix) do
        {:ok, options} ->
          options

        {:error, message} ->
          stop(2, message <> "\nRun `mix help argus` for the usage.")
      end

    {:ok, _apps} = Application.ensure_all_started(:telemetry)
    if options.offline, do: Argus.Offline.enable()

    case options.command do
      :help ->
        Mix.shell().info(@moduledoc)

      :list ->
        IO.write(Argus.CLI.list(configured()))

      :analyze ->
        compile!()
        analyze(options)
    end
  end

  # A project that lists the `:argus` compiler reads its configuration
  # in the compile, before this task does: a configuration that is wrong
  # is the same status 2 there as where this task reads it first.
  defp compile! do
    Project.Mix.compile!()
  rescue
    error in Argus.ConfigError -> stop_for(error)
  end

  # Ends the task as the escript ends (`Argus.CLI`): the message on
  # stderr, and the status the same failure has there.
  @spec stop(pos_integer(), String.t()) :: no_return()
  defp stop(status, message) do
    IO.puts(:stderr, "argus: " <> message)
    exit({:shutdown, status})
  end

  # A configuration that is wrong is the escript's status 2.
  defp config(options) do
    Argus.CLI.override(Argus.Config.load(), options)
  rescue
    error in Argus.ConfigError -> stop_for(error)
  end

  @spec stop_for(Argus.ConfigError.t()) :: no_return()
  defp stop_for(error),
    do: stop(2, String.replace_prefix(Exception.message(error), "argus: ", ""))

  # The analyses of packages the project's configuration names
  # (`Argus.Package`, `Argus.Analysis.Packaged`), for `--list`. Their
  # modules are the project's own or its dependencies', so the project
  # is compiled before the configuration is read; one that names
  # argus's analyses alone is listed without compiling anything.
  defp configured do
    {raw, _origin} = Argus.Config.Source.mix()
    entries = if Keyword.keyword?(raw), do: List.wrap(Keyword.get(raw, :analyses, [])), else: []

    if Enum.any?(entries, &module_entry?/1) do
      compile!()
      Argus.Config.load()
    end
  rescue
    error in Argus.ConfigError -> stop_for(error)
  end

  defp module_entry?({module, _options}) when is_atom(module), do: true
  defp module_entry?(entry) when is_atom(entry), do: match?("Elixir." <> _, Atom.to_string(entry))
  defp module_entry?(_entry), do: false

  defp analyze(options) do
    config = config(options)
    cwd = File.cwd!()

    result =
      Argus.Driver.run(config, force: options.force)

    notices = Argus.Report.Notice.from_result(result, config, cwd, :needed)
    # An umbrella child's report, under its `==> app` header; JSON stays JSON.
    if options.format == :text, do: Mix.shell().print_app()

    %{entries: entries, status: status} =
      Argus.CLI.report(result, notices, config, options, cwd, cwd)

    case status do
      0 ->
        :ok

      1 ->
        gate!(entries, config, options)

      # An analysis degraded, its finding builder raised on a row, or
      # there is no engine here: the report said so, and the task ends as
      # the escript does.
      3 ->
        exit({:shutdown, 3})
    end
  end

  # Status 1 is one of the two gates, and says which.
  @spec gate!([Argus.Report.Entry.t()], Argus.Config.t(), Options.t()) :: no_return()
  defp gate!(entries, config, options) do
    if options.fail_above && length(entries) > options.fail_above do
      Mix.raise("argus: #{length(entries)} findings exceed --fail-above #{options.fail_above}")
    end

    severity = Argus.CLI.fail_on(config, options)
    failing = Argus.CLI.failing(entries, severity)
    named = if options.fail_on, do: "--fail-on #{severity}", else: "fail_on: #{inspect(severity)}"
    Mix.raise("argus: #{length(failing)} findings at #{named} or above")
  end
end
