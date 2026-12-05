defmodule Argus.CoverageTest do
  @moduledoc """
  The coverage report (`Argus.Coverage`, `mix argus.coverage`): what it
  reads of a mutation run's files and what it says of whole rules. It
  asserts nothing about argus's own rules: the lines are written here in
  the shape `Argus.Mutation.RuleMutationTest` writes them.
  """

  use ExUnit.Case, async: true

  alias Argus.Coverage

  # A mutant's line as the mutation run writes it.
  defp line(status, description, modules \\ "", classes \\ "") do
    Enum.join([status, description, modules, classes], "\t") <> "\n"
  end

  defp run_text do
    line("killed", "lib/r/a.ex:3: drop the rule seen(f)", "Fix.A", "lost:2") <>
      line("killed_other", "lib/r/a.ex:9: drop the rule seen(g)", "", "lost:1") <>
      line("fixtures", "lib/r/a.ex:14: drop the rule kept(f, g)", "Fix.A Fix.B") <>
      line("detail", "lib/r/a.ex:20: drop the rule shown_as(f, {:under, s})", "Fix.A") <>
      line("survives", "lib/r/b.ex:5: drop the rule dead(f)") <>
      line("survives", "lib/r/b.ex:112: drop the rule dead.edge(f, g)") <>
      line("stillborn", "lib/r/b.ex:30: drop the rule inline(f)", "does not run: {:x, 1}") <>
      line("survives", "lib/r/b.ex:5: drop `live(f)` from dead(f)") <>
      line("killed", "lib/r/b.ex:5: assert `not gone(f)` in dead(f)", "Fix.A")
  end

  describe "parse/3" do
    test "tallies whole rules by status and counts the literals apart" do
      coverage = Coverage.parse("races", run_text())

      assert coverage.analysis == "races"
      assert Coverage.count(coverage, :killed) == 1
      assert Coverage.count(coverage, :killed_other) == 1
      assert Coverage.count(coverage, :fixtures) == 1
      assert Coverage.count(coverage, :detail) == 1
      assert Coverage.count(coverage, :survives) == 2
      assert Coverage.count(coverage, :stillborn) == 1
      assert Coverage.count(coverage, :priors) == 0
      assert coverage.literals == 2
    end

    test "keeps the surviving rules in the run's order, a literal's survival not among them" do
      assert Coverage.surviving(Coverage.parse("races", run_text())) == [
               %{file: "lib/r/b.ex", line: 5, head: "dead(f)"},
               %{file: "lib/r/b.ex", line: 112, head: "dead.edge(f, g)"}
             ]
    end

    test "an empty run is an analysis with no rule" do
      coverage = Coverage.parse("races", "")
      assert Coverage.surviving(coverage) == []
      assert coverage.literals == 0
    end

    test "refuses a line that is no mutant's, by file and line" do
      text = line("killed", "lib/r/a.ex:3: drop the rule seen(f)") <> "survives\tno place\t\t\n"

      error =
        assert_raise Coverage.ParseError, fn -> Coverage.parse("races", text, "out/races.tsv") end

      assert %{file: "out/races.tsv", line: 2} = error
      assert Exception.message(error) =~ "out/races.tsv:2"
    end

    test "refuses a status the mutation run does not write" do
      assert_raise Coverage.ParseError, fn ->
        Coverage.parse("races", line("skipped", "lib/r/a.ex:3: drop the rule seen(f)"))
      end
    end
  end

  describe "render/1" do
    test "names each tally, the other seeds' kills and every surviving rule's place" do
      text = "races" |> Coverage.parse(run_text()) |> Coverage.render()

      assert text =~ ~r/killed by a scenario\s+2 \(1 not by the first seed's slice\)/
      assert text =~ ~r/fixtures only\s+1\n/
      assert text =~ ~r/detail only\s+1\n/
      assert text =~ ~r/surviving\s+2\n/
      assert text =~ ~r/stillborn\s+1/
      refute text =~ "reads the priors"
      assert text =~ "lib/r/b.ex:5 "
      assert text =~ "lib/r/b.ex:112  dead.edge(f, g)"
    end

    test "says so when no whole rule survives" do
      text =
        "races"
        |> Coverage.parse(line("killed", "lib/r/a.ex:3: drop the rule seen(f)"))
        |> Coverage.render()

      assert text =~ "no whole rule survives"
      refute text =~ "dead-rule candidates"
    end
  end

  describe "files/1 and read/1" do
    @describetag :tmp_dir

    test "reads each analysis's file of a run's directory, and no other", %{tmp_dir: tmp} do
      File.write!(Path.join(tmp, "races.tsv"), run_text())
      File.write!(Path.join(tmp, "races.md"), "# Rule mutation coverage: races\n")
      File.write!(Path.join(tmp, "shutdown.tsv"), "")

      assert [races, shutdown] = Coverage.files(tmp)
      assert {:ok, %{analysis: "races"}} = Coverage.read(races)
      assert {:ok, %{analysis: "shutdown", literals: 0}} = Coverage.read(shutdown)
      assert {:error, :enoent} = Coverage.read(Path.join(tmp, "absent.tsv"))
    end
  end
end
