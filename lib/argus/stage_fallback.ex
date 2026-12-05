defmodule Argus.StageFallback do
  @moduledoc false

  # How the points-to stage is solved, whoever solves it: the full
  # program, the selective one in its place when the full fixpoint
  # outgrows its budget, and the field-insensitive one when even the
  # selective one does (`Argus.FactsDir.derive_points_to/2`
  # says why). Which one runs is a function of the facts, never of time:
  # the budget is the programs' `limit` statements (`Argus.Rules.Clientlib.PointsToStage`)
  # and nothing else, and the engine refuses a solve in which a relation
  # holds more rows than its limit (`{:refused, {:limitsize, ...}}`,
  # `Argus.FlowLog.Refusal`). That refusal is the budget outgrown; a
  # relation at exactly its limit fits. Any other refusal (a type's
  # `bound:`, `{:value_limit, ...}`) is no budget outgrown: no smaller
  # program is tried, and the stage fails with the refusal.
  #
  # The values stage (`Argus.Rules.Values`) is held to a budget the same
  # way, and runs `Argus.Rules.ValuesUnknown` past it: a program that knows no
  # value, so no consumer takes a truncated set for a complete one
  # (`values/4`).
  #
  # A facts directory's derivation (`Argus.FactsDir`) and the
  # query graph (`Argus.Graph.Solve`, over the blob store) each solve the
  # programs their own way and hand that to `points_to/5` or `values/4`,
  # so the policy is written once.

  require Logger

  @typedoc """
  Which program's outputs the stage has: the full one's, or the
  selective or field-insensitive one's with the hub objects its
  field-insensitive pass resolved (every object, for the
  field-insensitive one).
  """
  @type mode :: :full | {:selective, [String.t()]} | {:field_insensitive, [String.t()]}

  @typedoc """
  Solves a program over what the previous solve returned (the first
  time, what `points_to/5` was handed): `{:ok, results, solved}`, the
  program's outputs as rows by relation name (`hub_object` for the
  selective and field-insensitive points-to programs; the values stage
  reads none) and what the next solve goes on from, a refusal (a
  relation past its `limit` is the budget outgrown), or `{:error,
  reason}`.
  """
  @type solve(acc) :: (Path.t(), acc ->
                         {:ok, %{String.t() => [[String.t()]]}, acc}
                         | {:refused, Argus.FlowLog.Refusal.t()}
                         | {:error, term()})

  @doc """
  The points-to stage: `{:ok, solved, mode}` with what the solve whose
  outputs are the stage's returned, or `{:error, reason, solved}` with
  what the last solve returned (or `acc`), for the caller to clean up
  after. A selective or field-insensitive run is reported with a
  warning naming the hub objects it resolved field-insensitively; a
  failure is the caller's to report (`failed/2`).
  """
  @spec points_to(solve(acc), acc, Path.t(), Path.t(), Path.t()) ::
          {:ok, acc, mode()} | {:error, term(), acc}
        when acc: var
  def points_to(solve, acc, full_path, selective_path, field_insensitive_path) do
    steps = [
      full: full_path,
      selective: selective_path,
      # Its own pass has no row budget (`Argus.FactsDir`), so a program
      # it outgrows fails at the solve's timeout rather than over budget.
      field_insensitive: field_insensitive_path
    ]

    case first_within(solve, acc, steps) do
      {:ok, solved, :full, _results, []} ->
        {:ok, solved, :full}

      {:ok, solved, :selective, results, [full_over]} ->
        hubs = hub_objects(results)

        Logger.warning(
          "points-to: the full stage outgrew its budget (#{budget_summary(full_over)}); " <>
            "ran it selective, " <> hub_summary(hubs)
        )

        {:ok, solved, {:selective, hubs}}

      {:ok, solved, :field_insensitive, results, [full_over, selective_over]} ->
        objects = hub_objects(results)

        Logger.warning(
          "points-to: the full stage outgrew its budget (#{budget_summary(full_over)}), " <>
            "and so did the selective one (#{budget_summary(selective_over)}); " <>
            "ran it field-insensitive, resolving every object that way (#{length(objects)})"
        )

        {:ok, solved, {:field_insensitive, objects}}

      {:error, reason, acc} ->
        {:error, reason, acc}
    end
  end

  # A stage's programs in order, each solved over what the last one
  # returned, until one fits its budget: `{:ok, solved, step, results,
  # overs}` with the step that fit, its outputs, and what each step
  # before it outgrew, in the steps' order. The last step past its own
  # budget is `{:error, {:over_budget, over}, acc}`, and a failure of
  # any step is the stage's: no later program is tried.
  defp first_within(solve, acc, steps, overs \\ [])

  defp first_within(solve, acc, [{step, path} | rest], overs) do
    case attempt(solve, path, acc) do
      {:ok, solved, results} -> {:ok, solved, step, results, Enum.reverse(overs)}
      {:over, over, acc} when rest == [] -> {:error, {:over_budget, over}, acc}
      {:over, over, acc} -> first_within(solve, acc, rest, [over | overs])
      {:error, reason, acc} -> {:error, reason, acc}
    end
  end

  # One program's solve, over what the last one returned: `{:ok,
  # solved, results}` within the budget, `{:over, over, acc}` past it
  # with what to go on from, or `{:error, reason, acc}`. A solve that
  # answers is within the budget: the engine answers none in which a
  # relation holds more rows than its limit.
  defp attempt(solve, path, acc) do
    case solve.(path, acc) do
      {:ok, results, solved} ->
        {:ok, solved, results}

      # The engine stopped the fixpoint as a relation grew past its
      # limit: the budget outgrown, and the only place it is decided.
      {:refused, {:limitsize, relation, rows, limit}} ->
        {:over, [{relation, rows, limit}], acc}

      # No budget of the stage's: a smaller program would be refused
      # the same.
      {:refused, refusal} ->
        {:error, {:refused, refusal}, acc}

      {:error, reason} ->
        {:error, reason, acc}
    end
  end

  defp hub_objects(results),
    do: results |> Map.get("hub_object", []) |> List.flatten() |> Enum.sort()

  @doc """
  The values stage: `{:ok, solved, mode}` with what the solve whose
  outputs are the stage's returned, `:full` or `:unknown`, or `{:error,
  reason, solved}` as `points_to/5`. A run of the unknown program is
  reported with a warning.
  """
  @spec values(solve(acc), acc, Path.t(), Path.t()) ::
          {:ok, acc, :full | :unknown} | {:error, term(), acc}
        when acc: var
  def values(solve, acc, full_path, unknown_path) do
    case first_within(solve, acc, full: full_path, unknown: unknown_path) do
      {:ok, solved, :full, _results, []} ->
        {:ok, solved, :full}

      {:ok, solved, :unknown, _results, [over]} ->
        Logger.warning(
          "values: the stage outgrew its budget (#{budget_summary(over)}); " <>
            "every parameter's values are unknown"
        )

        {:ok, solved, :unknown}

      {:error, reason, acc} ->
        {:error, reason, acc}
    end
  end

  @doc """
  A failed stage degrades every analysis that reads it: said once here,
  whichever caller runs it. Returns `{:error, {stage, reason}}`.
  """
  @spec failed(:points_to | :values, term()) :: {:error, {:points_to | :values, term()}}
  def failed(stage, reason) when stage in [:points_to, :values] do
    Logger.warning(
      label(stage) <>
        ": " <> failure_summary(stage, reason) <> "; the analyses reading it degrade"
    )

    {:error, {stage, reason}}
  end

  defp label(:points_to), do: "points-to"
  defp label(:values), do: "values"

  # What the last program of a stage is, said of one it outgrew too.
  defp failure_summary(:points_to, {:over_budget, over}),
    do: "the stage outgrew its budget even field-insensitive (#{budget_summary(over)})"

  defp failure_summary(:values, {:over_budget, over}),
    do: "the stage outgrew its budget even knowing no value (#{budget_summary(over)})"

  defp failure_summary(_stage, :flowlog_timeout),
    do: "the stage did not finish within the solve's timeout (:timeout)"

  defp failure_summary(_stage, reason),
    do: "the stage failed: " <> Argus.FlowLog.describe_error(reason)

  defp budget_summary(over) do
    Enum.map_join(over, ", ", fn {relation, rows, budget} ->
      "#{relation} reached #{rows} rows, over #{budget}"
    end)
  end

  defp hub_summary([]), do: "which found no hub object"

  defp hub_summary(hubs) do
    shown = Enum.take(hubs, 3)
    more = if length(hubs) > length(shown), do: ", …", else: ""

    "resolving #{length(hubs)} hub objects field-insensitively " <>
      "(#{Enum.join(shown, ", ")}#{more})"
  end
end
