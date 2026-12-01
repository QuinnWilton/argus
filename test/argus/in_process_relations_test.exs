defmodule Argus.InProcessRelationsTest do
  use ExUnit.Case, async: true

  alias Argus.{Analysis, Schema}

  @moduledoc """
  `Argus.Schema.in_process_only/0` names the relations
  `Argus.Analysis.extract_facts/3` leaves out of the directory it stages.
  That is only sound while no program reads them, which this test asks
  FlowLog itself (the pruned manifest is the oracle, as in
  `Argus.DlDeclarationsTest`). The build asks the same of the linked
  programs on every compile (`Argus.Lints`, `A005`); this is the second
  opinion, from the engine's own front end.
  """

  @tag :flowlog
  test "no built-in program reads an in-process-only relation" do
    programs =
      Enum.map(Argus.Staged.programs(), fn {_name, file} -> Argus.RuleTree.path(file) end) ++
        Enum.map(Analysis.builtin_analysis_modules(), &rules_path/1)

    in_process = MapSet.new(Schema.in_process_only(), &to_string/1)

    for program <- programs do
      assert {:ok, inputs} = Argus.FlowLog.input_relations(program)
      read = inputs |> MapSet.new() |> MapSet.intersection(in_process) |> Enum.sort()

      assert read == [],
             "#{Path.basename(program)} reads #{inspect(read)}; drop them from " <>
               "Argus.Schema.in_process_only/0 or stop reading them"
    end
  end

  test "every in-process-only relation is a layer-1 relation" do
    layer_1 = Schema.layer_1() |> Enum.map(& &1.name) |> MapSet.new()

    for name <- Schema.in_process_only() do
      assert MapSet.member?(layer_1, name), "#{name} is not a layer-1 relation"
    end
  end

  defp rules_path(mod),
    do: Argus.RuleTree.path(Argus.Rules.path(mod.rules()))
end
