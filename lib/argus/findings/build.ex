defmodule Argus.Findings.Build do
  @moduledoc """
  An analysis's solved rows, made findings.

  For each output relation the analysis declares, in name order: rows
  are deduplicated by the relation's key (`Argus.Findings.Rows`), each
  row goes through the analysis's `finding/2` callback (or, without one,
  a generic `:info` rendering of the relation's doc and the row's
  columns), the frames of its evidence rows are appended to its
  `related` (`Argus.Findings.Evidence`), it steps down a level when its
  module is one the analysis's `tooling` rows name (`retier: :tooling`,
  `Argus.Findings.Tooling`), it is stamped with the analysis's name, and
  its prose is put in plain names (`Argus.Findings.Names`).

  A `finding/2` that answers `:skip` for a row reports nothing for it:
  the row is another analysis's, or no finding at all. So several
  analyses share one output relation, each taking the rows of its own
  kinds, and a finding's `kind` names the relation the rules write.
  An analysis that skips a row builds the evidence frames of the
  findings it reports alone, so the frames of a shared relation are
  built once among the analyses that share it, not once by each.

  A builder that raises on a row costs that row only: the row is
  reported with its raw columns (a generic finding, or a generic frame
  for an evidence row) under a help line that says so, and the failure
  is returned beside the findings for `Argus.Findings.run/2` to report as
  a degradation.

  `Argus.Findings.build/2` is the public entry; it drops the failures.
  """

  alias Argus.Analysis
  alias Argus.Findings
  alias Argus.Findings.Anchor
  alias Argus.Findings.Evidence
  alias Argus.Findings.Names
  alias Argus.Findings.Rows
  alias Argus.Findings.Scope
  alias Argus.Findings.Tooling
  alias Argus.Sites

  @typedoc "A row whose builder raised: its relation, the row, and the exception."
  @type failure :: %{relation: atom(), row: [String.t()], exception: Exception.t()}

  @doc """
  The findings of `mod` from `results` (relation name strings to rows),
  and the rows whose builder raised. Relations the analysis does not
  declare as outputs are ignored.

  `sites` is the table the rows' instruction IDs are looked up in
  (`Argus.Sites`): the program's, when the rows are a program's, and by
  default the IDs' own spelling, for rows with no program behind them.
  """
  @spec build(module(), %{String.t() => [[String.t()]]}, Sites.t()) ::
          {[Findings.finding()], [failure()]}
  def build(mod, results, sites \\ Sites.spelled()) do
    Scope.with_sites(sites, fn -> build_in_scope(mod, results) end)
  end

  defp build_in_scope(mod, results) do
    relations = Map.new(mod.output_relations(), &{Atom.to_string(&1.name), &1})
    results = Map.take(results, Map.keys(relations))
    has_builder? = function_exported?(mod, :finding, 2)
    joins = Evidence.joins(mod, relations)
    tooling = tooling(relations, results)

    {built, skipped?, failures} =
      for {relation_string, rows} <- Enum.sort(results),
          relation = Map.fetch!(relations, relation_string),
          not Map.has_key?(relation, :evidence),
          not Map.has_key?(relation, :retier),
          row <- Rows.dedupe(relation, rows),
          reduce: {[], false, []} do
        {built, skipped?, failures} ->
          {attrs, failures} =
            if has_builder? do
              guarded(relation, row, failures, fn -> built!(mod, relation, row) end)
            else
              {generic_finding(relation, row), failures}
            end

          case attrs do
            :skip -> {built, true, failures}
            attrs -> {[{relation, row, attrs} | built], skipped?, failures}
          end
      end

    built = Enum.reverse(built)

    # An analysis that skipped a row shares its relations with others
    # (categories by kind): it builds the frames of the findings it
    # reports, and leaves each other's to the analysis that reports it.
    wanted =
      if skipped? do
        for {relation, row, _attrs} <- built,
            key = Evidence.key(joins, relation, row),
            into: MapSet.new(),
            do: key
      end

    {evidence, evidence_failures} =
      Evidence.frames(mod, relations, results, joins, &guarded/4, wanted)

    findings =
      for {relation, row, attrs} <- built do
        related = Evidence.for_row(evidence, joins, relation, row)

        attrs
        |> Map.update(:related, [], &(&1 ++ related))
        |> Tooling.retier(tooling)
        |> Map.delete(:floor)
        |> Map.put(:kind, kind(mod, relation, row))
        |> Map.put(:analysis, mod.name())
        |> Map.put(:concern, mod.name())
        |> Names.render()
      end

    {findings, Enum.reverse(failures) ++ evidence_failures}
  end

  # A row's finding, or `:skip` for a row the analysis reports nothing
  # for. Anything else is the builder's fault, and costs the row as a
  # raise does (`guarded/4`): `nil` taken for a finding took the whole
  # analysis down.
  defp built!(mod, relation, row) do
    case mod.finding(relation.name, row) do
      :skip ->
        :skip

      %{} = attrs ->
        attrs

      other ->
        raise ArgumentError,
              "#{inspect(mod)}.finding/2 answers a finding (`Argus.Findings.new/4`) or `:skip` " <>
                "for a row it reports nothing for, and answered #{inspect(other)}"
    end
  end

  # A finding's kind: its relation, and what its analysis reads off the
  # row to tell it from the relation's other kinds. A `kind/2` that
  # raises on a row leaves the relation alone to name it: a kind is a
  # name, and the finding itself is built whole.
  defp kind(mod, relation, row) do
    name = Atom.to_string(relation.name)

    within =
      if function_exported?(mod, :kind, 2) do
        try do
          mod.kind(relation.name, row)
        rescue
          _error in [FunctionClauseError, ArgumentError, MatchError] -> nil
        end
      end

    if is_binary(within), do: name <> "/" <> within, else: name
  end

  # The modules the analysis's `retier: :tooling` relation names, if it
  # declares one.
  defp tooling(relations, results) do
    rows =
      for {name, %{retier: :tooling}} <- relations,
          row <- Map.get(results, name, []),
          do: row

    Tooling.index(rows)
  end

  # One row's builder, run so that its crash costs that row only: the
  # row falls back to the generic rendering (a finding, or for an
  # evidence row a frame), which names the crash.
  @spec guarded(Analysis.output_relation(), [String.t()], [failure()], (-> term())) ::
          {term(), [failure()]}
  defp guarded(relation, row, failures, build) do
    {build.(), failures}
  rescue
    exception ->
      note =
        "Argus could not render this #{relation.name} row " <>
          "(#{Exception.message(exception)}) and shows its raw columns; this is a bug in the analysis"

      fallback =
        if Map.has_key?(relation, :evidence) do
          Findings.related(note <> ": " <> Rows.raw_columns(relation, row), Anchor.from_row(row))
        else
          Map.update!(generic_finding(relation, row), :help, &(&1 ++ [note]))
        end

      {fallback, [%{relation: relation.name, row: row, exception: exception} | failures]}
  end

  # Fallback for behaviour implementors that don't define finding/2:
  # severity :info, prose from the relation's declared doc, anchor from
  # the first row value that is an instruction's or a function's ID.
  defp generic_finding(relation, row) do
    Findings.new(
      :info,
      humanize(relation.name),
      "#{relation.doc} (#{Rows.raw_columns(relation, row)})",
      at: Anchor.from_row(row)
    )
  end

  defp humanize(relation_name) do
    relation_name
    |> Atom.to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end
end
