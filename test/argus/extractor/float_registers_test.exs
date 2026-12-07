defmodule Argus.Extractor.FloatRegistersTest do
  @moduledoc """
  Every extractor reads a function that moves values through float
  registers (`fmove`): arithmetic on floats compiles to them, and an
  extractor that follows values by the slot they are in met a register
  that is no slot (`Argus.Extractors.DecodedOrigin` on
  `Herbrand.Rules`).
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Files

  # Float arithmetic on guarded floats: `fmove` in and out of `fr`
  # registers, around a decode whose term the extractors follow.
  @source """
  defmodule Argus.Extractor.FloatRegistersTest.Floats do
    def scaled(bytes, factor) when is_float(factor) do
      {weight, rest} = :erlang.binary_to_term(bytes)

      if is_float(weight) do
        half = weight * factor / 2.0
        {half + factor * factor, rest}
      else
        {factor - 1.5, rest}
      end
    end
  end
  """

  defp beam! do
    [{module, beam}] = Code.compile_string(@source)
    :code.purge(module)
    :code.delete(module)
    path = Path.join(Files.tmp_dir!("argus_float_registers"), "#{module}.beam")
    File.write!(path, beam)
    path
  end

  # Every extractor argus runs, each over the module: a step that
  # raises is a row of `extraction_error`.
  defp errors(input) do
    {:ok, facts} =
      Argus.Pipeline.extract([input], extractors: Argus.Graph.Extraction.extractors())

    assert is_map_key(facts, :function_def)
    Map.get(facts, :extraction_error, [])
  end

  test "no extraction step fails on a function that moves floats" do
    path = beam!()

    {:ok, disassembly} = BeamSpy.BeamFile.disassemble(path)
    assert inspect(disassembly, limit: :infinity) =~ ":fmove"

    assert errors(path) == []
  end

  # The module the step failed on: argus's own, analyzed as a
  # dependency of the project it is added to.
  test "no extraction step fails on Herbrand.Rules" do
    assert errors(Herbrand.Rules) == []
  end
end
