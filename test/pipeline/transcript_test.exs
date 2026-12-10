defmodule Argus.Pipeline.TranscriptTest do
  @moduledoc """
  A module read from a beam is read through its transcript
  (`Argus.Transcript`): the pipeline called directly writes the rows the
  query graph writes, labels numbered inside their function, and still
  says which source line each instruction is on.
  """

  use ExUnit.Case, async: true

  alias Argus.Pipeline
  alias Argus.Pipeline.{Disassemble, Emit}

  @modules [Argus.Tsv, Argus.Test.Fixtures.CallbackReceive.BoundedInCallback]

  setup_all do
    {:ok, facts} = Pipeline.extract(@modules, extractors: [])
    facts = Argus.Test.Facts.decode(facts)
    %{facts: facts}
  end

  test "labels are numbered from 1 inside each function", %{facts: facts} do
    by_function =
      Enum.group_by(
        facts.label_at,
        fn [_label, id] ->
          {:ok, func} = Argus.InstrId.func_id_of(id)
          func
        end,
        fn [label, _id] -> String.to_integer(label) end
      )

    assert map_size(by_function) > 10

    for {func, labels} <- by_function do
      assert Enum.sort(labels) == Enum.to_list(1..length(labels)), "labels of #{func}"
    end

    for [func, entry] <- facts.function_entry do
      assert String.to_integer(entry) in Map.fetch!(by_function, func)
    end
  end

  test "every label a row branches to is one of its function's", %{facts: facts} do
    labels = MapSet.new(facts.label_at, fn [label, id] -> {func_of(id), label} end)

    targets =
      for(
        {relation, at} <- [jump: 1, branch: 1, select_branch: 2, try_start: 3, receive_start: 3],
        row <- Map.get(facts, relation, []),
        do: {func_of(hd(row)), Enum.at(row, at)}
      )

    assert length(targets) > 50
    for target <- targets, do: assert(MapSet.member?(labels, target))
  end

  test "line_info holds source lines, as the module's own Line table gives them",
       %{facts: facts} do
    expected =
      for module <- @modules,
          {:ok, [path]} = Disassemble.resolve_paths([module]),
          {:ok, data} = Disassemble.disassemble_path(path),
          [id, line] <- Emit.locations(data.module, data.functions, data.line_table).line_info,
          into: MapSet.new(),
          do: [id, Integer.to_string(line)]

    assert MapSet.new(facts.line_info) == expected
    assert MapSet.size(expected) > 100
  end

  defp func_of(id) do
    {:ok, func} = Argus.InstrId.func_id_of(id)
    func
  end
end
