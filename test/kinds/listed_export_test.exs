defmodule Argus.Kinds.ListedExportTest do
  @moduledoc """
  The exports a sink's finding lists leave out an export that only
  forwards to a higher arity of itself, where that arity is listed.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ListedExport, as: Fixture
  alias Argus.Test.Memo

  setup_all do
    assert {:ok, results} = Memo.analyze(nested(Fixture), :unsafe_input)
    %{exports: Map.fetch!(results, "sink_export")}
  end

  # The exports listed for the sink in `module`'s make/1.
  defp listed(exports, module) do
    make = func(module, :make, 1) <> "#"
    Enum.sort(for [sink, export, "input"] <- exports, String.starts_with?(sink, make), do: export)
  end

  test "a default-argument wrapper is left out beside the arity it forwards to",
       %{exports: exports} do
    assert listed(exports, Fixture.DefaultedArgument) == [
             func(Fixture.DefaultedArgument, :intern, 2)
           ]
  end

  test "an export of another name that calls the second is listed with it",
       %{exports: exports} do
    assert listed(exports, Fixture.TwoNames) == [
             func(Fixture.TwoNames, :intern, 1),
             func(Fixture.TwoNames, :intern_as, 2)
           ]
  end
end
