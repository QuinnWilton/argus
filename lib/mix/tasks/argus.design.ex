defmodule Mix.Tasks.Argus.Design do
  @shortdoc "Reviews a compiled project's design: dead exports, constant arguments, stateless servers, stale docs"

  @moduledoc """
  Reviews a compiled Mix or rebar3 project's design (`Argus.Design`)
  and writes a Markdown report:

      mix argus.design [PATH] [--out DIR] [--env ENV] [--reuse]
        [--check | --update-baseline] [--baseline FILE]
        [--consumers DIR,...] [--kind application|library]

  `PATH` is the project's root (an umbrella's too; the current project
  without it), compiled in `ENV`:
  a Mix environment (`dev`), or a rebar3 profile (`default`, which
  `dev` stands for). The report and the facts it was solved over go to
  `DIR` (`PATH/_build/argus_design` by default). A run over the beams
  an earlier run read reads its facts again; `--reuse` reads them
  whatever the beams are now.

  The options' defaults are the project's own, under `design:` in its
  argus configuration (`Argus.Config`); the flags say otherwise for one
  run. The guide is "Reviewing a project's design".

  `--kind` says what the project is: an `application`, whose every
  export is its own to take back, or a `library`, whose documented
  exports are for code the review cannot see (by default, a project
  published as a package is a library).

  A library's exports are for the projects that use it: `--consumers
  DIR,...` reads their code for calls of it. Without it, the projects
  beside `PATH` whose mix.exs or rebar.config depends on one of its
  apps are read.

  ## The ratchet

  `--update-baseline` writes the findings as the project's baseline
  (`PATH/.argus/design.baseline`, or `--baseline FILE`), to commit.
  `--check` then fails on any finding the baseline does not list, and
  says which listed ones are gone, for the next `--update-baseline` to
  drop (`Argus.Design.Ratchet`). A baseline line may say why its
  finding is held, after ` # `; `--update-baseline` keeps the reason
  while the finding stays. `Argus.Design.Presubmit` runs the check as a
  presubmit rule.
  """

  use Mix.Task

  alias Argus.Design.Ratchet

  @switches [
    out: :string,
    env: :string,
    kind: :string,
    reuse: :boolean,
    check: :boolean,
    update_baseline: :boolean,
    baseline: :string,
    consumers: :string
  ]

  @impl Mix.Task
  def run(args) do
    case OptionParser.parse(args, strict: @switches) do
      {opts, [path], []} ->
        review(path, parsed(opts))

      {opts, [], []} ->
        review(".", parsed(opts))

      _ ->
        Mix.raise(
          "usage: mix argus.design [PATH] [--out DIR] [--env ENV] [--reuse] " <>
            "[--check | --update-baseline] [--baseline FILE] " <>
            "[--consumers DIR,...] [--kind application|library]"
        )
    end
  end

  # The flags whose values are words: --kind an atom, --consumers a list.
  defp parsed(opts) do
    opts =
      case opts[:kind] do
        nil ->
          opts

        kind when kind in ["application", "library"] ->
          Keyword.put(opts, :kind, String.to_atom(kind))

        other ->
          Mix.raise("argus: --kind is application or library, got: #{other}")
      end

    case opts[:consumers] do
      nil -> opts
      list -> Keyword.put(opts, :consumers, String.split(list, ",", trim: true))
    end
  end

  defp review(path, opts) do
    if opts[:check] && opts[:update_baseline],
      do: Mix.raise("argus: --check and --update-baseline are each other's opposite: give one")

    Mix.Task.run("app.config")
    project = Argus.Design.project(path, env: Keyword.get(opts, :env, "dev"))
    opts = Argus.Design.options(project, opts)
    out = opts[:out] || Path.join([project.root, "_build", "argus_design"])
    Mix.shell().info("argus: reviewing #{project.root} (#{Enum.join(project.apps, ", ")})")
    result = Argus.Design.run(project, out, opts)

    for name <-
          ~w[unused_export private_candidate test_only_export constant_argument stale_doc_ref stateless_server],
        do: Mix.shell().info("  #{name}: #{length(Map.get(result.rows, name, []))}")

    Mix.shell().info("argus: wrote #{result.report}")
    baseline = result.baseline_path

    cond do
      opts[:update_baseline] -> update(result, baseline)
      opts[:check] -> check(result, baseline)
      true -> :ok
    end
  end

  defp update(result, baseline) do
    lines = Ratchet.lines(result.rows)
    Ratchet.write(baseline, lines, Ratchet.entries(baseline))
    Mix.shell().info("argus: wrote #{length(lines)} findings to #{baseline}")
  end

  defp check(result, baseline) do
    case Ratchet.check(result.rows, Ratchet.read(baseline)) do
      %{new: [], fixed: fixed} ->
        if fixed != [],
          do:
            Mix.shell().info(
              "argus: #{length(fixed)} findings of #{baseline} are gone; " <>
                "`--update-baseline` drops them:\n" <> Enum.map_join(fixed, "\n", &("  " <> &1))
            )

        Mix.shell().info("argus: no design finding beyond #{baseline}")

      %{new: new} ->
        Mix.raise(
          "argus: #{length(new)} design findings #{baseline} does not list " <>
            "(fix them, or write them into the baseline with --update-baseline):\n" <>
            Enum.map_join(new, "\n", &("  " <> &1)) <> "\nThe report: #{result.report}"
        )
    end
  end
end
