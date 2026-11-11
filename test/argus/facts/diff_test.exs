defmodule Argus.Facts.DiffTest do
  use ExUnit.Case, async: true

  alias Argus.Facts.Diff

  @moduletag :tmp_dir

  defp facts(tmp_dir, name, relations) do
    dir = Path.join(tmp_dir, name)
    File.mkdir_p!(dir)

    for {relation, rows} <- relations do
      File.write!(Path.join(dir, "#{relation}.facts"), Argus.Tsv.encode(rows))
    end

    dir
  end

  describe "compare/3" do
    test "equal sets are the same whatever the order and however often a row is written",
         %{tmp_dir: tmp_dir} do
      a = facts(tmp_dir, "a", def: [["i#0", "x0"], ["i#1", "x1"]], use: [])
      b = facts(tmp_dir, "b", def: [["i#1", "x1"], ["i#0", "x0"], ["i#1", "x1"]], use: [])

      assert {:ok, %{compared: ["def", "use"], differing: []}} = Diff.compare(a, b)
    end

    test "a relation absent from one directory is empty there", %{tmp_dir: tmp_dir} do
      a = facts(tmp_dir, "a", def: [["i#0", "x0"]], next: [])
      b = facts(tmp_dir, "b", def: [["i#0", "x0"]])

      assert {:ok, %{compared: ["def", "next"], differing: []}} = Diff.compare(a, b)

      c = facts(tmp_dir, "c", def: [["i#0", "x0"]], next: [["i#0", "i#1"]])

      assert {:ok, %{differing: [%{relation: "next", rows: {1, 0}, only: {1, 0}}]}} =
               Diff.compare(c, b)
    end

    test "names a differing relation with the rows each side alone holds", %{tmp_dir: tmp_dir} do
      a = facts(tmp_dir, "a", def: [["i#0", "x0"], ["i#1", "a\tb"]], use: [["i#2", "x0"]])
      b = facts(tmp_dir, "b", def: [["i#0", "x0"], ["i#1", "x9"]], use: [["i#2", "x0"]])

      assert {:ok, %{differing: [difference]}} = Diff.compare(a, b)

      assert difference == %{
               relation: "def",
               rows: {2, 2},
               only: {1, 1},
               first: {[["i#1", "a\tb"]], [["i#1", "x9"]]}
             }
    end

    test "carries no more rows than asked, the first in row order", %{tmp_dir: tmp_dir} do
      a = facts(tmp_dir, "a", def: for(n <- 9..1//-1, do: ["i##{n}", "x0"]))
      b = facts(tmp_dir, "b", def: [])

      assert {:ok, %{differing: [%{only: {9, 0}, first: {first, []}}]}} =
               Diff.compare(a, b, shown: 2)

      assert first == [["i#1", "x0"], ["i#2", "x0"]]
    end

    test "only: compares the relations named and refuses one neither side holds",
         %{tmp_dir: tmp_dir} do
      a = facts(tmp_dir, "a", def: [["i#0", "x0"]], use: [["i#0", "x1"]])
      b = facts(tmp_dir, "b", def: [["i#0", "x0"]], use: [])

      assert {:ok, %{compared: ["def"], differing: []}} = Diff.compare(a, b, only: ["def"])
      assert {:ok, %{differing: [%{relation: "use"}]}} = Diff.compare(a, b, only: ["use"])
      assert {:error, {:no_such_relation, ["nope"]}} = Diff.compare(a, b, only: ["def", "nope"])
    end

    test "a directory that is not there is an error", %{tmp_dir: tmp_dir} do
      a = facts(tmp_dir, "a", def: [])
      missing = Path.join(tmp_dir, "missing")

      assert {:error, {:not_a_facts_directory, ^missing, :enoent}} = Diff.compare(a, missing)
    end
  end

  describe "render/3" do
    test "says so when nothing differs", %{tmp_dir: tmp_dir} do
      a = facts(tmp_dir, "a", def: [["i#0", "x0"]])
      {:ok, result} = Diff.compare(a, a)

      assert Diff.render(result, "A", "B") == ["1 relations compared: no row differs"]
    end

    test "names each differing relation and marks rows left out", %{tmp_dir: tmp_dir} do
      a = facts(tmp_dir, "a", def: [["i#0", "x0"], ["i#1", "x1"]])
      b = facts(tmp_dir, "b", def: [["i#2", "x2"]])
      {:ok, result} = Diff.compare(a, b, shown: 1)

      assert Diff.render(result, "A", "B") == [
               "1 relations compared: 1 differ (def)",
               "def: 2 rows in A, 1 in B",
               "  2 only in A:",
               ~s(    ["i#0", "x0"]),
               "    ...",
               "  1 only in B:",
               ~s(    ["i#2", "x2"])
             ]
    end
  end
end
