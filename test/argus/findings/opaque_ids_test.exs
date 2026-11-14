defmodule Argus.Findings.OpaqueIdsTest do
  @moduledoc """
  An instruction ID is opaque past the extractors: the code that builds,
  anchors and places findings looks an instruction up in a table
  (`Argus.Sites`) and reads no ID's text.
  """

  use ExUnit.Case, async: true

  @roots ~w(lib/argus/findings lib/argus/analyses lib/argus/graph)
  @files ~w(lib/argus/findings.ex lib/argus/lines.ex lib/argus/located.ex)

  # What reads an instruction ID's text: its parse, the function it is
  # an instruction of, and a split at the separator.
  @readers [
    {~r/InstrId\.parse\(/, "Argus.InstrId.parse/1"},
    {~r/InstrId\.func_id_of\(/, "Argus.InstrId.func_id_of/1"},
    {~r/&InstrId\.(parse|func_id_of)\//, "a capture of an ID's parse"},
    {~r/"#"/, ~s(the separator "#")},
    {~r/\#\#\{/, "an ID written by interpolation"}
  ]

  test "no finding, analysis or graph code reads an instruction ID's text" do
    files = Enum.flat_map(@roots, &Path.wildcard(Path.join(&1, "**/*.ex"))) ++ @files
    assert length(files) > 40

    found =
      for file <- files,
          {line, number} <- file |> File.read!() |> String.split("\n") |> Enum.with_index(1),
          not String.starts_with?(String.trim_leading(line), "#"),
          {pattern, what} <- @readers,
          Regex.match?(pattern, line),
          do: "#{file}:#{number}: #{what}"

    assert found == []
  end

  test "the readers above are found where an ID's text is read" do
    assert Enum.any?(@readers, fn {pattern, _} ->
             Regex.match?(pattern, "case InstrId.parse(id) do")
           end)

    assert Enum.any?(@readers, fn {pattern, _} ->
             Regex.match?(pattern, ~S|:binary.split(id, "#")|)
           end)

    assert Enum.any?(@readers, fn {pattern, _} ->
             Regex.match?(pattern, ~S|"#{mod_str}:init/1##{idx}"|)
           end)
  end

  test "no extractor writes an instruction ID by hand" do
    interpolated = ~r/\#\#\{/

    found =
      for file <- Path.wildcard("lib/argus/{extractor,extractors,kernels,pipeline}/**/*.ex"),
          {line, number} <- file |> File.read!() |> String.split("\n") |> Enum.with_index(1),
          Regex.match?(interpolated, line),
          do: "#{file}:#{number}"

    assert found == []
  end
end
