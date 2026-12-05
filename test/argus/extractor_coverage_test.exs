defmodule Argus.ExtractorCoverageTest do
  @moduledoc """
  Guards the link between what an analysis reads and what its extractors
  produce.

  An analysis lists its inputs implicitly — FlowLog reports which relations
  its rules actually join — and its extractors explicitly, in
  `extractors/0`. Nothing checked that the second covers the first, and the
  gap is silent in the worst way: an engine happily reads an empty `.facts`
  file, every rule touching that relation derives nothing, and the analysis
  reports a clean zero indistinguishable from a codebase with no such bug.

  This happened four times in one sweep, and the fourth is the reason the
  guard exists rather than a fix in each analysis: `call_arg` and
  `call_arg_forward` were emitted only by `Argus.Extractors.CallArgs`,
  which NO analysis declared, so `clientlib/interprocedural.dl` — the whole
  argument-forwarding layer — derived nothing across the seven analyses
  that include it.

    * `network_in_init` read `impure_call` while `sync_call_in_init` did not
      declare the Purity extractor. Zero findings on every project.
    * `unmatched_message` read `callback_partial` the same way.
    * The self-directed `sync_call` resolution read `callback_tag` and
      `tuple_literal` while all four consuming analyses declared neither.
      Findings were byte-identical before and after a change measured at
      90-96% coverage, and the only reason it was caught is that a delta of
      exactly zero was not believable.

  Layer-1 relations are excluded: `Argus.Pipeline.Emit` always produces
  those, so no extractor need claim them. An analysis that reads the
  points-to stage's outputs reads what that stage reads, from the same
  extraction: its extractors must fill those too.
  """

  use ExUnit.Case, async: true

  alias Argus.{Analysis, Schema}

  # Which relations each extractor can emit, as it declares them; the
  # declaration is held to the source by Argus.ExtractorRelationsTest.
  # An extractor that writes a column of a union type hands the values,
  # so its rows are also the rows of that type's given relations, which
  # a program reads the values from (`Argus.Values.encode/3`).
  defp extractor_outputs do
    for extractor <-
          Analysis.builtin_analysis_modules() |> Enum.flat_map(& &1.extractors()) |> Enum.uniq(),
        into: %{} do
      relations = extractor.relations()
      {extractor, MapSet.new(relations ++ given(relations))}
    end
  end

  # The given relations of each union type that one of `relations` has a
  # column of, a function's column being one of the type `func_id`.
  defp given(relations) do
    held =
      for relation <- relations,
          {:ok, columns} <- [Schema.columns(relation)],
          {_field, kind} <- columns,
          type = Argus.Values.type_of(kind),
          type != nil,
          into: MapSet.new(),
          do: type

    Schema.types()
    |> Enum.filter(&MapSet.member?(held, &1.name))
    |> Argus.Values.given()
    |> Enum.map(& &1.name)
  end

  # The given relations of the types no fact relation has a column of
  # (`module`: a call's target is derived, by the rules): no extractor
  # hands such a value, and a program is given the rows by the stages
  # that publish one (`Argus.Graph.Solve`).
  defp handed do
    all = Enum.map(Schema.all(), & &1.name)
    by_facts = MapSet.new(given(all))

    Schema.types()
    |> Argus.Values.given()
    |> Enum.map(& &1.name)
    |> Enum.reject(&MapSet.member?(by_facts, &1))
    |> MapSet.new()
  end

  # What stage 0 and the arguments stage publish: derived from the
  # facts by their rules, not emitted by any extractor (`Argus.Staged`).
  defp derived do
    MapSet.new(
      Argus.Staged.relations(:stage0) ++ Argus.Staged.relations(:arguments),
      &String.to_atom/1
    )
  end

  # `track_imprecision(facts, ctx, category, relation, reason)` names the
  # relation in its FOURTH argument, after a category atom — so a
  # first-atom scan reads the category. Rather than special-case the
  # helper's shape here, `imprecision` is exempt: it is coverage
  # instrumentation, not an analysis input anyone reasons from.
  @instrumentation MapSet.new([:imprecision])

  @tag :flowlog
  test "every Layer-2 relation an analysis reads is produced by one of its extractors" do
    # The emitter's relations name functions, so it hands the functions'
    # given rows with them, as an extractor does with its own.
    layer_1 = Schema.layer_1() |> Enum.map(& &1.name)
    layer_1 = MapSet.new(layer_1 ++ given(layer_1))
    # A prior is filled by a question, not an extractor; that pairing is
    # Argus.ExtractorRelationsTest's to check, and an empty prior is the
    # documented meaning of "priors off", not a clean zero in disguise.
    priors = Schema.layer_3() |> Enum.map(& &1.name) |> MapSet.new()
    # A project fact is set by the frontend; empty means every module is
    # the program's own, which is what a run without a project is.
    project = Schema.layer_4() |> Enum.map(& &1.name) |> MapSet.new()
    outputs = extractor_outputs()
    derived = derived()
    handed = handed()
    staged = Argus.FactsDir.points_to_relations()
    {:ok, stage_reads} = Argus.FlowLog.input_relations(Argus.FactsDir.points_to_rules_path())
    values = Argus.FactsDir.values_relations()
    {:ok, values_reads} = Argus.FlowLog.input_relations(Argus.FactsDir.values_rules_path())

    gaps =
      for mod <- Analysis.builtin_analysis_modules(),
          {:ok, reads} = Argus.FactsDir.input_relations(mod.name()),
          reads = through_stage(reads, staged, stage_reads),
          reads = through_stage(reads, values, values_reads),
          produced =
            mod.extractors()
            |> Enum.map(&Map.get(outputs, &1, MapSet.new()))
            |> Enum.reduce(MapSet.new(), &MapSet.union/2),
          relation <- reads,
          atom = String.to_atom(relation),
          not MapSet.member?(layer_1, atom),
          not MapSet.member?(priors, atom),
          not MapSet.member?(project, atom),
          not MapSet.member?(derived, atom),
          not MapSet.member?(handed, atom),
          not MapSet.member?(@instrumentation, atom),
          not MapSet.member?(produced, atom) do
        "#{mod.name()} reads #{relation}, but none of its extractors " <>
          "(#{Enum.map_join(mod.extractors(), ", ", &inspect/1)}) emits it"
      end

    assert gaps == [],
           "an analysis reading a relation nothing fills reports a clean zero, " <>
             "which is indistinguishable from a codebase with no such bug:\n" <>
             Enum.join(gaps, "\n")
  end

  # An analysis's reads, with a stage's relations it reads replaced by
  # what the stage reads to derive them.
  defp through_stage(reads, staged, stage_reads) do
    if Enum.any?(reads, &(&1 in staged)),
      do: Enum.uniq((reads -- staged) ++ stage_reads),
      else: reads
  end
end
