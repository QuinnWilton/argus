defmodule Argus.CorpusSetsTest do
  # Sync on purpose: the corpus's root, its extra sets and its narrowing
  # are read from the VM-wide environment, and the task prints to Mix's
  # shell.
  use ExUnit.Case, async: false

  alias Argus.Corpus
  alias Argus.Corpus.Baseline
  alias Argus.Corpus.SetsError

  @moduletag :tmp_dir

  # Kept between runs, as a real corpus root is, so a warm run of this
  # test solves nothing.
  defp root, do: Path.join(Mix.Project.build_path(), "argus-corpus-sets-test")

  @modules [Argus.Test.Fixtures.EtsBounded, Argus.Test.Fixtures.MissingRow]
  @variables ["ARGUS_CORPUS_DIR", "ARGUS_CORPUS_SETS", "ARGUS_CORPUS_ONLY"]

  setup %{tmp_dir: tmp} do
    before = Map.new(@variables, &{&1, System.get_env(&1)})
    shell = Mix.shell()

    System.put_env("ARGUS_CORPUS_DIR", root())
    System.put_env("ARGUS_CORPUS_SETS", Path.join(tmp, "sets.exs"))
    # No pair's issue is named so: the run is the sets' alone.
    System.put_env("ARGUS_CORPUS_ONLY", "fixtureset")
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(shell)

      for {name, value} <- before do
        if value, do: System.put_env(name, value), else: System.delete_env(name)
      end
    end)
  end

  defp write_sets!(tmp, term), do: File.write!(Path.join(tmp, "sets.exs"), inspect(term))

  # The fixtures' beams, copied where the test may age them. Their
  # content is what the store is keyed by, so a warm run stays warm.
  defp beams!(tmp) do
    for mod <- @modules do
      target = Path.join(tmp, "#{mod}.beam")
      File.cp!(to_string(:code.which(mod)), target)
      File.touch!(target, 1_700_000_000)
      target
    end
  end

  # Every line the task printed since the last call, of either kind.
  defp printed(acc \\ []) do
    receive do
      {:mix_shell, kind, [line]} when kind in [:info, :error] -> printed([line | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  describe "sets/0" do
    test "reads the named file's sets as checkouts under the corpus root", %{tmp_dir: tmp} do
      write_sets!(tmp, [{"fixtureset", ["/b/two.beam", "/a/one.beam", "/a/one.beam"]}])

      assert Corpus.sets() == [
               %{
                 name: "fixtureset",
                 dir: Path.join([root(), ".sets", "fixtureset"]),
                 project: Path.join([root(), ".sets", "fixtureset"]),
                 sha: nil,
                 app: nil,
                 beams: ["/a/one.beam", "/b/two.beam"]
               }
             ]

      assert [{%{name: "fixtureset"}, nil, :set}] = Corpus.targets()
    end

    test "is narrowed by ARGUS_CORPUS_ONLY, by name, and empty when no file is named",
         %{tmp_dir: tmp} do
      write_sets!(tmp, [{"fixtureset", []}, {"other", []}])
      assert [%{name: "fixtureset"}] = Corpus.sets()

      System.delete_env("ARGUS_CORPUS_ONLY")
      assert [%{name: "fixtureset"}, %{name: "other"}] = Corpus.sets()

      System.delete_env("ARGUS_CORPUS_SETS")
      assert Corpus.sets() == []
    end

    test "refuses a file that is missing, does not evaluate, or is not named beam lists",
         %{tmp_dir: tmp} do
      error = assert_raise SetsError, fn -> Corpus.sets() end
      assert Exception.message(error) =~ "sets.exs: no such file"

      File.write!(Path.join(tmp, "sets.exs"), "raise \"broken\"")
      assert_raise SetsError, ~r/it does not evaluate \(broken\)/, fn -> Corpus.sets() end

      for bad <- [%{}, [{"a", "not a list"}], [{:atom, []}], [{"a/b", []}], [{"..", []}]] do
        write_sets!(tmp, bad)
        assert_raise SetsError, ~r/not a list of \{name, \[beam path\]\}/, fn -> Corpus.sets() end
      end

      write_sets!(tmp, [{"fixtureset", []}, {"fixtureset", []}])
      assert_raise SetsError, ~r/the set fixtureset is named twice/, fn -> Corpus.sets() end
    end
  end

  describe "inputs/1" do
    test "is nil for a pair's checkout, and follows a set's beams", %{tmp_dir: tmp} do
      [one, _two] = beams = beams!(tmp)
      set = %{name: "s", dir: tmp, project: tmp, sha: nil, app: nil, beams: beams}

      assert Corpus.inputs(%{name: "repo-abc1234", dir: tmp, project: tmp, sha: "abc", app: nil}) ==
               nil

      digest = Corpus.inputs(set)
      assert Corpus.inputs(set) == digest

      File.touch!(one, 1_700_000_060)
      refute Corpus.inputs(set) == digest
      refute Corpus.inputs(%{set | beams: [one]}) == digest
    end
  end

  describe "analyze_set/2" do
    test "refuses a set with no beams, or with one that is not there", %{tmp_dir: tmp} do
      set = %{name: "s", dir: tmp, project: tmp, sha: nil, app: nil, beams: []}

      assert Corpus.analyze_set(set) == {:error, "the set s names no beams"}

      assert {:error, "the set s names 1 beam(s) that are not there, /nowhere/a.beam first"} =
               Corpus.analyze_set(%{set | beams: ["/nowhere/a.beam"]})
    end
  end

  describe "mix argus.corpus over an extra set" do
    @describetag :flowlog
    # They keep a manifest, which ARGUS_NO_CACHE turns off.
    @describetag :cache

    test "accepts it, diffs it, tallies it, and does not verify it against other beams",
         %{tmp_dir: tmp} do
      [one | _] = beams = beams!(tmp)
      write_sets!(tmp, [{"fixtureset", beams}])
      [set] = Corpus.sets()

      Mix.Tasks.Argus.Corpus.run(["accept"])
      assert "argus: took 1 checkout(s)' findings as the baseline" in printed()

      assert {:ok, %{records: [_ | _] = records, inputs: inputs}} = Baseline.read(set)
      assert inputs == Corpus.inputs(set)
      assert Enum.all?(records, &is_binary(&1.digest))

      Mix.Tasks.Argus.Corpus.run(["diff"])

      assert printed() ==
               ["argus: no finding moved since the baseline (1 checkout(s) compared)"]

      # As a baseline recorded before a change to one finding's prose.
      [first | rest] = records
      reworded = Baseline.record(first.entry, ["detail: as it was" | first.lines])
      :ok = Baseline.write!(set, [reworded | rest], inputs: inputs)

      Mix.Tasks.Argus.Corpus.run(["diff"])
      lines = printed()
      {analysis, title, _severity, _function, _at} = first.entry

      assert "+0 -0 ~1      #{analysis}: #{title}" in lines
      assert "        - detail: as it was" in lines
      refute Enum.any?(lines, &(&1 =~ "no finding moved"))

      Mix.Tasks.Argus.Corpus.run(["tally"])
      assert Enum.any?(printed(), &(&1 =~ title))

      # Other beams than the baseline's: nothing is said of the set.
      File.touch!(one, 1_700_000_060)

      assert_raise Mix.Error, ~r/1 corpus comparison\(s\) not verified$/, fn ->
        Mix.Tasks.Argus.Corpus.run(["diff", "--allow-degraded"])
      end

      assert printed() == [
               "not verified (nothing is said of these; their findings may have moved):",
               "    ? fixtureset  its beams are not the ones its baseline was recorded from"
             ]
    end
  end
end
