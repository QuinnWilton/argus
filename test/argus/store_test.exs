defmodule Argus.StoreTest do
  # Sync on purpose: ARGUS_NO_CACHE is read from the VM-wide environment,
  # and a concurrent test would find its store turned off under it.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias Argus.Test.Peer

  # The run's own value is put back, whatever the test set.
  setup do
    before = System.get_env("ARGUS_NO_CACHE")

    on_exit(fn ->
      if before,
        do: System.put_env("ARGUS_NO_CACHE", before),
        else: System.delete_env("ARGUS_NO_CACHE")
    end)
  end

  test "ARGUS_NO_CACHE keeps nothing, and only a set value does" do
    System.put_env("ARGUS_NO_CACHE", "1")
    refute Argus.Store.keep?()
    store = Argus.Store.default()
    assert store.temporary?
    Roux.Blob.destroy(store)

    for off <- ["", "0", "false"] do
      System.put_env("ARGUS_NO_CACHE", off)
      assert Argus.Store.keep?()
    end

    System.delete_env("ARGUS_NO_CACHE")
    assert Argus.Store.keep?()
    refute Argus.Store.default().temporary?
  end

  describe "cache directories" do
    use Argus.Test.Peer

    alias Argus.FlowLog.Toolchain
    alias Argus.Priors.Cache

    test "XDG_CACHE_HOME places them, and only when it is not empty" do
      Peer.run(Peer.start!(), fn ->
        System.delete_env("ARGUS_CACHE_DIR")
        home = System.user_home!()

        System.put_env("XDG_CACHE_HOME", "/xdg/cache")
        assert Argus.Store.home() == "/xdg/cache/argus"
        assert Argus.Store.root() == "/xdg/cache/argus/store"
        assert Toolchain.root() == "/xdg/cache/argus/flowlog"
        assert Cache.root() == "/xdg/cache/argus/priors"

        System.put_env("XDG_CACHE_HOME", "")
        assert Argus.Store.root() == Path.join(home, ".cache/argus/store")
      end)
    end

    test "ARGUS_HOME places every one of them, and each one's own variable moves it alone" do
      Peer.run(Peer.start!(), fn ->
        for name <- ~w(ARGUS_CACHE_DIR ARGUS_FLOWLOG_DIR ARGUS_PRIORS_DIR ARGUS_CORPUS_DIR),
            do: System.delete_env(name)

        System.put_env("XDG_CACHE_HOME", "/xdg/cache")
        System.put_env("ARGUS_HOME", "/kept")

        assert Argus.Store.home() == "/kept"

        for kept <- [:store, :flowlog, :priors, :corpus, :changes] do
          assert Argus.Store.dir(kept) == Path.join("/kept", Atom.to_string(kept))
        end

        assert Argus.Corpus.root() == "/kept/corpus"
        assert Argus.Changes.dir() == "/kept/changes"

        System.put_env("ARGUS_FLOWLOG_DIR", "/elsewhere")
        assert Toolchain.root() == "/elsewhere"
        assert Argus.Store.root() == "/kept/store"

        System.put_env("ARGUS_CORPUS_DIR", "")
        assert Argus.Corpus.root() == "/kept/corpus"
      end)
    end

    @tag :tmp_dir
    test "a store that cannot be made leaves the run a temporary one, said once",
         %{tmp_dir: tmp} do
      locked = Path.join(tmp, "locked")
      File.mkdir_p!(locked)
      File.chmod!(locked, 0o500)
      on_exit(fn -> File.chmod(locked, 0o700) end)
      root = Path.join(locked, "store")

      Peer.run(Peer.start!(), fn ->
        System.put_env("ARGUS_CACHE_DIR", root)

        {stores, log} =
          ExUnit.CaptureLog.with_log(fn -> [Argus.Store.default(), Argus.Store.default()] end)

        assert Enum.all?(stores, & &1.temporary?)
        assert [_] = Regex.scan(~r/cannot keep its cache in #{root} \(permission denied\)/, log)
        Enum.each(stores, &Roux.Blob.destroy/1)
      end)
    end

    test "without a home, they go under the temporary directory, the user's own" do
      # Mix itself finds its own home through HOME, unless MIX_HOME says.
      peer =
        Peer.start!(
          env: [{"HOME", nil}, {"XDG_CACHE_HOME", nil}, {"MIX_HOME", Mix.Utils.mix_home()}]
        )

      Peer.run(peer, fn ->
        System.delete_env("ARGUS_CACHE_DIR")
        assert System.user_home() in [nil, ""]

        base = Path.join(System.tmp_dir!(), "argus-#{Argus.Store.uid()}")
        assert Argus.Store.home() == Path.join(base, "argus")
        assert Argus.Store.root() == Path.join(base, "argus/store")
        assert Toolchain.root() == Path.join(base, "argus/flowlog")
        assert Cache.root() == Path.join(base, "argus/priors")

        # And they are usable: the store opens, owner-only.
        refute Argus.Store.default().temporary?
        assert {:ok, _} = Toolchain.owned_dir("prebuilt")
      end)
    end
  end

  describe "collect/2, over roots of the test's own" do
    @describetag :tmp_dir

    @week 7 * 24 * 60 * 60

    setup %{tmp_dir: tmp} do
      store = Path.join(tmp, "store")
      {:ok, _blob} = Roux.Blob.open(store)
      %{store: store}
    end

    defp old!(path, seconds) do
      File.touch!(path, System.os_time(:second) - seconds)
      path
    end

    test "stamps the store, and leaves no lock", %{store: store} do
      refute File.exists?(Path.join(store, "gc.stamp"))
      assert {:ok, %{store: ^store, programs: 0, scratch: 0}} = Argus.Store.collect(store: store)
      assert File.regular?(Path.join(store, "gc.stamp"))
      refute File.exists?(Path.join(store, "collect.lock"))
    end

    test "a lock a live process holds stops it, and nothing is stamped", %{store: store} do
      lock = Path.join(store, "collect.lock")
      File.mkdir_p!(lock)
      File.write!(Path.join(lock, "pid"), System.pid())

      assert Argus.Store.collect(store: store) == {:error, {:locked, System.pid()}}
      assert File.dir?(lock)
      refute File.exists?(Path.join(store, "gc.stamp"))
    end

    test "a lock whose process is gone is taken over", %{store: store} do
      # A process that has exited: its number names no live one now.
      port = Port.open({:spawn_executable, System.find_executable("true")}, [:exit_status])
      {:os_pid, gone} = Port.info(port, :os_pid)
      assert_receive {^port, {:exit_status, 0}}, 5_000

      lock = Path.join(store, "collect.lock")
      File.mkdir_p!(lock)
      File.write!(Path.join(lock, "pid"), Integer.to_string(gone))

      assert {:ok, _collected} = Argus.Store.collect(store: store)
      refute File.exists?(lock)
      assert Path.wildcard(Path.join(store, "collect.lock*")) == []
    end

    test "a store never collected is overdue a month after it was made", %{store: store} do
      now = System.os_time(:second)
      refute Argus.Store.overdue?(store, now)
      assert Argus.Store.overdue?(store, now + 31 * 24 * 60 * 60)

      assert {:ok, _collected} = Argus.Store.collect(store: store)
      refute Argus.Store.overdue?(store, now + 29 * 24 * 60 * 60)
      assert Argus.Store.overdue?(store, now + 32 * 24 * 60 * 60)
      refute Argus.Store.overdue?(Path.join(store, "none"), now)
    end

    test "an overdue store is said to be so once a day", %{store: store} do
      day = 24 * 60 * 60
      late = System.os_time(:second) + 31 * day

      refute Argus.Store.remind?(store, late - 2 * day)
      assert Argus.Store.remind?(store, late)
      refute Argus.Store.remind?(store, late + 60)
      refute Argus.Store.remind?(store, late + day - 1)
      assert Argus.Store.remind?(store, late + day)
    end

    @month 30 * 24 * 60 * 60

    # A process that has exited: its number names no live one now.
    defp gone_pid do
      port = Port.open({:spawn_executable, System.find_executable("true")}, [:exit_status])
      {:os_pid, gone} = Port.info(port, :os_pid)
      assert_receive {^port, {:exit_status, 0}}, 5_000
      gone
    end

    # A toolchain directory as `Argus.FlowLog.Toolchain` makes one, last
    # used `ago` seconds before `now`.
    defp toolchain!(flowlog, name, now, ago) do
      dir = Path.join(flowlog, name)
      Enum.each(~w(bin engines logs sources), &File.mkdir_p!(Path.join(dir, &1)))
      tool = Path.join([dir, "bin", "argus-flowlog-tool"])
      File.write!(tool, "tool")
      Enum.each([tool, Path.join(dir, "logs")], &File.touch!(&1, now - 400 * 24 * 60 * 60))
      File.touch!(Path.join(dir, "used"), now - ago)
      dir
    end

    test "the toolchain directory loses rule trees and bundles of other versions", %{
      store: store,
      tmp_dir: tmp
    } do
      flowlog = Path.join(tmp, "flowlog")
      digest = fn char -> String.duplicate(char, 64) end

      # Rule trees: this version's, another's from today, and another's
      # and a half-unpacked one from two days ago.
      own = Argus.RuleTree.Embedded.unpack!(Path.join(flowlog, "dl"))
      fresh = Path.join([flowlog, "dl", digest.("1")])
      stale = Path.join([flowlog, "dl", digest.("2")])
      half = Path.join([flowlog, "dl", "." <> digest.("3") <> ".123.4"])
      Enum.each([fresh, stale, half], &File.mkdir_p!/1)
      Enum.each([stale, half], &old!(&1, 2 * 24 * 60 * 60))

      # Bundles of other releases: one unpacked today (another version of
      # argus here may be running on it), one untouched for two months.
      recent = Path.join([flowlog, "prebuilt", digest.("4")])
      unused = Path.join([flowlog, "prebuilt", digest.("5")])
      Enum.each([recent, unused], &File.mkdir_p!/1)
      old!(unused, 2 * @month)

      assert {:ok, collected} = Argus.Store.collect(store: store, flowlog: flowlog)
      assert %{rule_trees: 2, toolchains: 1} = collected
      assert collected.removed == Enum.sort([stale, half, unused])

      assert File.dir?(own)
      assert File.dir?(fresh)
      assert File.dir?(recent)
      refute File.exists?(stale)
      refute File.exists?(half)
      refute File.exists?(unused)
    end

    property "a toolchain goes a month after its last use, whoever built it", %{
      store: store,
      tmp_dir: tmp
    } do
      now = System.os_time(:second)

      check all(
              ages <- uniq_list_of(integer(0..(3 * @month)), min_length: 1, max_length: 5),
              max_runs: 10
            ) do
        flowlog = Path.join(tmp, "flowlog-#{System.unique_integer([:positive])}")

        dirs =
          for {ago, index} <- Enum.with_index(ages) do
            name = String.duplicate(Integer.to_string(index, 16), 24)
            {toolchain!(flowlog, name, now, ago), ago}
          end

        assert {:ok, collected} = Argus.Store.collect([store: store, flowlog: flowlog], now: now)

        for {dir, ago} <- dirs do
          assert File.dir?(dir) == ago <= @month,
                 "a toolchain last used #{div(ago, 86_400)} days ago"
        end

        assert collected.toolchains == Enum.count(dirs, fn {_dir, ago} -> ago > @month end)
      end
    end

    # The collector's own toolchain is no measure: a weekly job without
    # Rust on its PATH, another version of argus or another rustc each
    # name another, and the toolchain the machine's runs use stays.
    test "a collection by a process that has no Rust keeps the toolchains in use", %{
      store: store,
      tmp_dir: tmp
    } do
      flowlog = Path.join(tmp, "flowlog")
      now = System.os_time(:second)
      used = toolchain!(flowlog, String.duplicate("a", 24), now, 60)
      compiled = Path.join([used, "engines", "program", "engine"])
      File.mkdir_p!(Path.dirname(compiled))
      File.write!(compiled, "an engine that took minutes to build")
      File.touch!(Path.dirname(compiled), now - 2 * @week)
      idle = toolchain!(flowlog, String.duplicate("b", 24), now, 2 * @month)

      collected =
        Peer.run(Peer.start!(), fn ->
          System.put_env("ARGUS_CARGO", "/nonexistent/cargo")
          System.put_env("ARGUS_FLOWLOG_PREBUILT", "0")
          System.put_env("PATH", "/usr/bin:/bin")
          {:ok, collected} = Argus.Store.collect([store: store, flowlog: flowlog], now: now)
          collected
        end)

      assert collected.toolchains == 1
      assert File.regular?(compiled)
      refute File.exists?(idle)
    end

    test "under each toolchain that stays, plans and logs unused for a week go", %{
      store: store,
      tmp_dir: tmp
    } do
      flowlog = Path.join(tmp, "flowlog")
      now = System.os_time(:second)

      for name <- [String.duplicate("a", 24), String.duplicate("b", 24)] do
        dir = toolchain!(flowlog, name, now, 60)
        engines = Path.join(dir, "engines")
        logs = Path.join(dir, "logs")

        plan = fn name, compiled? ->
          dir = Path.join(engines, name)
          File.mkdir_p!(dir)
          File.write!(Path.join(dir, "generic.plan"), "plan")
          if compiled?, do: File.write!(Path.join(dir, "engine"), "engine")
          old!(dir, 2 * @week)
        end

        unused = plan.("unused", false)
        compiled = plan.("compiled", true)
        # Solved yesterday: its run log says so.
        used = plan.("used", false)
        File.write!(Path.join(logs, "run-used.log"), "ran")

        old_log =
          old!(Path.join(logs, "build-unused.log") |> tap(&File.write!(&1, "")), 2 * @week)

        {dir, unused, compiled, used, old_log}
      end
      |> then(fn made ->
        assert {:ok, %{engines: 2, logs: 2, toolchains: 0}} =
                 Argus.Store.collect([store: store, flowlog: flowlog], now: now)

        for {dir, unused, compiled, used, old_log} <- made do
          refute File.exists?(unused)
          assert File.dir?(compiled)
          assert File.dir?(used)
          refute File.exists?(old_log)
          assert File.regular?(Path.join([dir, "logs", "run-used.log"]))
        end
      end)
    end

    test "scratch of runs that are gone goes, the store's too; a live run's stays", %{
      store: store,
      tmp_dir: tmp
    } do
      gone = gone_pid()

      scratch = Path.join(tmp, "scratch")
      left = Path.join(scratch, "argus_flowlog_solve_#{gone}_7")
      live = Path.join(scratch, "argus_#{System.pid()}_7")
      other = Path.join(scratch, "someone-elses_#{gone}_7")
      # What a killed run left in the blob store itself, made a moment
      # ago: the store's own collection would keep it for a day.
      in_store = Path.join([store, "scratch", "#{gone}.8cbee4b7-17731"])
      in_flight = Path.join([store, "tmp", "#{gone}.8cbee4b7-9"])
      mine = Path.join([store, "scratch", "#{System.pid()}.8cbee4b7-3"])
      Enum.each([left, live, other, in_store, mine], &File.mkdir_p!/1)
      File.mkdir_p!(Path.dirname(in_flight))
      File.write!(in_flight, "half a write")

      assert {:ok, %{scratch: 3} = collected} =
               Argus.Store.collect(store: store, scratch: scratch)

      assert collected.removed == Enum.sort([left, in_store, in_flight])
      refute File.exists?(left)
      refute File.exists?(in_store)
      refute File.exists?(in_flight)
      assert File.dir?(live)
      assert File.dir?(other)
      assert File.dir?(mine)

      # And it says where they were.
      assert Enum.any?(
               Argus.Store.describe(collected),
               &(&1 ==
                   "removed 3 scratch directories of runs that are gone from #{scratch} and #{store}")
             )
    end

    # More makers than one question to the shell holds: each is asked
    # about once, and the answers are put together.
    test "thousands of runs' scratch goes, and a live run's among them stays", %{
      store: store,
      tmp_dir: tmp
    } do
      scratch = Path.join(tmp, "scratch")
      # Numbers past any system's greatest process: none is alive.
      dead = for n <- 1..2500, do: Path.join(scratch, "argus_#{4_000_000_000 + n}_1")
      live = Path.join(scratch, "argus_#{System.pid()}_1")
      Enum.each([live | dead], &File.mkdir_p!/1)

      assert {:ok, %{scratch: 2500}} = Argus.Store.collect(store: store, scratch: scratch)
      assert File.ls!(scratch) == [Path.basename(live)]
    end

    test "where no store has been made, none is, and the rest is collected", %{tmp_dir: tmp} do
      absent = Path.join(tmp, "no-store")
      scratch = Path.join(tmp, "scratch")
      left = Path.join(scratch, "argus_#{gone_pid()}_1")
      File.mkdir_p!(left)

      assert {:ok, %{blobs: nil, scratch: 1} = collected} =
               Argus.Store.collect(store: absent, scratch: scratch)

      refute File.exists?(absent)
      refute File.exists?(left)
      assert hd(Argus.Store.describe(collected)) =~ "#{absent}: no store there"
    end

    # Whatever the roots hold, a collection removes entries of the roots
    # alone: every path it removed was under one, and everything beside
    # them is as it was, links out of a root included.
    property "nothing outside the roots is removed", %{tmp_dir: tmp} do
      gone = gone_pid()

      hex = fn n, width ->
        String.duplicate(Integer.to_string(rem(n, 16), 16) |> String.downcase(), width)
      end

      entry =
        one_of([
          map(integer(0..15), &{:scratch, "argus_#{gone}_#{&1}"}),
          map(integer(0..15), &{:scratch, "argus_flowlog_#{gone}_#{&1}"}),
          map(integer(0..15), &{:scratch, "notes-#{&1}"}),
          map(integer(0..15), &{:flowlog, hex.(&1, 24)}),
          map(integer(0..15), &{:flowlog, Path.join("dl", hex.(&1, 64))}),
          map(integer(0..15), &{:flowlog, Path.join("prebuilt", hex.(&1, 64))}),
          map(integer(0..15), &{:store, Path.join("scratch", "#{gone}.abc-#{&1}")}),
          map(integer(0..15), &{:store, Path.join(["dl", "rules", hex.(&1, 64)])})
        ])

      check all(
              entries <-
                uniq_list_of(tuple({entry, boolean()}), max_length: 12, uniq_fun: &elem(&1, 0)),
              max_runs: 15
            ) do
        base = Path.join(tmp, "run-#{System.unique_integer([:positive])}")
        roots = Map.new([:store, :flowlog, :scratch], &{&1, Path.join([base, "roots", "#{&1}"])})
        {:ok, _blob} = Roux.Blob.open(roots.store)

        outside = Path.join(base, "outside")
        File.mkdir_p!(Path.join(outside, "kept"))
        File.write!(Path.join([outside, "kept", "file"]), "someone's")

        long_ago = System.os_time(:second) - 400 * 24 * 60 * 60

        for {{root, name}, link?} <- entries do
          path = Path.join(roots[root], name)
          File.mkdir_p!(Path.dirname(path))

          # A link out of the root, or a directory shaped as argus's own.
          if link? do
            File.ln_s!(Path.join(outside, "kept"), path)
          else
            Enum.each(~w(engines sources), &File.mkdir_p!(Path.join(path, &1)))
            File.touch!(path, long_ago)
          end
        end

        assert {:ok, collected} = Argus.Store.collect(Map.to_list(roots))

        for path <- collected.removed do
          assert Enum.any?(Map.values(roots), &String.starts_with?(path, &1 <> "/")),
                 "#{path} is under no root"
        end

        assert File.read!(Path.join([outside, "kept", "file"])) == "someone's"
        assert File.ls!(outside) == ["kept"]
        assert Enum.sort(File.ls!(base)) == ["outside", "roots"]
      end
    end
  end

  describe "scratch/1" do
    @describetag :tmp_dir

    test "is under ARGUS_HOME, named for this process, and a collection knows it", %{tmp_dir: tmp} do
      home = Path.join(tmp, "home")

      {root, dirs} =
        Peer.run(Peer.start!(), fn ->
          System.put_env("ARGUS_HOME", home)
          root = Argus.Store.scratch_root()

          dirs =
            for kind <- [nil, "flowlog", "flowlog_solve", "bench"], do: Argus.Store.scratch!(kind)

          {root, dirs}
        end)

      assert root == Path.join(home, "scratch")

      for dir <- dirs do
        assert Path.dirname(dir) == root
        assert File.dir?(dir)
      end

      assert length(Enum.uniq(dirs)) == length(dirs)

      # Its maker was the peer's process, which is still there: a
      # collection leaves every one of them.
      store = Path.join(home, "store")
      assert {:ok, %{scratch: 0}} = Argus.Store.collect(store: store, scratch: root)
      assert Enum.all?(dirs, &File.dir?/1)
    end

    test "nothing under lib makes a scratch directory anywhere else" do
      offenders =
        for path <- Path.wildcard("lib/**/*.ex"),
            path != "lib/argus/store.ex",
            source = File.read!(path),
            source =~ ~r/System\.tmp_dir!?\(\)[^\n]*\n?[^\n]*"argus_/,
            do: path

      assert offenders == []
    end
  end

  describe "the environment" do
    test "is read in `Argus.Env` and nowhere else under lib or dev" do
      # `PATH` and `TERM` are the system's, read where a program is run
      # and a terminal asked about; an extractor's documentation names
      # the function it models.
      allowed = ~r/"(PATH|TERM)"|^\s*(#|.*`System\.get_env)/

      readers =
        for path <- Path.wildcard("{lib,dev}/**/*.ex"),
            path != "lib/argus/env.ex",
            {line, number} <- Enum.with_index(File.stream!(path), 1),
            line =~ ~r/System\.(get_env|fetch_env|put_env|delete_env)/,
            not (line =~ allowed),
            do: "#{path}:#{number}"

      assert readers == []
    end

    test "every variable a document names is one of the table's" do
      names = MapSet.new(Argus.Env.variables(), &elem(&1, 1))

      for path <- ["README.md", "CONTRIBUTING.md" | Path.wildcard("docs/{guides,design}/*.md")],
          [name] <- Regex.scan(~r/\bARGUS_[A-Z_]+\b/, File.read!(path)),
          # The suite's own variables are no part of the library.
          not String.starts_with?(name, ["ARGUS_TEST_", "ARGUS_MUTATE", "ARGUS_RECORD_"]),
          name not in ["ARGUS_PROPERTY_RUNS", "ARGUS_TUTORIAL_BUNDLE", "ARGUS_TUTORIAL_OUT"],
          uniq: true do
        assert name in names, "#{path} names #{name}, which Argus.Env does not list"
      end
    end

    test "an empty variable is an unset one" do
      # ARGUS_CORPUS_SETS is read by no other test.
      System.put_env("ARGUS_CORPUS_SETS", "")
      on_exit(fn -> System.delete_env("ARGUS_CORPUS_SETS") end)

      assert Argus.Env.get(:corpus_sets) == nil
      refute Argus.Env.set?(:corpus_sets)
      assert Argus.Env.positive(:corpus_sets) == nil
    end
  end
end
