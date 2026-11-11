defmodule Argus.Pipeline.EmitModesTest do
  @moduledoc """
  The emitter writes the relations only passes in the VM read
  (`Argus.Schema.in_process_only/0`) when asked, and the rest when not:
  the two halves are the whole, and the schema's list is the half the
  emitter leaves out.
  """

  use ExUnit.Case, async: true

  alias Argus.Pipeline
  alias Argus.Pipeline.{Disassemble, Emit}

  @modules [Argus.Tsv, Argus.Test.Fixtures.CallbackReceive.TimerFlush, :gen_server, GenServer]

  defp disassembled(module) do
    {:ok, [path]} = Disassemble.resolve_paths([module])
    {:ok, data} = Disassemble.disassemble_path(path)
    data
  end

  test "the two halves are the whole, row for row and in order" do
    for module <- @modules do
      data = disassembled(module)
      all = Emit.emit(data)
      extracted = Emit.emit(data, in_process: false)
      in_process = Emit.emit(data, in_process: :only)

      assert Map.merge(extracted, in_process) == all, inspect(module)
      assert Emit.emit(data, in_process: true) == all
      assert MapSet.disjoint?(MapSet.new(Map.keys(extracted)), MapSet.new(Map.keys(in_process)))
    end
  end

  test "the half left out is the schema's in-process relations" do
    in_process = MapSet.new(Argus.Schema.in_process_only())

    written =
      for module <- @modules,
          relation <- Map.keys(Emit.emit(disassembled(module), in_process: :only)),
          into: MapSet.new(),
          do: relation

    assert MapSet.subset?(written, in_process)
    # `bs_start` and `type_test` aside, every one of them has rows here.
    assert MapSet.size(written) >= MapSet.size(in_process) - 2

    for module <- @modules,
        relation <- Map.keys(Emit.emit(disassembled(module), in_process: false)) do
      refute MapSet.member?(in_process, relation), "#{relation} is written with the rest"
    end
  end

  test "in_process_rows/1 encodes that half, and none for a module it cannot read" do
    data = disassembled(Argus.Tsv)
    rows = Pipeline.in_process_rows(data)

    assert Map.keys(rows) == Map.keys(Emit.emit(data, in_process: :only))

    assert Argus.Tsv.decode(rows.next) |> Enum.sort() ==
             Enum.sort(Emit.emit(data).next)

    assert Pipeline.in_process_rows(%{module: Broken, functions: [:not_a_function]}) == %{}
  end

  test "the pipeline writes them when asked for and not otherwise" do
    {:ok, [path]} = Disassemble.resolve_paths([Argus.Tsv])
    in_process = Argus.Schema.in_process_only()

    {:ok, with_them} = Pipeline.extract_module(path, producers: [:base])
    {:ok, without} = Pipeline.extract_module(path, producers: [:base], in_process: false)

    {:ok, except} =
      Pipeline.extract_module(path, producers: [:base], relations: {:except, in_process})

    assert Map.has_key?(with_them.facts.base, :instruction)
    assert without.facts.base == Map.drop(with_them.facts.base, in_process)
    assert except.facts.base == without.facts.base
    assert Map.has_key?(without.facts.base, :site_block)
  end
end
