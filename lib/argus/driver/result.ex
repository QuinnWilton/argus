defmodule Argus.Driver.Result do
  @moduledoc """
  What one run of the driver found, for a frontend to render.

    * `located` — each analysis run: its findings placed in the source
      (`Argus.Located`), or why it degraded and reported nothing (the
      engine failed or timed out, a stage it reads failed, its rules
      and argus's code are out of step). An analysis the run did not
      solve (no engines here, `engine: :warn`) is not there.
    * `failures` — by analysis, the rows its finding builder raised on
      (`t:Argus.Findings.Build.failure/0`): the analysis reported, each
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

    * `:engine_unavailable` — the FlowLog engines cannot be built or run
      on this machine (`Argus.FlowLog.Toolchain`): nothing was solved.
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
          :engine_unavailable
          | {:extraction_error, extraction_error()}
          | {:duplicate, duplicate()}
          | {:uncollected, Path.t()}
          | Argus.Findings.notice()

  @type t :: %__MODULE__{
          located: %{optional(atom()) => {:ok, [Argus.Located.t()]} | {:error, term()}},
          failures: %{optional(atom()) => [Argus.Findings.Build.failure()]},
          notices: [notice()],
          changed?: boolean(),
          timings: [Argus.Findings.ran_entry()]
        }

  @doc "The analyses that degraded, with why."
  @spec degraded(t()) :: [%{analysis: atom(), reason: term()}]
  def degraded(%__MODULE__{located: located}) do
    for {analysis, {:error, reason}} <- Enum.sort(located),
        do: %{analysis: analysis, reason: reason}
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

  @doc "Whether the run could not solve: the engines are unavailable here."
  @spec engine_unavailable?(t()) :: boolean()
  def engine_unavailable?(%__MODULE__{notices: notices}), do: :engine_unavailable in notices
end
