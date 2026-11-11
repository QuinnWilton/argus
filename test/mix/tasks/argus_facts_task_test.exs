defmodule Mix.Tasks.Argus.FactsTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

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

    output = capture_io(fn -> Mix.Tasks.Argus.Facts.run(["diff", a, b]) end)

    assert output =~ "1 relations compared: no row differs"
  end

  test "diff names the differing relation and fails", %{tmp_dir: tmp_dir} do
    a = facts(tmp_dir, "a", [["i#0", "x0"]])
    b = facts(tmp_dir, "b", [["i#0", "x1"]])

    output =
      capture_io(fn ->
        assert_raise Mix.Error, ~r/1 relation\(s\) differ/, fn ->
          Mix.Tasks.Argus.Facts.run(["diff", a, b, "--only", "def"])
        end
      end)

    assert output =~ "def: 1 rows in #{a}, 1 in #{b}"
    assert output =~ ~s(["i#0", "x1"])
  end

  test "anything else is a usage error", %{tmp_dir: tmp_dir} do
    assert_raise Mix.Error, ~r/usage: mix argus.facts diff/, fn ->
      Mix.Tasks.Argus.Facts.run(["diff", tmp_dir])
    end

    assert_raise Mix.Error, ~r/usage: mix argus.facts diff/, fn ->
      Mix.Tasks.Argus.Facts.run(["same", tmp_dir, tmp_dir])
    end
  end
end
