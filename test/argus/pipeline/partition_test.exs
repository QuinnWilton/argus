defmodule Argus.Pipeline.PartitionTest do
  use ExUnit.Case, async: true

  test "partition failures retain the pipeline's extraction error result" do
    data = %{
      module: BrokenPartition,
      functions: [:malformed_function],
      exports: [],
      imports: [],
      attributes: [],
      line_table: %{}
    }

    assert {:ok, %{base: nil, facts: %{base: %{extraction_error: bytes}}}} =
             Argus.Pipeline.extract_data(data, producers: [:base], keep_base: true)

    assert [["BrokenPartition", "pipeline", reason]] = Argus.Tsv.decode(bytes)
    assert reason =~ "FunctionClauseError"
  end
end
