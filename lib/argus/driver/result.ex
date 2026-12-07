defmodule Argus.Driver.Result do
  @moduledoc """
  What one run of the driver found, for a frontend to render.

    * `located` — each analysis run: its findings placed in the source
      (`Argus.Located`), or why it reported nothing: it degraded (the
      engine failed or timed out, a stage it reads failed, its rules
      and argus's code are out of step: `degraded/1`), or this machine
      has no engine for it (`engine_unavailable/1`). Where the machine
      has no toolchain at all, no analysis is there.
    * `failures` — by analysis, the rows its finding builder raised on
      (`t:Argus.Findings.failure/0`): the analysis reported, each
      such row among its findings with its raw columns, and a notice
      says so. Only the analyses that have any.
    * `notices` — what a reader of the findings should know about the
      run that is not a finding (`t:notice/0`). An analysis that
      degraded is not among them: `located` says so.
    * `changed?` — whether the run found anything moved since the last
      (a Mix compiler's `:ok` against `:noop`).
    * `timings` — what each analysis that reported cost the run, in the
      order the run names them (`t:Argus.Findings.ran_entry/0`, as
      `Argus.run_analyses/2`'s `ran`): `duration_ms`, and within it
      `load_ms`, the time a package's program took to write. The
      analyses run side by side, so the durations overlap; a warm run's
      are what finding the kept answers took.

  ## Notices

    * `{:engine_unavailable, reason}` — the FlowLog toolchain cannot be
      built, fetched or run on this machine (`Argus.FlowLog.Toolchain`),
      and why: nothing was solved.
    * `{:extraction_error, error}` — a step of extraction failed on a
      module (`step: "module"` when the module could not be extracted at
      all): the analyses ran without those facts, and a finding that
      needed them may be missing.
    * `{:duplicate, duplicate}` — a module more than one scanned ebin
      defines: which beam is analyzed, and which are passed over.
    * `{:points_to_selective, hubs}` — the points-to stage outgrew its
      budget and ran selective, resolving the hub objects `hubs`
      field-insensitively (a sound superset of their full rows).
    * `{:points_to_field_insensitive, objects}` — the selective stage
      outgrew the budget too, and the stage ran field-insensitive:
      every object (`objects`) resolved that way.
    * `:values_unknown` — the values stage outgrew its budget and ran
      knowing no value.
    * `{:uncollected, root}` — the store at `root` has not been
      collected for a month (`Argus.Store.collect/2`).

  The three before it are what a stage the analyses read ran as
  (`t:Argus.Findings.notice/0`), and `Argus.run_analyses/2` answers the
  same ones in its result's `notices`.
  """

  @enforce_keys [:located, :notices, :changed?]
  defstruct [:located, :notices, :changed?, failures: %{}, timings: []]

  @typedoc "A module extraction could not fully read."
  @type extraction_error :: %{
          module: module() | nil,
          name: String.t(),
          step: String.t(),
          reason: String.t()
        }

  @typedoc "A module more than one scanned ebin defines."
  @type duplicate :: %{module: module(), used: String.t(), shadowed: [String.t()]}

  @type notice ::
          {:engine_unavailable, reason :: term()}
          | {:extraction_error, extraction_error()}
          | {:duplicate, duplicate()}
          | {:uncollected, Path.t()}
          | Argus.Findings.notice()

  @type t :: %__MODULE__{
          located: %{optional(atom()) => {:ok, [Argus.Located.t()]} | {:error, term()}},
          failures: %{optional(atom()) => [Argus.Findings.failure()]},
          notices: [notice()],
          changed?: boolean(),
          timings: [Argus.Findings.ran_entry()]
        }

  @doc """
  The analyses that degraded, with why: each was solved, or should have
  been, and something went wrong. One this machine has no engine for is
  not among them (`engine_unavailable/1`).
  """
  @spec degraded(t()) :: [%{analysis: atom(), reason: term()}]
  def degraded(%__MODULE__{located: located}) do
    for {analysis, {:error, reason}} <- Enum.sort(located),
        not Argus.FlowLog.engine_unavailable?(reason),
        do: %{analysis: analysis, reason: reason}
  end

  @doc """
  What this machine had no engine for, each reason once: the whole run
  (`analyses: :all`, the toolchain itself being unavailable), or the
  analyses whose program needed an engine that could not be built
  (`Argus.FlowLog.engine_unavailable?/1`). Empty when every analysis
  had an engine.
  """
  @spec engine_unavailable(t()) :: [%{analyses: :all | [atom()], reason: term()}]
  def engine_unavailable(%__MODULE__{located: located, notices: notices}) do
    whole = for {:engine_unavailable, reason} <- notices, do: %{analyses: :all, reason: reason}

    some =
      for({analysis, {:error, reason}} <- Enum.sort(located), do: {analysis, reason})
      |> Enum.filter(fn {_analysis, reason} -> Argus.FlowLog.engine_unavailable?(reason) end)
      |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
      |> Enum.sort_by(fn {_reason, analyses} -> analyses end)
      |> Enum.map(fn {reason, analyses} -> %{analyses: analyses, reason: reason} end)

    whole ++ some
  end

  @doc """
  The analyses whose finding builder raised on some of their rows, with
  what a reader is told of it (`t:Argus.Findings.degradation/0`, as
  `Argus.run_analyses/2`'s `degraded` holds them).
  """
  @spec builder_failures(t()) :: [Argus.Findings.degradation()]
  def builder_failures(%__MODULE__{failures: failures}) do
    for {analysis, rows} <- Enum.sort(failures),
        entry <- Argus.Findings.Degradation.rows(analysis, rows),
        do: entry
  end

  @doc """
  What extraction could not do: each module it could not read, and each
  step that failed on one (an extractor that raised, a module that
  outlived its time). The analyses ran on the facts there were, so the
  report may lack a finding that needed the rest: a run that was asked
  for the findings says so and does not end as one that gave them all.
  """
  @spec extraction_errors(t()) :: [extraction_error()]
  def extraction_errors(%__MODULE__{notices: notices}),
    do: for({:extraction_error, error} <- notices, do: error)

  @doc "Whether the run solved nothing: the toolchain is unavailable here."
  @spec engine_unavailable?(t()) :: boolean()
  def engine_unavailable?(%__MODULE__{notices: notices}),
    do: Enum.any?(notices, &match?({:engine_unavailable, _reason}, &1))
end
