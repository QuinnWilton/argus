defmodule Argus.PipelineReachingTest do
  @moduledoc """
  The pipeline computes reaching definitions once per module, with the
  parameters as sources, and derives def_use from them. The parameter
  pseudo-definitions must not change which instructions' writes reach a
  read: def_use is what `Dataflow.def_use_edges/1` says it is.
  """
  use ExUnit.Case, async: true

  alias Argus.Dataflow
  alias Argus.Extractor.Helpers
  alias Argus.InstrId
  alias Argus.Pipeline.Disassemble

  @modules [
    Argus.Test.Fixtures.CheckThenAct.WhereisThenStart,
    Argus.Test.Fixtures.CheckThenAct.PublicCache,
    Argus.Test.Fixtures.ParamFlow.Shapes
  ]

  defp data(module) do
    {:ok, data} = Disassemble.disassemble_path(to_string(:code.which(module)))
    data
  end

  test "def_use is the instruction-to-instruction part of the shared set" do
    {:ok, facts} = Argus.Pipeline.extract(@modules, extractors: [])

    expected =
      for module <- @modules,
          {d, u} <- Dataflow.def_use_edges(layer_1(data(module))),
          into: MapSet.new(),
          do: [InstrId.format(d), InstrId.format(u)]

    assert MapSet.new(facts.def_use) == expected
    assert MapSet.size(expected) > 20
  end

  describe "extraction with every extractor" do
    # A function has two lists, the emitter's normalized one and the raw
    # one every extractor walks, and `Argus.Instr.Reaching` solves each
    # once. A walk that asks with a list of its own (a copy made from a
    # tuple, a mapped list) is solved again at every such list, which is
    # work that grows with the walk's queries on a large function: it
    # shows here as a function solved a third time.
    @library [:lists, :gen_server, :gen_statem, :ssl_gen_statem, :erl_lint, Enum, GenServer] ++
               [Registry, Mix.Tasks.Test, Argus.Extractor.Resolve]

    defp kinds_fixtures do
      for beam <- Path.wildcard(Path.join(Mix.Project.compile_path(), "*.beam")),
          String.starts_with?(Path.basename(beam), "Elixir.Argus.Test.Fixtures.Kinds."),
          do: beam
    end

    test "solves no function more than twice" do
      extractors = Argus.Graph.Extraction.extractors()
      beams = Enum.map(@library, &to_string(:code.which(&1))) ++ kinds_fixtures()

      {asked, over} =
        beams
        |> Task.async_stream(
          fn beam ->
            {:ok, data} = Disassemble.disassemble_path(beam)
            {:ok, _} = Argus.Pipeline.extract_data(data, producers: [:base | extractors])
            Argus.Instr.Reaching.solved()
          end,
          timeout: :infinity,
          ordered: false
        )
        |> Enum.reduce({0, []}, fn {:ok, solved}, {asked, over} ->
          {asked + map_size(solved), for({f, times} <- solved, times > 2, do: f) ++ over}
        end)

      assert over == []
      # The counts are read where the work was done.
      assert asked > length(beams)
    end
  end

  test "reaching/1 takes what the pipeline attached, even when it is nil" do
    assert Helpers.reaching(%{reaching: nil, typed: %{}}) == nil
    assert Helpers.reaching(%{reaching: MapSet.new([:x])}) == MapSet.new([:x])
  end

  test "reaching/1 computes the set for bare disassembly" do
    data = data(Argus.Test.Fixtures.ParamFlow.Shapes)

    assert Helpers.reaching(data) ==
             Dataflow.reaching_uses(layer_1(data), params: true)
  end

  # A module's Layer-1 facts, decoded: what the facts-based solver reads.
  defp layer_1(data), do: data |> Argus.Pipeline.Emit.emit() |> Argus.Facts.decode()
end
