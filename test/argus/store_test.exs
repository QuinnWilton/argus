defmodule Argus.StoreTest do
  # Sync on purpose: ARGUS_NO_CACHE is read from the VM-wide environment,
  # and a concurrent test would find its store turned off under it.
  use ExUnit.Case, async: false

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
    alias Argus.Test.Peer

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

    test "the toolchain directory loses what this version will not read again", %{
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

      # A toolchain of other sources.
      other = Path.join(flowlog, String.duplicate("a", 24))
      Enum.each(~w(engines sources), &File.mkdir_p!(Path.join(other, &1)))

      assert {:ok, collected} = Argus.Store.collect(store: store, flowlog: flowlog)
      assert %{rule_trees: 2, toolchains: 1} = collected

      assert File.dir?(own)
      assert File.dir?(fresh)
      refute File.exists?(stale)
      refute File.exists?(half)
      refute File.exists?(other)
    end

    test "under this version's toolchain, plans and logs unused for a week go", %{
      store: store,
      tmp_dir: tmp
    } do
      flowlog = Path.join(tmp, "flowlog")

      case Argus.FlowLog.Toolchain.current_key() do
        nil ->
          # No Rust and no toolchain here: there is no directory of
          # this version's to collect under.
          assert {:ok, %{engines: 0, logs: 0}} =
                   Argus.Store.collect(store: store, flowlog: flowlog)

        key ->
          engines = Path.join([flowlog, key, "engines"])
          logs = Path.join([flowlog, key, "logs"])
          File.mkdir_p!(logs)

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

          assert {:ok, %{engines: 1, logs: 1}} =
                   Argus.Store.collect(store: store, flowlog: flowlog)

          refute File.exists?(unused)
          assert File.dir?(compiled)
          assert File.dir?(used)
          refute File.exists?(old_log)
          assert File.regular?(Path.join(logs, "run-used.log"))
      end
    end

    test "scratch directories of runs that are gone go; a live run's stay", %{
      store: store,
      tmp_dir: tmp
    } do
      port = Port.open({:spawn_executable, System.find_executable("true")}, [:exit_status])
      {:os_pid, gone} = Port.info(port, :os_pid)
      assert_receive {^port, {:exit_status, 0}}, 5_000

      scratch = Path.join(tmp, "scratch")
      left = Path.join(scratch, "argus_flowlog_solve_#{gone}_7")
      live = Path.join(scratch, "argus_#{System.pid()}_7")
      other = Path.join(scratch, "someone-elses_#{gone}_7")
      Enum.each([left, live, other], &File.mkdir_p!/1)

      assert {:ok, %{scratch: 1}} = Argus.Store.collect(store: store, scratch: scratch)
      refute File.exists?(left)
      assert File.dir?(live)
      assert File.dir?(other)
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
