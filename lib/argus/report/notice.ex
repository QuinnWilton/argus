defmodule Argus.Report.Notice do
  @moduledoc """
  What a reader of the findings should know about the run itself, in one
  wording for every frontend: the Mix compiler shows a notice as a
  diagnostic of the project, `mix argus` and the escript print it on
  stderr before the findings (`Argus.Report.Text`), and the rebar3 plugin
  relays the escript.

  The kinds:

    * `:engine_unavailable` — this machine has no FlowLog engine to run
      the analyses in (no Rust, one too old, a build or a download that
      failed), so they were not run. One notice for the run, however
      many analyses it names;
    * `:degraded` — an analysis failed and reported nothing (its engine
      failed or timed out, a stage it reads failed, its rules and argus's
      code are out of step);
    * `:builder_crashed` — an analysis reported, but its finding builder
      raised on some of its rows, which are shown with their raw
      columns;
    * `:extraction_error` — a step of extraction failed on a module, and
      the analyses ran without those facts;
    * `:duplicate` — a module more than one ebin defines, and which beam
      was analyzed;
    * `:points_to_selective` — the points-to stage outgrew its budget
      and ran selective;
    * `:points_to_field_insensitive` — it outgrew the budget selective
      too, and ran field-insensitive;
    * `:values_unknown` — the values stage outgrew its budget and ran
      knowing no value;
    * `:uncollected` — the blob store has not been collected for a
      month;
    * `:stale` — sources newer than their beams (the escript, which
      never builds): the findings are about the code as last built;
    * `:unused_ignore` — an `ignore: [findings: ...]` entry that left
      nothing out: the finding it was written for is gone, or it names
      another place than the one the finding is reported in.
  """

  alias Argus.Driver.Result

  @enforce_keys [:kind, :severity, :message]
  defstruct @enforce_keys

  @type kind ::
          :engine_unavailable
          | :degraded
          | :builder_crashed
          | :extraction_error
          | :duplicate
          | :points_to_selective
          | :points_to_field_insensitive
          | :values_unknown
          | :uncollected
          | :stale
          | :unused_ignore

  @type t :: %__MODULE__{
          kind: kind(),
          severity: Argus.Findings.severity(),
          message: String.t()
        }

  @doc """
  The notices of a driver run: one for each reason the machine had no
  engine (`Argus.Driver.Result.engine_unavailable/1`), one for each
  analysis that degraded, one for each whose finding builder raised on
  a row, the run's own (`Argus.Driver.Result` notices), and one for
  each `ignore: [findings: ...]` entry that left out none of its
  analysis's findings, in that order. An entry whose analysis did not
  report (not run, or degraded) is not judged.

  `engine` says how loud a machine without the engines is: `:warn` a
  warning, `:require` an error (the two values of the configuration's
  `engine:`, which is the default), and `:needed` an error worded for a
  run that was asked for the findings and has none to give (`mix
  argus`, the escript). `cwd` is what the paths in a duplicate's notice
  are relative to.
  """
  @spec from_result(Result.t(), Argus.Config.t(), String.t(), :warn | :require | :needed | nil) ::
          [t()]
  def from_result(%Result{} = result, %Argus.Config{} = config, cwd, engine \\ nil) do
    engine = engine || config.engine
    rest = Enum.reject(result.notices, &match?({:engine_unavailable, _reason}, &1))

    Enum.map(Result.engine_unavailable(result), &engine_unavailable(engine, &1)) ++
      Enum.map(Result.degraded(result), &degraded/1) ++
      Enum.map(Result.builder_failures(result), &builder_crashed/1) ++
      Enum.map(rest, &of(&1, cwd)) ++
      Enum.map(unused_ignores(result, config), &unused_ignore(config, &1))
  end

  # An entry naming a set of analyses is judged only when every one that
  # ran reported: the one it was written for may be the one that degraded.
  defp unused_ignores(result, config) do
    for %{analyses: analyses} = ignored <- config.ignore_findings,
        outcomes = Enum.map(analyses, &result.located[&1]),
        not Enum.any?(outcomes, &match?({:error, _}, &1)),
        reported = for({:ok, located} <- outcomes, do: located),
        reported != [],
        not Enum.any?(List.flatten(reported), &matched?(ignored, &1.finding)),
        do: ignored
  end

  # At any place the finding is reported: its own, or a caller folded
  # into it, which the entry leaves out as it does a finding of its own.
  defp matched?(ignored, finding) do
    finding
    |> Argus.Findings.Inlined.places()
    |> Enum.any?(&Argus.Config.ignore_matches?(ignored, &1))
  end

  defp of({:extraction_error, error}, _cwd), do: extraction_error(error)
  defp of({:duplicate, duplicate}, cwd), do: duplicate(duplicate, cwd)
  defp of({:points_to_selective, hubs}, _cwd), do: points_to_selective(hubs)

  defp of({:points_to_field_insensitive, objects}, _cwd),
    do: points_to_field_insensitive(objects)

  defp of(:values_unknown, _cwd), do: values_unknown()
  defp of({:uncollected, root}, _cwd), do: uncollected(root)

  @doc """
  This machine has no engine for the whole run (`analyses: :all`) or
  for some analyses (`Argus.FlowLog.Toolchain`): what was not run, why,
  and what to do about it. A warning under `engine: :warn`, which lets
  a build go on without argus's findings; an error under `:require`,
  and for a run that was asked for the findings (`:needed`).

  Not a degradation (`degraded/1`): nothing went wrong in an analysis,
  and a project is not broken by the machine it is built on.
  """
  @spec engine_unavailable(:warn | :require | :needed, %{
          analyses: :all | [atom()],
          reason: term()
        }) :: t()
  def engine_unavailable(mode, %{analyses: analyses, reason: reason}) do
    why = reason |> Argus.FlowLog.describe_error() |> sentence()
    what = "#{not_run(analyses)}: this machine has no FlowLog engine#{for_them(analyses)}. "

    case mode do
      :warn ->
        notice(
          :engine_unavailable,
          :warning,
          "argus " <>
            what <>
            why <>
            " The build goes on without #{its(analyses)} findings; set engine: :require " <>
            "in argus's configuration to make this an error."
        )

      :require ->
        notice(
          :engine_unavailable,
          :error,
          "argus is configured with engine: :require, and " <> what <> why
        )

      :needed ->
        notice(:engine_unavailable, :error, "argus " <> what <> why)
    end
  end

  defp not_run(:all), do: "ran no analysis"
  defp not_run([analysis]), do: "did not run the #{analysis} analysis"
  defp not_run(analyses), do: "did not run the #{Enum.join(analyses, ", ")} analyses"

  defp for_them(:all), do: ""
  defp for_them([_analysis]), do: " for it"
  defp for_them(_analyses), do: " for them"

  defp its(:all), do: "argus's"
  defp its([_analysis]), do: "its"
  defp its(_analyses), do: "their"

  # What follows the reason (a notice's advice) starts a sentence.
  defp sentence(message) do
    if String.ends_with?(message, [".", "!", "?"]), do: message, else: message <> "."
  end

  @doc """
  An analysis that failed and reported nothing. An error: a run that
  says nothing of an analysis it was asked for has not passed, so the
  escript and `mix argus` exit 3 for it and the `:argus` compiler fails
  the build.
  """
  @spec degraded(%{analysis: atom(), reason: term()}) :: t()
  def degraded(%{analysis: analysis, reason: reason}) do
    notice(
      :degraded,
      :error,
      "the #{analysis} analysis degraded and reported nothing: " <> describe(reason)
    )
  end

  @doc """
  An analysis whose finding builder raised on some of its rows: it
  reported, those rows with their raw columns. An error, as an analysis
  that degraded is (`degraded/1`): the report is not what the analysis
  would say.
  """
  @spec builder_crashed(Argus.Findings.degradation()) :: t()
  def builder_crashed(%{detail: detail}), do: notice(:builder_crashed, :error, detail)

  @doc """
  What extraction could not do on a module: the analyses ran on partial
  facts, so a finding that needed the rest may be missing. Distinct from
  an analysis that degraded, which reported nothing: a warning, which
  fails no build, while a run asked for the findings ends with status 3
  for it (`Argus.CLI.report/6`), since it gave fewer than there are.
  """
  @spec extraction_error(Result.extraction_error()) :: t()
  def extraction_error(%{name: name, step: "module", reason: reason}) do
    notice(
      :extraction_error,
      :warning,
      "#{name} could not be extracted (#{reason}); the analyses ran without its facts, " <>
        "so findings that involve it may be missing"
    )
  end

  def extraction_error(%{name: name, step: "pipeline", reason: reason}) do
    notice(
      :extraction_error,
      :warning,
      "#{name} lost all its facts in extraction (#{reason}); the analyses ran without them, " <>
        "so findings that involve it may be missing — the next run extracts it again"
    )
  end

  def extraction_error(%{name: name, step: step, reason: reason}) do
    notice(
      :extraction_error,
      :warning,
      "#{name}: the #{step} extraction step failed (#{reason}); the analyses ran on the rest " <>
        "of its facts, so findings that needed that step's may be missing"
    )
  end

  @doc """
  A module more than one scanned ebin defines (`include_deps`): which
  beam is analyzed, and which are not.
  """
  @spec duplicate(Result.duplicate(), String.t()) :: t()
  def duplicate(%{module: module, used: used, shadowed: shadowed}, cwd) do
    notice(
      :duplicate,
      :warning,
      "#{inspect(module)} is defined in more than one ebin; analyzing " <>
        "#{Argus.Report.relative(used, cwd)} and not " <>
        Enum.map_join(shadowed, ", ", &Argus.Report.relative(&1, cwd))
    )
  end

  @doc """
  The points-to stage outgrew its budget and ran selective: the hub
  objects it resolved field-insensitively have a sound superset of
  their full rows, so a finding about one of them may be a false alarm.
  """
  @spec points_to_selective([String.t()]) :: t()
  def points_to_selective(hubs) do
    count = length(hubs)

    notice(
      :points_to_selective,
      :info,
      "the points-to stage outgrew its budget and ran selective: " <>
        "#{count} hub #{if count == 1, do: "object (a process or table) was", else: "objects (processes or tables) were"} " <>
        "resolved field-insensitively, so findings about " <>
        "#{if count == 1, do: "it", else: "them"} may include some that cannot happen"
    )
  end

  @doc """
  The points-to stage outgrew its budget selective too and ran
  field-insensitive: every object resolved that way, so a finding about
  any process may be a false alarm.
  """
  @spec points_to_field_insensitive([String.t()]) :: t()
  def points_to_field_insensitive(objects) do
    notice(
      :points_to_field_insensitive,
      :info,
      "the points-to stage outgrew its budget, selective too, and ran field-insensitive: " <>
        "every process and table (#{length(objects)}) was resolved " <>
        "field-insensitively, so findings about any of them may include some " <>
        "that cannot happen"
    )
  end

  @doc """
  The values stage outgrew its budget and ran knowing no value: every
  parameter's set of literals is unknown, so a finding that names a
  value a parameter is passed may be missing, and one an unknown value
  allows may be reported.
  """
  @spec values_unknown() :: t()
  def values_unknown do
    notice(
      :values_unknown,
      :info,
      "the values stage outgrew its budget and ran knowing no value: " <>
        "findings about the literals a function is passed (table names, " <>
        "registered names, timer messages) may be missing"
    )
  end

  @doc """
  An `ignore: [findings: ...]` entry that left nothing out: no finding
  of its analysis is reported in the module or function it names.
  """
  @spec unused_ignore(Argus.Config.t(), Argus.Config.ignored_finding()) :: t()
  def unused_ignore(%Argus.Config{} = config, %{entry: {analysis, _} = entry}) do
    ctx = Argus.ConfigError.context(config.origin)

    notice(
      :unused_ignore,
      :warning,
      "ignore findings entry #{Argus.ConfigError.show(ctx, entry)} left nothing out: no " <>
        "#{analysis} finding is reported there now. Remove it, or name the module or " <>
        "function the finding is reported in, which its help shows"
    )
  end

  @doc """
  The blob store at `root` has not been collected for a month. No run
  collects it (`Argus.Store`), so it holds what no run will read again
  until someone asks.
  """
  @spec uncollected(Path.t()) :: t()
  def uncollected(root) do
    notice(
      :uncollected,
      :info,
      "argus's store (#{root}) has not been collected for a month: `mix argus.gc` " <>
        "(`argus gc` outside Mix) removes what no run will read again"
    )
  end

  @doc """
  Sources newer than their beams, or without one (`Argus.Project.stale/1`):
  the findings are about the code as last built, and `build` builds it.
  """
  @spec stale([Path.t()], String.t() | nil) :: t()
  def stale(sources, build) do
    count = length(sources)
    {shown, rest} = Enum.split(sources, 3)
    listed = Enum.join(shown, ", ") <> if(rest == [], do: "", else: ", and #{length(rest)} more")

    notice(
      :stale,
      :warning,
      "#{count} #{if count == 1, do: "source is", else: "sources are"} newer than " <>
        "#{if count == 1, do: "its beam", else: "their beams"} (#{listed}): the findings are " <>
        "about the code as last built" <> if(build, do: "; run `#{build}` first", else: "")
    )
  end

  defp notice(kind, severity, message),
    do: %__MODULE__{kind: kind, severity: severity, message: message}

  defp describe({:points_to, reason}), do: "its points-to stage failed: " <> describe(reason)
  defp describe({:values, reason}), do: "its values stage failed: " <> describe(reason)
  defp describe(reason), do: Argus.FlowLog.describe_error(reason)
end
