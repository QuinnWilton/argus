defmodule Argus.CorpusBaselineTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.Corpus.Baseline
  alias Argus.Corpus.BaselineError

  @moduletag :tmp_dir

  defp finding(fields) do
    Map.merge(
      %{
        analysis: :ets,
        title: "A title",
        severity: :warning,
        module: Foo,
        mfa: {Foo, :f, 1},
        detail: "The table is read here.",
        help: [],
        related: []
      },
      Map.new(fields)
    )
  end

  defp frame(fields) do
    Map.merge(%{label: "written here", module: Foo, mfa: {Foo, :g, 0}}, Map.new(fields))
  end

  defp checkout(tmp, name \\ "repo-abc1234"), do: %{name: name, dir: Path.join(tmp, name)}

  defp entry(title \\ "A", function \\ "Foo.f/1"), do: {:ets, title, :warning, function, nil}

  # A git repository with one commit, as an argus checkout is one.
  defp repository!(tmp) do
    root = Path.join(tmp, "argus")
    File.mkdir_p!(root)
    File.write!(Path.join(root, "mix.exs"), "# a tree\n")
    git!(root, ["init", "-q"])
    git!(root, ["add", "mix.exs"])

    git!(root, [
      "-c",
      "user.name=test",
      "-c",
      "user.email=test@example.com",
      "-c",
      "commit.gpgsign=false",
      "-c",
      "core.hooksPath=/dev/null",
      "commit",
      "-q",
      "-m",
      "one"
    ])

    root
  end

  defp git!(root, args) do
    {out, 0} = System.cmd("git", ["-C", root | args], stderr_to_stdout: true)
    String.trim(out)
  end

  describe "records/2" do
    test "names a finding by its function and its line in the checkout", %{tmp_dir: tmp} do
      co = checkout(tmp)
      file = Path.join(co.dir, "lib/foo.ex")

      assert [%{entry: {:ets, "A title", :warning, "Foo.f/1", "lib/foo.ex:12"}}] =
               Baseline.records(co, %{findings: [finding(file: file, line: 12)]})

      assert Baseline.entries(co, %{findings: [finding(file: file, line: 12)]}) ==
               [{:ets, "A title", :warning, "Foo.f/1", "lib/foo.ex:12"}]
    end

    test "names a finding without a function by its module, and one without a file by none",
         %{tmp_dir: tmp} do
      assert [%{entry: {:ets, "A title", :warning, "Foo", nil}}] =
               Baseline.records(checkout(tmp), %{findings: [finding(mfa: nil)]})
    end

    test "keeps the rest a reader sees as lines: detail, label, help, frames and their places",
         %{tmp_dir: tmp} do
      co = checkout(tmp)

      finding =
        finding(
          detail: "First line.\nSecond line.",
          at_label: "read here",
          end_line: 14,
          help: ["Guard the read."],
          related: [
            frame(file: Path.join(co.dir, "lib/foo.ex"), line: 30, end_line: 32),
            frame(label: "owned by", mfa: nil, module: Bar)
          ]
        )

      assert [%{lines: lines, digest: digest}] = Baseline.records(co, %{findings: [finding]})

      assert lines == [
               "detail: First line.",
               "detail: Second line.",
               "label: read here",
               "through: line 14",
               "help: Guard the read.",
               "frame: written here @ Foo.g/0 lib/foo.ex:30 through line 32",
               "frame: owned by @ Bar"
             ]

      assert byte_size(digest) == 32
    end

    test "gives a finding another digest when its detail, its help or a frame's line moves",
         %{tmp_dir: tmp} do
      co = checkout(tmp)
      digest = fn fields -> hd(Baseline.records(co, %{findings: [finding(fields)]})).digest end
      base = digest.(related: [frame(file: "lib/foo.ex", line: 30)])

      assert digest.(related: [frame(file: "lib/foo.ex", line: 30)]) == base
      refute digest.(related: [frame(file: "lib/foo.ex", line: 31)]) == base
      refute digest.(related: []) == base
      refute digest.(detail: "Other prose.") == digest.([])
      refute digest.(help: ["Do this."]) == digest.([])
    end

    test "does not depend on the order the findings came in", %{tmp_dir: tmp} do
      a = finding(title: "A")
      b = finding(title: "B")

      assert Baseline.records(checkout(tmp), %{findings: [a, b]}) ==
               Baseline.records(checkout(tmp), %{findings: [b, a]})
    end
  end

  describe "changes/2" do
    test "counts a finding reported once more as one added" do
      one = Baseline.record(entry(), ["detail: d"])

      assert %{added: [added], removed: [], changed: []} = Baseline.changes([one], [one, one])
      assert added == entry()

      assert %{added: [], removed: [removed], changed: []} = Baseline.changes([one, one], [one])
      assert removed == entry()
    end

    test "sees a finding whose severity moved as one removed and one added" do
      was = Baseline.record(entry(), ["detail: d"])
      now = Baseline.record(put_elem(entry(), 2, :error), ["detail: d"])

      assert %{added: [added], removed: [removed], changed: []} = Baseline.changes([was], [now])
      assert {added, removed} == {now.entry, was.entry}
    end

    test "sees a finding whose name held and whose lines moved as changed, with both" do
      was = Baseline.record(entry(), ["detail: old", "frame: x @ Foo.g/0 lib/foo.ex:3"])
      now = Baseline.record(entry(), ["detail: new", "frame: x @ Foo.g/0 lib/foo.ex:3"])
      same = Baseline.record(entry("B"), ["detail: same"])

      assert Baseline.changes([was, same], [same, now]) == %{
               added: [],
               removed: [],
               changed: [%{entry: entry(), was: was.lines, now: now.lines}],
               undigested: 0
             }
    end

    test "under one name, pairs what differs as changed and counts the excess" do
      one = Baseline.record(entry(), ["detail: one"])
      two = Baseline.record(entry(), ["detail: two"])
      three = Baseline.record(entry(), ["detail: three"])

      assert %{added: [_], removed: [], changed: [%{was: ["detail: one"]}]} =
               Baseline.changes([one, two], [two, three, three])

      assert %{added: [], removed: [_], changed: []} = Baseline.changes([one, two], [two])
    end

    test "never reports a record without a digest as changed, and counts it" do
      old = Baseline.record(entry())
      now = Baseline.record(entry(), ["detail: anything"])

      assert Baseline.changes([old], [now]) ==
               %{added: [], removed: [], changed: [], undigested: 1}

      assert %{added: [_], removed: [], changed: []} = Baseline.changes([old], [now, now])
      assert %{added: [], removed: [_], changed: []} = Baseline.changes([old, old], [now])
    end

    property "the names of the baseline, less the removed, with the added, are the names now" do
      record =
        StreamData.bind(
          StreamData.tuple(
            {StreamData.member_of([:ets, :races]), StreamData.member_of(["A", "B"]),
             StreamData.member_of([:warning, :error]), StreamData.member_of(["F.f/1", nil]),
             StreamData.member_of(["lib/a.ex:1", nil])}
          ),
          fn entry ->
            StreamData.member_of([
              Baseline.record(entry),
              Baseline.record(entry, ["detail: one"]),
              Baseline.record(entry, ["detail: two"])
            ])
          end
        )

      check all(
              baseline <- StreamData.list_of(record),
              current <- StreamData.list_of(StreamData.filter(record, &(&1.digest != nil)))
            ) do
        %{added: added, removed: removed, changed: changed} =
          Baseline.changes(baseline, current)

        names = fn records -> Enum.map(records, & &1.entry) end

        assert Enum.sort((names.(baseline) -- removed) ++ added) == Enum.sort(names.(current))
        assert added -- names.(current) == []
        assert removed -- names.(baseline) == []

        # A changed finding is in both, as it was and as it is, and differs.
        for %{entry: entry, was: was, now: now} <- changed do
          assert was != now
          assert Baseline.record(entry, was) in baseline
          assert Baseline.record(entry, now) in current
        end

        # What is the same on both sides moves nothing.
        assert Baseline.changes(current, current) ==
                 %{added: [], removed: [], changed: [], undigested: 0}
      end
    end
  end

  describe "compare/3" do
    test "records the first run's records, and compares every later run with them",
         %{tmp_dir: tmp} do
      co = checkout(tmp)
      first = [Baseline.record(entry("A"), ["detail: a"])]
      second = [Baseline.record(entry("B"), ["detail: b"])]

      assert Baseline.compare(co, first) == {:recorded, 1}

      moved = %{added: [entry("B")], removed: [entry("A")], changed: [], undigested: 0}
      assert Baseline.compare(co, second) == moved
      # Comparing never moves the baseline: the second run's changes are
      # still the third's.
      assert Baseline.compare(co, second) == moved

      :ok = Baseline.write!(co, second)
      refute Baseline.moved?(Baseline.compare(co, second))
    end

    test "takes a baseline that does not decode as none, and records afresh", %{tmp_dir: tmp} do
      co = checkout(tmp)
      File.mkdir_p!(Path.dirname(Baseline.path(co)))
      File.write!(Baseline.path(co), "not a term")

      assert Baseline.read(co) == :none
      assert Baseline.compare(co, []) == {:recorded, 0}
      assert Baseline.read(co) == {:ok, %{records: [], inputs: nil}}
    end

    test "loads a baseline written before digests were kept, as names alone", %{tmp_dir: tmp} do
      co = checkout(tmp)
      old = [entry("A"), entry("B")]
      File.mkdir_p!(Path.dirname(Baseline.path(co)))
      File.write!(Baseline.path(co), :erlang.term_to_binary(old, [:deterministic]))

      assert Baseline.read(co) ==
               {:ok,
                %{
                  records: [Baseline.record(entry("A")), Baseline.record(entry("B"))],
                  inputs: nil
                }}

      now = [Baseline.record(entry("A"), ["detail: reworded"]), Baseline.record(entry("C"), [])]

      assert Baseline.compare(co, now) ==
               %{added: [entry("C")], removed: [entry("B")], changed: [], undigested: 2}
    end

    test "says a baseline recorded from other inputs is stale", %{tmp_dir: tmp} do
      co = checkout(tmp)
      records = [Baseline.record(entry(), [])]

      assert Baseline.compare(co, records, inputs: "one") == {:recorded, 1}
      refute Baseline.moved?(Baseline.compare(co, records, inputs: "one"))
      assert Baseline.compare(co, records, inputs: "two") == :stale
    end
  end

  describe "compare/3 of a run in which an analysis degraded" do
    test "leaves that analysis's findings out on both sides, and records no baseline",
         %{tmp_dir: tmp} do
      co = checkout(tmp)
      ets = Baseline.record(entry(), [])
      races = Baseline.record({:races, "R", :warning, "Foo.g/1", nil}, [])

      # No baseline: a run missing an analysis's findings is not one.
      assert Baseline.compare(co, [ets], degraded: [:races]) == {:unrecorded, [:races]}
      assert Baseline.read(co) == :none

      :ok = Baseline.write!(co, [ets, races])

      # :races timed out: its finding is not removed, though the run lacks it.
      refute Baseline.moved?(Baseline.compare(co, [ets], degraded: [:races]))

      assert %{added: [], removed: [removed]} = Baseline.compare(co, [], degraded: [:races])
      assert removed == ets.entry
    end

    test "the analyses a run's results say degraded" do
      assert Baseline.degraded(%{findings: []}) == []

      assert Baseline.degraded(%{
               degraded: [%{analysis: :races, reason: :t}, %{analysis: :races, reason: :u}]
             }) == [:races]
    end
  end

  describe "a commit's baseline" do
    test "a clean tree is its commit; one with a change or an untracked file is not",
         %{tmp_dir: tmp} do
      root = repository!(tmp)
      sha = git!(root, ["rev-parse", "HEAD"])

      assert Baseline.commit(root) == {:ok, sha}

      File.write!(Path.join(root, "untracked.ex"), "")
      assert {:dirty, "the tree has uncommitted changes"} = Baseline.commit(root)
      File.rm!(Path.join(root, "untracked.ex"))

      File.write!(Path.join(root, "mix.exs"), "# edited\n")
      assert {:dirty, "the tree has uncommitted changes"} = Baseline.commit(root)
    end

    # ExUnit's tmp_dir is under the project, and in a clean checkout of
    # argus git answers for it with argus's own commit: the directory has
    # to be outside every repository.
    test "a directory that is no git checkout is no commit" do
      outside =
        Path.join(System.tmp_dir!(), "argus-no-checkout-#{System.unique_integer([:positive])}")

      File.mkdir_p!(outside)
      on_exit(fn -> File.rm_rf!(outside) end)

      assert {:dirty, "git says: " <> _} = Baseline.commit(outside)
    end

    test "is written beside the worktree's when a commit directory is given, and read by --base",
         %{tmp_dir: tmp} do
      co = checkout(tmp)
      commit = Path.join(tmp, "commit")
      was = [Baseline.record(entry("A"), ["detail: a"])]
      now = [Baseline.record(entry("A"), ["detail: reworded"])]

      # The first run of a clean tree records both.
      assert Baseline.compare(co, was, commit: commit) == {:recorded, 1}
      assert Baseline.read(co) == {:ok, %{records: was, inputs: nil}}
      assert Baseline.read(co, commit) == {:ok, %{records: was, inputs: nil}}
      assert File.regular?(Path.join(commit, co.name))

      # Another worktree, with a baseline of its own, compares with the commit's.
      :ok = Baseline.write!(co, now)
      refute Baseline.moved?(Baseline.compare(co, now))

      assert %{changed: [%{was: ["detail: a"], now: ["detail: reworded"]}]} =
               Baseline.compare(co, now, base: commit)
    end

    test "a dirty tree's run writes the worktree's baseline alone", %{tmp_dir: tmp} do
      co = checkout(tmp)
      commit = Path.join(tmp, "commit")

      assert Baseline.compare(co, [], commit: nil) == {:recorded, 0}
      :ok = Baseline.write!(co, [], commit: nil)

      refute File.exists?(commit)
      assert Baseline.read(co, commit) == :none
    end

    test "a checkout the base has no baseline for is missing, and none is recorded",
         %{tmp_dir: tmp} do
      co = checkout(tmp)
      commit = Path.join(tmp, "commit")

      assert Baseline.compare(co, [], base: commit) == {:missing, Path.join(commit, co.name)}
      assert Baseline.read(co) == :none
      assert Baseline.read(co, commit) == :none
    end

    test "a base that names no commit, or one with no baseline, says how to record one",
         %{tmp_dir: tmp} do
      root = repository!(tmp)
      sha = git!(root, ["rev-parse", "HEAD"])

      error = assert_raise BaselineError, fn -> Baseline.base_dir!("nowhere", "env", root) end
      assert Exception.message(error) =~ "--base nowhere: git knows no such commit"

      error =
        assert_raise BaselineError, fn -> Baseline.base_dir!("HEAD", "no-such-env", root) end

      message = Exception.message(error)
      assert message =~ "no baseline is recorded for commit #{sha}"
      assert message =~ "mix argus.corpus accept"
      assert message =~ "git checkout #{String.slice(sha, 0, 12)}"

      assert Baseline.resolve!("HEAD", root) == sha
    end

    test "is kept under the corpus root, by commit and environment" do
      dir = Baseline.commit_dir("0123abcd", Baseline.environment(:test))

      assert Path.split(Path.relative_to(dir, Argus.Corpus.root())) ==
               [".baselines", "0123abcd", Baseline.environment(:test)]

      assert Baseline.environment(:test) =~ ~r/^elixir-[\d.]+\S*-otp-\d+-test$/
      refute Baseline.environment(:test) == Baseline.environment(:dev)
    end
  end

  describe "report/2" do
    test "puts the title that moved most first, with each checkout's rows under it",
         %{tmp_dir: tmp} do
      co = checkout(tmp)
      a = {:ets, "A", :warning, "Foo.f/1", "lib/foo.ex:3"}
      b1 = {:races, "B", :error, "Foo.g/0", nil}
      b2 = {:races, "B", :error, "Foo.h/0", nil}
      changes = %{added: [b1, b2], removed: [a], changed: [], undigested: 0}

      assert Baseline.report([{co, changes}], rows: true) == [
               "+2 -0 ~0      races: B",
               "    + repo-abc1234  Foo.g/0 (error)",
               "    + repo-abc1234  Foo.h/0 (error)",
               "+0 -1 ~0      ets: A",
               "    - repo-abc1234  Foo.f/1 lib/foo.ex:3 (warning)"
             ]

      assert Baseline.report([{co, changes}]) ==
               ["+2 -0 ~0      races: B", "+0 -1 ~0      ets: A"]
    end

    test "shows under a changed finding only the lines that went and came", %{tmp_dir: tmp} do
      change = %{
        entry: {:ets, "A", :warning, "Foo.f/1", "lib/foo.ex:3"},
        was: ["detail: same", "detail: the old prose", "frame: x @ Foo.g/0 lib/foo.ex:9"],
        now: ["detail: same", "detail: the new prose", "frame: x @ Foo.g/0 lib/foo.ex:11"]
      }

      changes = %{added: [], removed: [], changed: [change], undigested: 0}

      assert Baseline.report([{checkout(tmp), changes}], rows: true) == [
               "+0 -0 ~1      ets: A",
               "    ~ repo-abc1234  Foo.f/1 lib/foo.ex:3 (warning)",
               "        - detail: the old prose",
               "        - frame: x @ Foo.g/0 lib/foo.ex:9",
               "        + detail: the new prose",
               "        + frame: x @ Foo.g/0 lib/foo.ex:11"
             ]
    end

    test "is empty when nothing moved", %{tmp_dir: tmp} do
      nothing = %{added: [], removed: [], changed: [], undigested: 0}
      assert Baseline.report([{checkout(tmp), nothing}]) == []
    end
  end

  describe "summary/2" do
    @nothing %{added: [], removed: [], changed: [], undigested: 0}

    test "says no finding moved only when none did and everything was verified",
         %{tmp_dir: tmp} do
      a = checkout(tmp, "a-1111111")
      b = checkout(tmp, "b-2222222")

      assert Baseline.summary([{a, {@nothing, []}}, {b, {@nothing, []}}]) == %{
               lines: ["argus: no finding moved since the baseline (2 checkout(s) compared)"],
               moved?: false,
               unverified: []
             }

      assert %{lines: [line]} =
               Baseline.summary([{a, {@nothing, []}}], against: "the baseline of main")

      assert line =~ "since the baseline of main"
    end

    test "names every degraded analysis as not verified, and does not say nothing moved",
         %{tmp_dir: tmp} do
      a = checkout(tmp, "a-1111111")
      b = checkout(tmp, "b-2222222")

      summary = Baseline.summary([{a, {@nothing, [:races, :ets]}}, {b, {@nothing, []}}])

      assert summary.lines == [
               "not verified (nothing is said of these; their findings may have moved):",
               "    ? a-1111111  races degraded",
               "    ? a-1111111  ets degraded"
             ]

      assert summary.unverified == [
               {"a-1111111", "races degraded", true},
               {"a-1111111", "ets degraded", true}
             ]

      refute summary.moved?
    end

    test "lists what moved, then what was not verified and why", %{tmp_dir: tmp} do
      a = checkout(tmp, "a-1111111")
      b = checkout(tmp, "b-2222222")
      c = checkout(tmp, "c-3333333")
      d = checkout(tmp, "d-4444444")
      e = checkout(tmp, "e-5555555")
      f = checkout(tmp, "f-6666666")

      summary =
        Baseline.summary([
          {a, {%{@nothing | added: [entry()]}, []}},
          {b, {:error, "compile b failed (exit 1):\nlong log"}},
          {c, {{:missing, "/base/c-3333333"}, []}},
          {d, {:stale, []}},
          {e, {{:unrecorded, [:races]}, [:races]}},
          {f, {{:recorded, 3}, []}}
        ])

      assert summary.lines == [
               "f-6666666: no baseline; recorded its 3 finding(s) as one",
               "+1 -0 ~0      ets: A",
               "    + a-1111111  Foo.f/1 (warning)",
               "not verified (nothing is said of these; their findings may have moved):",
               "    ? b-2222222  could not be analyzed: compile b failed (exit 1):",
               "    ? c-3333333  no baseline recorded at /base/c-3333333",
               "    ? d-4444444  its beams are not the ones its baseline was recorded from",
               "    ? e-5555555  no baseline, and none recorded from a degraded run",
               "    ? e-5555555  races degraded"
             ]

      assert summary.moved?
      assert Enum.map(summary.unverified, &elem(&1, 2)) == [false, false, false, false, true]
    end

    test "notes once that baselines without digests cannot report a changed finding",
         %{tmp_dir: tmp} do
      old = %{@nothing | undigested: 4}

      assert %{lines: [note, nothing_moved]} =
               Baseline.summary([
                 {checkout(tmp, "a-1111111"), {old, []}},
                 {checkout(tmp, "b-2222222"), {old, []}},
                 {checkout(tmp, "c-3333333"), {@nothing, []}}
               ])

      assert note =~ "note: 2 checkout(s)' baselines predate detail digests"
      assert note =~ "never changed"
      assert nothing_moved =~ "no finding moved"
    end
  end
end
