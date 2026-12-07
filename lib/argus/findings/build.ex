defmodule Argus.Findings.Build do
  @moduledoc false

  # An analysis's solved rows, made findings.
  #
  # For each output relation the analysis declares, in name order: rows
  # are deduplicated by the relation's key (`Argus.Findings.Rows`), each
  # row goes through the analysis's `finding/2` callback (or, without one,
  # a generic `:info` rendering of the relation's doc and the row's
  # columns), the frames of its evidence rows are appended to its
  # `related` (`Argus.Findings.Evidence`), it steps down a level when its
  # module is one the analysis's `tooling` rows name (`retier: :tooling`,
  # `Argus.Findings.Tooling`), it is stamped with the analysis's name, and
  # its prose is put in plain names (`Argus.Findings.Names`).
  #
  # A finding is stamped with the name its builder answers it under: the
  # module's own (`c:Argus.Analysis.name/0`) for a finding answered
  # alone, and the name beside it for `{name, finding}`, which is how one
  # module reports its program's rows in several categories
  # (`c:Argus.Analysis.analyses/1`). The names a module may report under
  # are the ones it declares. A finding for any other name is the
  # builder's fault and costs its row as a raise does: a category the
  # module did not declare has no severity, no entry in a run and nobody
  # to select it, so the row is never dropped and never reported twice.
  #
  # A builder that raises on a row costs that row only: the row is
  # reported with its raw columns (a generic finding under the module's
  # own name, or a generic frame for an evidence row) under a help line
  # that says so, and the failure is returned beside the findings for a
  # run to report (`Argus.Run.Core`).
  #
  # `Argus.Findings.build/2` is the public entry; it drops the failures.

  alias Argus.Analysis
  alias Argus.Findings
  alias Argus.Findings.Anchor
  alias Argus.Findings.Evidence
  alias Argus.Findings.Names
  alias Argus.Findings.Rows
  alias Argus.Findings.Scope
  alias Argus.Findings.Tooling
  alias Argus.Sites

  @typedoc "A row whose builder raised (`t:Argus.Findings.failure/0`)."
  @type failure :: Argus.Findings.failure()

  @doc """
  The findings of `mod` from `results` (relation name strings to rows),
  and the rows whose builder raised. Relations the analysis does not
  declare as outputs are ignored.

  `sites` is the table the rows' instruction IDs are looked up in
  (`Argus.Sites`): the program's, when the rows are a program's, and by
  default the IDs' own spelling, for rows with no program behind them.

  `names` is the names the module reports under, as a run declared them
  (`c:Argus.Analysis.analyses/1` for the run's options). Left out, they
  are the ones the module declares for no options, or its one
  `c:Argus.Analysis.name/0`.
  """
  @spec build(module(), Argus.Analysis.result(), Sites.t(), [atom()] | nil) ::
          {[Findings.finding()], [failure()]}
  def build(mod, results, sites \\ Sites.spelled(), names \\ nil) do
    Scope.with_sites(sites, fn -> build_in_scope(mod, results, names || declared(mod)) end)
  end

  defp declared(mod) do
    _ = Code.ensure_loaded(mod)

    if function_exported?(mod, :analyses, 1),
      do: for({name, _opts} <- mod.analyses([]), do: name),
      else: [mod.name()]
  end

  defp build_in_scope(mod, results, names) do
    relations = Map.new(mod.output_relations(), &{Atom.to_string(&1.name), &1})
    results = Map.take(results, Map.keys(relations))
    has_builder? = function_exported?(mod, :finding, 2)
    joins = Evidence.joins(mod, relations)
    tooling = tooling(relations, results)
    own = mod.name()

    {built, failures} =
      for {relation_string, rows} <- Enum.sort(results),
          relation = Map.fetch!(relations, relation_string),
          not Map.has_key?(relation, :evidence),
          not Map.has_key?(relation, :retier),
          row <- Rows.dedupe(relation, rows),
          reduce: {[], []} do
        {built, failures} ->
          {answer, failures} =
            guarded(relation, row, failures, fn ->
              answer =
                if has_builder?, do: mod.finding(relation.name, row), else: generic(relation, row)

              named!(mod, names, answer)
            end)

          case answer do
            {name, attrs} -> {[{relation, row, name, attrs} | built], failures}
            # The generic finding of a row whose builder failed.
            %{} = attrs -> {[{relation, row, own, attrs} | built], failures}
          end
      end

    {evidence, evidence_failures} =
      Evidence.frames(mod, relations, results, joins, &guarded/4)

    findings =
      for {relation, row, name, attrs} <- Enum.reverse(built) do
        related = Evidence.for_row(evidence, joins, relation, row)

        attrs
        |> Map.update(:related, [], &(&1 ++ related))
        |> Tooling.retier(tooling)
        |> Map.delete(:floor)
        |> Map.put(:kind, kind(mod, relation, row))
        |> Map.put(:analysis, name)
        |> Names.render()
      end

    {findings, Enum.reverse(failures) ++ evidence_failures}
  end

  # A builder's answer as the name it is reported under and the finding:
  # the module's own name for a finding answered alone. Anything else,
  # and a name the module does not report under, is the builder's fault
  # and costs the row as a raise does (`guarded/4`).
  defp named!(mod, names, %{} = attrs), do: named!(mod, names, {mod.name(), attrs})

  defp named!(mod, names, {name, %{} = attrs}) when is_atom(name) do
    if name in names do
      {name, attrs}
    else
      raise ArgumentError,
            "#{inspect(mod)} answered a finding for #{inspect(name)}, and reports under " <>
              "#{Enum.map_join(names, ", ", &inspect/1)}: `finding/2` answers a finding " <>
              "under a name the module declares (`analyses/1`, or its one `name/0`)"
    end
  end

  defp named!(mod, _names, other) do
    raise ArgumentError,
          "#{inspect(mod)}.finding/2 answers a finding (`Argus.Findings.new/4`), alone or as " <>
            "`{name, finding}`, and answered #{inspect(other)}"
  end

  # A finding's kind: its relation, and what its analysis reads off the
  # row to tell it from the relation's other kinds. A `kind/2` that
  # raises on a row, whatever it raises, leaves the relation alone to
  # name it: a kind is a name, and the finding itself is built whole.
  # (One that escaped here cost the module every finding it had.)
  defp kind(mod, relation, row) do
    name = Atom.to_string(relation.name)

    within =
      if function_exported?(mod, :kind, 2) do
        try do
          mod.kind(relation.name, row)
        rescue
          _error -> nil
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
  @spec guarded(Analysis.output_relation(), Analysis.row(), [failure()], (-> term())) ::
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
          Map.update!(generic(relation, row), :help, &(&1 ++ [note]))
        end

      {fallback, [%{relation: relation.name, row: row, exception: exception} | failures]}
  end

  # Fallback for behaviour implementors that don't define finding/2:
  # severity :info, prose from the relation's declared doc, anchor from
  # the first row value that is an instruction's or a function's ID.
  defp generic(relation, row) do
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
