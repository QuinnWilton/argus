defmodule Argus.Mutation.RuleMutationTest do
  @moduledoc """
  Rule mutation coverage: which of an analysis's rules and body
  literals the tests hold. Not part of the suite:

      ARGUS_MUTATE=shutdown mix test --only mutation

  Every rule of the analysis's own rule modules is changed once in
  each way `Argus.Test.Mutation` knows, and the changed program is
  solved over every fixture module the suite compiles (the kinds
  fixtures, the soundness and exclusion fixtures, the flat ones) and
  over the scenarios three runs' seeds choose of the analysis's
  classes (`Argus.Test.Scenarios.slice/3`; the whole product of some
  classes is thousands of modules a solve), in one solve. A mutant is
  then one of:

    * **killed**: a scenario's property fails that held, or holds
      that failed. The generated layer holds the rule. Where the
      first seed's slice does not notice and another's does, it is
      **killed_other**: held by some runs and not by every one.
    * **fixtures**: no scenario notices, and a finding of some
      fixture module moves. The rule is held only where a test says
      what that module is reported as; the modules are listed, so
      that a test file is known to be superseded when no mutant is
      left that only its fixtures see.
    * **detail**: no finding comes or goes, and one of a fixture
      module reads otherwise: its prose, its severity, or the frames
      an evidence relation gives it. The rule is held where a test
      reads the finding itself and not only its kind and place.
    * **survives**: no finding of either moves. The rule or literal
      is text no program here needs: delete it, or write the scenario
      that needs it. (A test of an intermediate relation's rows may
      still hold it: the report is of findings.)
    * **priors**: no finding moves, and the rule's body reads a
      relation of the priors, which the run solves without: the rule
      derives nothing here either way, so the run cannot say.
    * **stillborn**: the checker or the engine refuses the changed
      program, which is no mutant.

  The report is written to `ARGUS_MUTATE_OUT` (a directory; by default
  one under the system's temporary directory, named when the run
  ends): `<analysis>.tsv`, a line a mutant, and `<analysis>.md`, the
  tallies and the mutants that are not killed.

  `ARGUS_MUTATE` is a comma-separated list of analyses.
  `ARGUS_MUTATE_FIXTURES=kinds` solves the kinds fixtures alone, a
  tenth of the modules: enough to ask what holds the kinds tests'
  fixtures, and several times quicker.
  `ARGUS_MUTATE_ONLY` keeps the mutants whose description contains
  the text (a file's name, a relation's); `ARGUS_MUTATE_EVERY=n` keeps
  every nth, for a quick look.
  """

  use ExUnit.Case, async: false

  alias Argus.Test.Metamorphic
  alias Argus.Test.Mutation
  alias Argus.Test.Scenarios

  @moduletag :flowlog
  @moduletag :mutation
  @moduletag timeout: :infinity

  @exceptions Scenarios.read_exceptions(Path.expand("../kinds/scenario_exceptions.exs", __DIR__))

  test "mutants of the analyses ARGUS_MUTATE names" do
    analyses =
      "ARGUS_MUTATE"
      |> System.get_env("")
      |> String.split(",", trim: true)
      |> Enum.map(&String.to_atom/1)

    assert analyses != [], "name the analyses to mutate: ARGUS_MUTATE=shutdown,races"

    out =
      System.get_env("ARGUS_MUTATE_OUT") ||
        Path.join(System.tmp_dir!(), "argus_mutation_#{System.os_time(:second)}")

    File.mkdir_p!(out)
    dir = Argus.Test.Files.tmp_dir!("argus_mutation")
    fixtures = fixture_beams()

    for analysis <- analyses do
      report = run(analysis, fixtures, dir)
      File.write!(Path.join(out, "#{analysis}.tsv"), tsv(report))
      File.write!(Path.join(out, "#{analysis}.md"), summary(analysis, report))
      IO.puts(summary(analysis, report, brief: true))
    end

    IO.puts("The mutation reports are in #{out}")
  end

  defp run(analysis, fixtures, dir) do
    root = Mutation.root(analysis)
    slice = MapSet.new(Scenarios.slice(analysis, 1, @exceptions))

    scenarios =
      Enum.uniq(for seed <- 1..3, s <- Scenarios.slice(analysis, seed, @exceptions), do: s)

    built = if scenarios == [], do: nil, else: Scenarios.build(scenarios, dir: dir)
    beams = fixtures ++ if(built, do: built.program.beams, else: [])
    observe = &observe(analysis, &1, beams, built)

    {:ok, copy, made} = Mutation.compile(:none, root, "Base")
    {:ok, base} = observe.(copy)
    Mutation.purge(made)

    # The copy reports what the built-in does, or nothing below means anything.
    builtin =
      for %{kind: kind} = finding <- Metamorphic.findings(fixtures, analyses: [analysis]),
          {module, function, arity} <- [where(finding)],
          into: MapSet.new(),
          do: {analysis, kind, inspect(module), function, arity}

    assert builtin == base.places,
           "#{analysis}'s rule module, copied, reports the fixtures otherwise than the built-in"

    assert MapSet.size(base.failing) == 0,
           "#{analysis}'s scenarios fail before any mutation: #{inspect(base.failing)}"

    root
    |> mutants()
    |> Enum.with_index()
    |> Task.async_stream(
      fn {mutant, index} ->
        verdict =
          case Mutation.compile(mutant, root, "M#{index}") do
            {:stillborn, message} ->
              {:stillborn, message |> String.split("\n") |> hd()}

            {:ok, copy, made} ->
              verdict = verdict(observe.(copy), base, slice)
              Mutation.purge(made)
              without_priors(verdict, mutant)
          end

        {mutant, verdict}
      end,
      max_concurrency: max(div(System.schedulers_online(), 2), 1),
      timeout: :infinity,
      ordered: true
    )
    |> Enum.map(fn {:ok, result} -> result end)
  end

  # The mutants of the analysis's own rule modules that the run was
  # asked for.
  defp mutants(root) do
    only = System.get_env("ARGUS_MUTATE_ONLY")
    every = String.to_integer(System.get_env("ARGUS_MUTATE_EVERY", "1"))

    root
    |> Mutation.own()
    |> Enum.flat_map(&Mutation.mutants/1)
    |> Enum.filter(&(only == nil or String.contains?(Mutation.describe(&1), only)))
    |> Enum.take_every(every)
  end

  # What the rule module `rules` reports of the fixtures (which
  # findings, and each whole) and which scenario properties fail.
  defp observe(analysis, rules, beams, built) do
    # A mutant that makes a relation a product of two can run for as
    # long as it is let: half a minute says it does not run.
    opts = [store: Metamorphic.store(), priors: :off, timeout: 30_000]

    with {:ok, findings} <- Mutation.findings(analysis, rules, beams, opts) do
      # A fixture module's findings, by its name as written; a
      # scenario's are judged.
      whole =
        for finding <- findings,
            {module, _function, _arity} <- [where(finding)],
            not String.starts_with?(inspect(module), "Argus.Morph."),
            into: MapSet.new(),
            do: finding

      places =
        MapSet.new(whole, fn %{kind: kind} = finding ->
          {module, function, arity} = where(finding)
          {analysis, kind, inspect(module), function, arity}
        end)

      {:ok, %{places: places, whole: whole, failing: failing(built, findings)}}
    end
  end

  # Where a finding is: its function, or its module alone where it is
  # of no function (a supervisor listed as a worker), or nowhere.
  defp where(%{mfa: {_module, _function, _arity} = mfa}), do: mfa
  defp where(%{mfa: nil, module: module}) when module != nil, do: {module, :module, -1}
  defp where(_finding), do: nil

  defp failing(nil, _findings), do: MapSet.new()

  defp failing(built, findings) do
    built
    |> Scenarios.judge(findings, exceptions: @exceptions)
    |> MapSet.new(fn {knobs, property, _text} -> {knobs, property} end)
  end

  # The run solves with the priors off, so a rule whose body reads one
  # derives nothing in it, mutated or not: its survival says nothing of
  # the tests.
  defp without_priors({:survives, moved, changed}, %{priors?: true}),
    do: {:priors, moved, changed}

  defp without_priors(verdict, _mutant), do: verdict

  # What a mutant is, by what it was observed to report beside what
  # the rules as written do.
  defp verdict({:error, reason}, _base, _slice),
    do: {:stillborn, "does not run: " <> String.slice(inspect(reason), 0, 200)}

  defp verdict({:ok, seen}, base, slice) do
    moved = Metamorphic.differences(base.places, seen.places)
    changed = MapSet.symmetric_difference(base.failing, seen.failing)

    reworded =
      for finding <- MapSet.symmetric_difference(base.whole, seen.whole),
          {module, _, _} = where(finding),
          into: %{},
          do: {inspect(module), %{lost: [], gained: []}}

    cond do
      Enum.any?(changed, fn {knobs, _} -> knobs in slice end) -> {:killed, moved, changed}
      MapSet.size(changed) > 0 -> {:killed_other, moved, changed}
      moved != %{} -> {:fixtures, moved, changed}
      reworded != %{} -> {:detail, reworded, changed}
      true -> {:survives, moved, changed}
    end
  end

  # Every fixture module the suite compiles into its build: the
  # programs the example tests are about. A fixture is a module whose
  # source is a file under `test/fixtures`, whatever it is named and
  # whichever language it is written in: the soundness fixtures are
  # named as the reviews that wrote them were (`S2c.`, `Probe.`,
  # `Rows.`), several are Erlang, and a derived `Inspect`
  # implementation is the protocol's module, not the fixture's.
  defp fixture_beams do
    root = Path.expand("../fixtures", __DIR__) <> "/"
    kinds = root <> "kinds/"

    under =
      case System.get_env("ARGUS_MUTATE_FIXTURES", "all") do
        "all" -> root
        "kinds" -> kinds
      end

    for beam <- Path.wildcard(Path.join(Mix.Project.compile_path(), "*.beam")),
        source = source_of(beam),
        String.starts_with?(source, under),
        do: beam
  end

  # The file a beam was compiled from, as the compiler recorded it.
  defp source_of(beam) do
    case :beam_lib.chunks(String.to_charlist(beam), [:compile_info]) do
      {:ok, {_module, [compile_info: info]}} -> info |> Keyword.get(:source, ~c"") |> to_string()
      _error -> ""
    end
  end

  defp tsv(report) do
    for {mutant, verdict} <- report, into: "" do
      {status, modules, classes} =
        case verdict do
          {:stillborn, message} ->
            {"stillborn", message, ""}

          {status, moved, changed} ->
            {Atom.to_string(status), moved |> Map.keys() |> Enum.sort() |> Enum.join(" "),
             changed
             |> Enum.map(fn {knobs, _} -> knobs.class end)
             |> Enum.frequencies()
             |> Enum.map_join(" ", fn {class, count} -> "#{class}:#{count}" end)}
        end

      Enum.join([status, Mutation.describe(mutant), modules, classes], "\t") <> "\n"
    end
  end

  defp summary(analysis, report, opts \\ []) do
    tally = Enum.frequencies_by(report, fn {_mutant, verdict} -> elem(verdict, 0) end)
    count = &Map.get(tally, &1, 0)
    killed = count.(:killed) + count.(:killed_other)
    live = killed + count.(:fixtures) + count.(:detail) + count.(:survives) + count.(:priors)

    head =
      "# Rule mutation coverage: #{analysis}\n\n" <>
        "#{length(report)} mutants: #{count.(:stillborn)} stillborn, #{live} run. " <>
        "Of those run: #{killed} killed by a scenario (#{count.(:killed_other)} of them not " <>
        "by the first seed's slice), #{count.(:fixtures)} seen " <>
        "only in which fixture modules are reported, #{count.(:detail)} only in what a " <>
        "finding of theirs says, #{count.(:priors)} of a rule that reads the priors, " <>
        "which the run solves without, #{count.(:survives)} survive.\n"

    if Keyword.get(opts, :brief, false) do
      head
    else
      families =
        for {_mutant, {:fixtures, moved, _}} <- report,
            family <- moved |> Map.keys() |> Enum.map(&family/1) |> Enum.uniq(),
            reduce: %{} do
          tally -> Map.update(tally, family, 1, &(&1 + 1))
        end

      head <>
        "\n## Fixture families that alone see a mutant\n\n" <>
        Enum.map_join(Enum.sort_by(families, &(-elem(&1, 1))), "", fn {family, count} ->
          "- #{family}: #{count}\n"
        end) <>
        "\n## Seen only in the fixtures\n\n" <>
        listing(report, :fixtures) <>
        "\n## Surviving\n\n" <> listing(report, :survives)
    end
  end

  # The fixture file a module is of, near enough: its name's first
  # segments under the fixtures' roots.
  defp family(module) do
    case String.split(module, ".") do
      ["Argus", "Test", "Fixtures", "Kinds", family | _] -> "Kinds." <> family
      ["Argus", "Test", "Fixtures", family | _] -> family
      ["Argus", "Test", "Soundness", "Census", family | _] -> "Soundness.Census." <> family
      ["Argus", "Test", "Soundness", family | _] -> "Soundness." <> family
      ["Excl", family | _] -> "Excl." <> family
      [first | _] -> first
    end
  end

  defp listing(report, status) do
    for {mutant, {^status, moved, _changed}} <- report, into: "" do
      modules = moved |> Map.keys() |> Enum.sort() |> Enum.join(", ")
      "- #{Mutation.describe(mutant)}" <> if(modules == "", do: "", else: " [#{modules}]") <> "\n"
    end
  end
end
