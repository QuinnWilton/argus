defmodule Argus.StagedTest do
  @moduledoc """
  `Argus.Staged`: what each stage publishes is read off the stage's
  programs, and is what the engine's own front end says they write.
  """

  use ExUnit.Case, async: true

  alias Argus.Staged

  test "the stages are the rules' stages, in the order they run" do
    assert Staged.stages() == Keyword.keys(Argus.Rules.stages())
    assert Staged.stages() == [:stage0, :arguments, :points_to, :values]
  end

  test "a stage's programs are its entries, each by its name and its file" do
    for {stage, entries} <- Argus.Rules.stages() do
      assert Enum.map(Staged.programs(stage), &elem(&1, 1)) ==
               Enum.map(entries, &Argus.Rules.path/1)

      assert Staged.program_files(stage) == Enum.map(entries, &Argus.Rules.path/1)
    end

    assert Staged.programs(:points_to) == [
             points_to: "points_to.dl",
             points_to_selective: "points_to_selective.dl",
             points_to_field_insensitive: "points_to_field_insensitive.dl"
           ]

    assert Staged.programs() == Enum.flat_map(Staged.stages(), &Staged.programs/1)

    for {_name, file} <- Staged.programs() do
      assert File.regular?(Argus.RuleTree.path(file))
    end
  end

  test "a relation's stage is the one that publishes it, and a fact relation has none" do
    assert Staged.stage_of("call_edge") == {:ok, :stage0}
    assert Staged.stage_of("fun_built") == {:ok, :stage0}
    assert Staged.stage_of("call_arg") == {:ok, :arguments}
    assert Staged.stage_of("sync_call") == {:ok, :arguments}
    assert Staged.stage_of("param_value") == {:ok, :values}

    # Read under the name the readers declare, not the one the stage
    # derives it under.
    assert Staged.stage_of("process_call") == {:ok, :points_to}
    assert Staged.stage_of("staged_process_call") == :error

    assert Staged.stage_of("function_def") == :error
    # What a stage reports to its caller is no relation of the stage's.
    assert Staged.stage_of("hub_object") == :error

    assert Staged.stage_of_file("call_edge.facts") == {:ok, :stage0}
    assert Staged.stage_of_file("call_edge.csv") == :error
    assert Staged.stage_of_file("function_def.facts") == :error

    assert Staged.reads?(:points_to, ~w[function_def process])
    refute Staged.reads?(:points_to, ~w[function_def call_edge])
    refute Staged.reads?(:values, [])
  end

  test "no relation is published by two stages, and every one is declared shared" do
    all = Enum.flat_map(Staged.stages(), &Staged.relations/1)
    assert Enum.uniq(all) == all

    shared =
      for module <- Argus.Rules.modules(),
          %Herbrand.IR.Relation{shared: true, name: name} <-
            module.__herbrand__(:ir).statements,
          do: name

    assert Enum.sort(shared) == Enum.sort(all)
  end

  @tag :flowlog
  test "every program of a stage writes, by FlowLog's own account, the stage's files" do
    for stage <- Staged.stages(), {name, file} <- Staged.programs(stage) do
      assert {:ok, manifest} = Argus.FlowLog.manifest(Argus.RuleTree.path(file))

      written = for %{file: file} <- manifest.outputs, Path.extname(file) == ".facts", do: file
      published = for relation <- Staged.relations(stage), do: relation <> ".facts"
      assert {name, Enum.sort(written)} == {name, Enum.sort(published)}
    end
  end

  # The query graph versions a solve by the code it can reach, and asks
  # this module on every solve. Were the linker reachable from here, its
  # code and the protocols its diagnostics render through would be in
  # every solve's version, which then differs between a VM that
  # consolidated those protocols and one that did not.
  test "answers from constants: its code reaches neither the rules nor the linker" do
    assert {:ok, closure} =
             Roux.Code.closure([Staged], exclude: &Argus.Graph.Reads.schema_module?/1)

    reached =
      for {module, _location} <- closure,
          name = inspect(module),
          String.starts_with?(name, ["Herbrand", "Argus.Rules", "Pentiment"]),
          do: module

    assert reached == []
  end
end
