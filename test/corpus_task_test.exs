defmodule Argus.CorpusTaskTest do
  # Sync on purpose: the task prints to Mix's shell, and reads the
  # corpus's root and narrowing from the VM-wide environment.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Argus.Corpus, as: CorpusTask

  @moduletag :tmp_dir

  @variables ["ARGUS_CORPUS_DIR", "ARGUS_CORPUS_ONLY", "ARGUS_CORPUS_SETS"]

  setup %{tmp_dir: tmp} do
    before = Map.new(@variables, &{&1, System.get_env(&1)})
    shell = Mix.shell()

    # A corpus root no run recorded a baseline under, and no checkout to
    # run: no pair's issue is named so.
    System.put_env("ARGUS_CORPUS_DIR", Path.join(tmp, "corpus"))
    System.put_env("ARGUS_CORPUS_ONLY", "no-such-issue")
    System.delete_env("ARGUS_CORPUS_SETS")
    Mix.shell(Mix.Shell.Process)

    # Mix names the application before the first line a project prints,
    # once: which test that line falls to turns on the order of the run.
    # Asking for the name is what marks it printed.
    _ = Mix.Shell.printable_app_name()

    on_exit(fn ->
      Mix.shell(shell)

      for {name, value} <- before do
        if value, do: System.put_env(name, value), else: System.delete_env(name)
      end
    end)
  end

  # Every line the task printed since the last call, of either kind.
  defp printed(acc \\ []) do
    receive do
      {:mix_shell, kind, [line]} when kind in [:info, :error] -> printed([line | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  describe "mix argus.corpus accept" do
    test "fails, naming them, where a checkout was left with the baseline it had" do
      taken = {%{name: "a-1111111"}, {:ok, [], []}}
      degraded = {%{name: "b-2222222"}, {:ok, [], [:races]}}
      failed = {%{name: "c-3333333"}, {:error, "no beams"}}

      assert CorpusTask.refuse_left([taken]) == :ok

      assert_raise Mix.Error, ~r/2 checkout\(s\) were not taken.*: b-2222222, c-3333333/s, fn ->
        CorpusTask.refuse_left([taken, degraded, failed])
      end
    end
  end

  describe "mix argus.corpus diff" do
    test "fails on a degraded analysis unless --allow-degraded, and always on the rest" do
      degraded = %{
        lines: ["not verified:", "    ? a-1111111  races degraded"],
        moved?: false,
        unverified: [{"a-1111111", "races degraded", true}]
      }

      assert_raise Mix.Error, ~r/1 corpus comparison\(s\) not verified \(--allow-degraded/, fn ->
        CorpusTask.conclude(degraded, [])
      end

      assert printed() == degraded.lines
      assert CorpusTask.conclude(degraded, allow_degraded: true) == :ok
      assert printed() == degraded.lines

      missing = %{degraded | unverified: [{"b-2222222", "no baseline recorded at /x", false}]}

      assert_raise Mix.Error, ~r/1 corpus comparison\(s\) not verified$/, fn ->
        CorpusTask.conclude(missing, allow_degraded: true)
      end
    end

    test "passes, printing the summary, when everything was verified" do
      summary = %{lines: ["argus: no finding moved"], moved?: false, unverified: []}

      assert CorpusTask.conclude(summary, []) == :ok
      assert printed() == summary.lines
    end

    test "says nothing moved over no checkouts only as that" do
      CorpusTask.run(["diff"])

      assert printed() ==
               ["argus: no finding moved since the baseline (0 checkout(s) compared)"]
    end

    test "fails before analyzing anything when --base names no commit with a baseline" do
      assert_raise Mix.Error, ~r/--base no-such-rev: git knows no such commit/, fn ->
        CorpusTask.run(["diff", "--base", "no-such-rev"])
      end

      assert_raise Mix.Error, ~r/no baseline is recorded for commit [0-9a-f]{40}/, fn ->
        CorpusTask.run(["diff", "--base", "HEAD~0"])
      end

      assert printed() == []
    end

    test "refuses arguments it does not know" do
      assert_raise Mix.Error, ~r/^usage: /, fn -> CorpusTask.run(["diff", "--bass", "main"]) end
      assert_raise Mix.Error, ~r/^usage: /, fn -> CorpusTask.run(["diff", "extra"]) end
    end
  end
end
