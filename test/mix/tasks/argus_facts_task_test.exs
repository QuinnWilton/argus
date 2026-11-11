defmodule Mix.Tasks.Argus.FactsTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Mix.Tasks.Argus.Facts

  @moduletag :tmp_dir

  defp facts(tmp_dir, name, rows) do
    dir = Path.join(tmp_dir, name)
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, "def.facts"), Argus.Tsv.encode(rows))
    dir
  end

  test "diff prints that nothing differs and returns", %{tmp_dir: tmp_dir} do
    a = facts(tmp_dir, "a", [["i#0", "x0"]])
    b = facts(tmp_dir, "b", [["i#0", "x0"]])

    output = capture_io(fn -> Facts.run(["diff", a, b]) end)

    assert output =~ "1 relations compared: no row differs"
  end

  test "diff names the differing relation and fails", %{tmp_dir: tmp_dir} do
    a = facts(tmp_dir, "a", [["i#0", "x0"]])
    b = facts(tmp_dir, "b", [["i#0", "x1"]])

    output =
      capture_io(fn ->
        assert_raise Mix.Error, ~r/1 relation\(s\) differ/, fn ->
          Facts.run(["diff", a, b, "--only", "def"])
        end
      end)

    assert output =~ "def: 1 rows in #{a}, 1 in #{b}"
    assert output =~ ~s(["i#0", "x1"])
  end

  test "diff lists a relation only the second directory holds, and does not fail for it",
       %{tmp_dir: tmp_dir} do
    a = facts(tmp_dir, "a", [["i#0", "x0"]])
    b = facts(tmp_dir, "b", [["i#0", "x0"]])
    File.write!(Path.join(b, "instr.facts"), Argus.Tsv.encode([["i#0", "f", "move"]]))

    output = capture_io(fn -> Facts.run(["diff", a, b]) end)

    assert output =~ "1 relations compared: no row differs"
    assert output =~ "1 relation(s) only in #{b}, not compared: instr (1 rows)"
  end

  test "diff fails for a relation with rows that only the first directory holds",
       %{tmp_dir: tmp_dir} do
    a = facts(tmp_dir, "a", [["i#0", "x0"]])
    b = facts(tmp_dir, "b", [["i#0", "x0"]])
    File.write!(Path.join(a, "next.facts"), Argus.Tsv.encode([["i#0", "i#1"]]))

    output =
      capture_io(fn ->
        assert_raise Mix.Error,
                     ~r/1 relation\(s\) with rows only in the first directory \(next\)/,
                     fn ->
                       Facts.run(["diff", a, b])
                     end
      end)

    assert output =~ "1 relation(s) only in #{a}, not compared: next (1 rows)"
  end

  test "anything else is a usage error", %{tmp_dir: tmp_dir} do
    assert_raise Mix.Error, ~r/usage: mix argus.facts diff/, fn ->
      Facts.run(["diff", tmp_dir])
    end

    assert_raise Mix.Error, ~r/usage: mix argus.facts diff/, fn ->
      Facts.run(["same", tmp_dir, tmp_dir])
    end
  end
end
