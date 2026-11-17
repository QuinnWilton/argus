defmodule Mix.Tasks.Argus.Corpus do
  @shortdoc "Fetches the closed-issue corpus and tallies findings across it"

  @moduledoc """
  Maintainer tooling over `Argus.Corpus`, the checkouts the test suite
  verifies rules against.

      mix argus.corpus fetch          # clone and compile every pair, ahead of a test run
      mix argus.corpus tally          # every finding title, counted across all checkouts
      mix argus.corpus tally --title "owner may be restarting"   # the rows behind one title
      mix argus.corpus diff           # every finding moved since this worktree's baseline
      mix argus.corpus diff --base main   # ... since the baseline recorded for a commit
      mix argus.corpus milestone --base main   # the same over the milestone's checkouts
      mix argus.corpus accept         # take the findings as they are now as the baseline

  `fetch` is what `Argus.CorpusTest` does lazily; running it first keeps
  the test run itself short. A pair this machine cannot build (a
  toolchain it has no asdf install of, a repository that cannot be
  fetched) is reported skipped, with the reason (`Argus.Corpus`, "What
  a machine cannot check"). `tally` is the noise check after a rule
  changes: which titles fire, how often, and on what. It analyzes each
  checkout once, `ARGUS_CORPUS_JOBS` at a time (`Argus.Corpus.jobs/0`),
  and its output does not depend on which finishes first.

  ## diff

  `diff` is the same check made exact, against each checkout's baseline
  (`Argus.Corpus.Baseline`). It prints, by analysis and title:

  - `+` every finding added and `-` every finding removed, with its
    checkout, function and line;
  - `~` every finding that is the same one (analysis, title, severity,
    function and line) with another detail, label, help or related
    frames, and under it the lines that went (`-`) and came (`+`);
  - a `not verified` section naming each checkout the diff cannot speak
    for, and why: an analysis degraded in the run (its findings are
    compared on neither side), the checkout could not be analyzed, or it
    has no baseline to compare with.

  The task fails when anything is not verified. `--allow-degraded` lets
  degraded analyses pass (they are still listed); nothing lets the
  others pass. The line saying no finding moved is printed only when
  none did and everything was verified. A baseline recorded before
  details were kept still loads: its findings are reported added or
  removed, never changed, and the diff says so once.

  ## milestone

  `milestone` is `diff` over a part of the corpus
  (`test/corpus/milestone.exs`, `Argus.Corpus.milestone/0`): the
  checkouts that between them hold every kind of finding the whole corpus
  holds. It is the report to read once a milestone that changed
  extractors, tables or rules is done, not a step of every change: most
  of the corpus is the same finding at another commit of the same
  project, and the fixtures say sooner whether a pattern is still
  reported. It takes `diff`'s options, and `--all` to compare every
  checkout after all. What it prints is for a person to judge; like
  `diff`, it fails only when something could not be verified.

  ## Baselines

  Take a baseline before changing a rule, and `diff` after says what the
  change did to every tree, not only to the pairs it was written for;
  `accept` once those moves are the intended ones. A baseline is kept
  in two places:

  - per argus worktree, beside each checkout
    (`<checkout>/.argus/baseline-<worktree>`): what a plain `diff`
    compares with, recorded by a checkout's first run and by `accept`;
  - per argus commit, when the tree is clean (nothing uncommitted or
    untracked, no `ARGUS_ROUX_PATH`), under
    `<corpus root>/.baselines/<commit>/<environment>/`, shared by every
    worktree: what `diff --base REV` compares with. `<environment>` is
    the Elixir and OTP release and the Mix environment.

  So a new worktree needs no `accept` of its own to see what its change
  moved: `mix argus.corpus diff --base main` compares with what a clean
  checkout of `main` recorded, and fails, saying how to record it, when
  none did. `accept` and `diff --base` do not move each other's
  baselines: `--base` records nothing.

  ## Narrowing and widening

  `ARGUS_CORPUS_ONLY` narrows `fetch`, `tally`, `diff` and `accept` to
  some pairs' checkouts (substrings of an issue's name, comma-separated).
  `ARGUS_CORPUS_SETS=/path/to/sets.exs` adds beam sets no pair pins to
  `tally`, `diff` and `accept`: the file evaluates to
  `[{name, [beam path]}]`, and each set is a checkout with baselines of
  its own (`Argus.Corpus.sets/0`); `ARGUS_CORPUS_ONLY` narrows them by
  name. A set's baseline remembers the beams it was recorded from, and
  is not verified against others.

  Every checkout's graph is kept in its manifest, over the shared blob
  store (`Argus.Corpus.manifest/1`); `argus gc` collects the store (the
  former `prune`), and every driver run collects it once a day.
  """

  use Mix.Task

  @usage "usage: mix argus.corpus fetch | tally [--title SUBSTRING] | " <>
           "diff [--base REV] [--allow-degraded] | " <>
           "milestone [--base REV] [--allow-degraded] [--all] | accept"

  alias Argus.Corpus
  alias Argus.Corpus.Baseline
  alias Argus.Corpus.BaselineError

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.config")

    case args do
      ["fetch" | _] ->
        fetch()

      ["tally" | rest] ->
        tally(rest)

      ["diff" | rest] ->
        diff(rest, [])

      ["milestone" | rest] ->
        diff(rest, all: :boolean)

      ["accept"] ->
        accept()

      ["prune" | _rest] ->
        Mix.raise("mix argus.corpus prune is gone: `argus gc` collects the blob store")

      _ ->
        Mix.raise(@usage)
    end
  rescue
    error in [BaselineError, Corpus.SetsError] -> Mix.raise("argus: " <> Exception.message(error))
  end

  defp fetch do
    for pair <- Corpus.selected(), side <- [:pre, :fix], Corpus.checkout(pair, side) do
      co = Corpus.checkout(pair, side)

      case Corpus.ensure(pair, side) do
        {:ok, beams} -> Mix.shell().info("#{co.name}: #{length(beams)} beams")
        {:skip, why} -> Mix.shell().info("#{co.name}: skipped, #{why}")
        {:error, why} -> Mix.shell().error("#{co.name}: #{why}")
      end
    end

    :ok
  end

  # `milestone` is a diff that takes `--all`, and without it compares the
  # milestone's checkouts alone.
  defp diff(args, more) do
    {opts, rest, invalid} =
      OptionParser.parse(args, strict: [base: :string, allow_degraded: :boolean] ++ more)

    if rest != [] or invalid != [], do: Mix.raise(@usage)

    targets =
      if more == [] or Keyword.get(opts, :all, false) do
        Corpus.targets()
      else
        {targets, missing} = Corpus.milestone_targets()

        for name <- missing do
          Mix.shell().error("#{name}: named by the milestone, and no pair pins it")
        end

        targets
      end

    # Resolved before anything is analyzed: a base with no baseline fails
    # in a second, not after the run.
    {source, against} =
      case Keyword.get(opts, :base) do
        nil ->
          {[commit: commit_dir(:quiet)], "the baseline"}

        rev ->
          dir = Baseline.base_dir!(rev, environment())
          {[base: dir], "the baseline of #{rev} (#{Path.basename(Path.dirname(dir))})"}
      end

    outcomes =
      for {co, result} <- analyzed(targets) do
        case result do
          {:ok, records, degraded} ->
            options = [degraded: degraded, inputs: Corpus.inputs(co)] ++ source
            {co, {Baseline.compare(co, records, options), degraded}}

          {:error, why} ->
            {co, {:error, why}}
        end
      end

    conclude(Baseline.summary(outcomes, against: against), opts)
  end

  @doc false
  # Prints a diff's summary, and fails when something in it was not
  # verified: a degraded analysis unless `allow_degraded`, anything else
  # always. A diff that could not look is not one that found nothing.
  @spec conclude(Baseline.summary(), keyword()) :: :ok
  def conclude(%{lines: lines, unverified: unverified}, opts) do
    Enum.each(lines, &Mix.shell().info(&1))
    allow? = Keyword.get(opts, :allow_degraded, false)

    case Enum.reject(unverified, fn {_name, _reason, degraded?} -> degraded? and allow? end) do
      [] ->
        :ok

      failing ->
        hint =
          if Enum.all?(failing, &elem(&1, 2)),
            do: " (--allow-degraded passes degraded analyses)",
            else: ""

        Mix.raise("argus: #{length(failing)} corpus comparison(s) not verified" <> hint)
    end
  end

  # A run in which an analysis degraded reported nothing for it: taking
  # it would record its findings as gone.
  defp accept do
    commit = commit_dir(:say)
    results = analyzed(Corpus.targets())

    accepted =
      for {co, {:ok, records, []}} <- results do
        Baseline.write!(co, records, commit: commit, inputs: Corpus.inputs(co))
      end

    Mix.shell().info("argus: took #{length(accepted)} checkout(s)' findings as the baseline")

    case commit do
      nil -> :ok
      dir -> Mix.shell().info("argus: and as this commit's, in #{dir}")
    end

    refuse_left(results)
  end

  @doc false
  # A checkout `accept` left out keeps the baseline it had, and the next
  # `diff` compares that old baseline with new findings: say which, and
  # fail, as `conclude/2` does for a comparison that could not look.
  @spec refuse_left([{%{name: String.t()}, term()}]) :: :ok
  def refuse_left(results) do
    case for({co, result} <- results, not match?({:ok, _records, []}, result), do: co.name) do
      [] ->
        :ok

      left ->
        Mix.raise(
          "argus: #{length(left)} checkout(s) were not taken, an analysis of theirs having " <>
            "degraded or failed, and keep the baseline they had: #{Enum.join(left, ", ")}"
        )
    end
  end

  defp environment, do: Baseline.environment(Mix.env())

  # Where this tree's baselines are also kept, for every worktree at its
  # commit; nil when the tree is not a commit's, which `accept` says.
  defp commit_dir(say) do
    case Baseline.commit() do
      {:ok, sha} ->
        Baseline.commit_dir(sha, environment())

      {:dirty, why} ->
        if say == :say do
          Mix.shell().info("argus: #{why}: the baseline is recorded for this worktree alone")
        end

        nil
    end
  end

  # Each target's records and the analyses that degraded in its run, or
  # why it could not be analyzed; one this machine cannot build is said
  # and left out, its baseline untouched.
  defp analyzed(targets) do
    targets
    |> Corpus.analyze_all(fn
      co, {:ok, results} -> {:ok, Baseline.records(co, results), Baseline.degraded(results)}
      _co, other -> other
    end)
    |> Enum.flat_map(fn
      {co, {:ok, _records, degraded} = result} ->
        if degraded != [] do
          Mix.shell().error(
            "#{co.name}: #{inspect(degraded)} degraded; their findings are not compared"
          )
        end

        [{co, result}]

      {co, {:skip, why}} ->
        Mix.shell().info("#{co.name}: skipped, #{why}")
        []

      {co, {:error, why}} ->
        Mix.shell().error("#{co.name}: #{format_error(why)}")
        [{co, {:error, format_error(why)}}]
    end)
  end

  defp tally(args) do
    {opts, _, _} = OptionParser.parse(args, strict: [title: :string])
    filter = Keyword.get(opts, :title)

    rows =
      Corpus.targets()
      |> Corpus.analyze_all(&rows(&1, filter))
      |> Enum.flat_map(fn
        {co, {:ok, rows}} ->
          for {a, t, mfa} <- rows, do: {a, t, co.name, mfa}

        {co, {:skip, why}} ->
          Mix.shell().info("#{co.name}: skipped, #{why}")
          []

        {co, {:error, why}} ->
          Mix.shell().error("#{co.name}: #{format_error(why)}")
          []
      end)

    if filter do
      Enum.each(rows, fn {a, t, name, mfa} ->
        Mix.shell().info("#{name}  #{a}  #{inspect(mfa)}  #{t}")
      end)
    else
      rows
      |> Enum.frequencies_by(fn {a, t, _, _} -> {a, t} end)
      |> Enum.sort_by(fn {{a, t}, n} -> {-n, a, t} end)
      |> Enum.each(fn {{a, t}, n} ->
        Mix.shell().info(
          String.pad_leading(to_string(n), 5) <>
            "  " <> String.pad_trailing(to_string(a), 26) <> t
        )
      end)
    end

    :ok
  end

  # Only the columns the tally prints leave the analyzing task.
  defp rows({:ok, results}, filter) do
    rows =
      for finding <- results.findings,
          filter == nil or String.contains?(finding.title, filter),
          do: {finding.analysis, finding.title, finding.mfa}

    {:ok, rows}
  end

  defp rows(failed, _filter), do: failed

  defp format_error(why) when is_binary(why), do: why
  defp format_error(why), do: inspect(why)
end
