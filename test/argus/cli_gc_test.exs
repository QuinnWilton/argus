defmodule Argus.CLIGcTest do
  @moduledoc """
  `argus gc` collects the blob store, the rule trees other builds
  unpacked, and the written rule modules no run used for a week
  (`Argus.Store.collect/2`, whose own tests hold the lock, the stamp
  and the toolchain directory); a store another user could have written
  is refused, and a rule module is never written into a root the store
  did not make.

  A collection is run over roots of the test's own
  (`Argus.CLI.collect/2`): the command's are the machine's, which every
  checkout shares, and a test that counted or removed what stood there
  answered for what other builds had left.
  """

  # ARGUS_CACHE_DIR is VM-wide.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Argus.Analysis.Catalog
  alias Argus.RuleTree.Embedded
  alias Argus.Test.Package

  @moduletag :tmp_dir

  # The command's roots are the environment's: every one it could reach
  # is the test's own for as long as the test runs.
  setup %{tmp_dir: dir} do
    store = Path.join(dir, "store")
    flowlog = Path.join(dir, "flowlog")
    File.mkdir_p!(Path.join(flowlog, "dl"))

    # ARGUS_HOME too: the command collects the scratch directory under
    # it, and the machine's is not the test's to collect.
    previous =
      for {name, value} <- [
            {"ARGUS_HOME", Path.join(dir, "home")},
            {"ARGUS_CACHE_DIR", store},
            {"ARGUS_FLOWLOG_DIR", flowlog}
          ] do
        was = System.get_env(name)
        System.put_env(name, value)
        {name, was}
      end

    on_exit(fn ->
      for {name, was} <- previous do
        if was, do: System.put_env(name, was), else: System.delete_env(name)
      end
    end)

    %{store: store, flowlog: flowlog}
  end

  test "no store is no entry to collect, and none is made", %{store: store} do
    output = capture_io(fn -> assert Argus.CLI.run(["gc"]) == 0 end)
    assert output == "argus gc: #{store}: no store there, so no entry to collect\n"
    refute File.exists?(store)
  end

  test "a store path that is a file is refused", %{store: store} do
    File.write!(store, "not a store")

    stderr =
      capture_io(:stderr, fn ->
        _stdout = capture_io(fn -> assert Argus.CLI.run(["gc"]) == 3 end)
      end)

    assert stderr =~ "refusing the blob store at #{store}: it is not a directory"
  end

  test "an unretained entry past its grace goes; another build's rules go", %{
    store: store,
    flowlog: flowlog
  } do
    unpacked = Path.join(flowlog, "dl")
    {:ok, blob} = Roux.Blob.open(store)
    {:ok, digest} = Roux.Blob.put(blob, "an entry nothing retains")
    # Past the store's window (twice its refresh interval), which a
    # collection's grace is never shorter than.
    past = System.os_time(:second) - Roux.Blob.window(blob) - 60
    File.touch!(Roux.Blob.path(blob, digest), past)

    # Beside the toolchain, where a build unpacks its rules: a tree of
    # another version, a day old, and this version's.
    stale = Path.join(unpacked, String.duplicate("1", 64))
    File.mkdir_p!(stale)
    File.touch!(stale, System.os_time(:second) - 2 * 24 * 60 * 60)
    own = Embedded.unpack!(unpacked)

    {:ok, {:dl, used}} = Catalog.written({:rules, Package.Rules}, %{at_least: [[2]]})
    {:ok, {:dl, unused}} = Catalog.written({:rules, Package.Rules}, %{at_least: [[3]]})
    assert String.starts_with?(used, Path.join([store, "dl", "rules"]) <> "/")
    File.touch!(Path.dirname(unused), System.os_time(:second) - 8 * 24 * 60 * 60)

    roots = [store: store, flowlog: flowlog]
    output = capture_io(fn -> assert Argus.CLI.collect(roots, grace: 0) == 0 end)

    assert output =~ "argus gc: #{store}: removed 1 ("
    assert output =~ "removed 1 unpacked rule trees of other versions from #{unpacked}"

    assert output =~
             "removed 1 written rule modules unused for a week from " <>
               Path.join([store, "dl", "rules"])

    refute Roux.Blob.member?(blob, digest)
    refute File.exists?(stale)
    assert File.dir?(own)
    assert File.regular?(used)
    refute File.exists?(unused)
  end

  test "a collection that could not read a root says it removed no entry", %{store: store} do
    {:ok, blob} = Roux.Blob.open(store)
    {:ok, digest} = Roux.Blob.put(blob, "an entry nothing retains")
    File.touch!(Roux.Blob.path(blob, digest), System.os_time(:second) - 2 * 24 * 60 * 60)
    File.mkdir_p!(Path.join(store, "roots"))
    File.write!(Path.join([store, "roots", "unreadable"]), "not a root")

    output = capture_io(fn -> assert Argus.CLI.collect(store: store) == 0 end)

    assert output =~ "so no stored entry was removed: collect again"
    assert Roux.Blob.member?(blob, digest)
  end

  test "a collection another process holds the lock of stops, and says whose", %{store: store} do
    {:ok, _blob} = Roux.Blob.open(store)
    lock = Path.join(store, "collect.lock")
    File.mkdir_p!(lock)
    File.write!(Path.join(lock, "pid"), System.pid())

    stderr = capture_io(:stderr, fn -> assert Argus.CLI.collect(store: store) == 3 end)
    assert stderr =~ "#{store} is being collected by another process (#{System.pid()})"
  end

  test "a store its group can write is refused, saying how to fix it", %{store: store} do
    {:ok, _blob} = Roux.Blob.open(store)
    File.chmod!(store, 0o775)

    stderr =
      capture_io(:stderr, fn ->
        _stdout = capture_io(fn -> assert Argus.CLI.run(["gc"]) == 3 end)
      end)

    assert stderr =~ "refusing the blob store at #{store}"
    assert stderr =~ "chmod go-w #{store}"
  end

  test "a rule module is written under a store root the store made", %{store: store} do
    refute File.exists?(store)
    assert {:ok, {:dl, path}} = Catalog.written({:rules, Package.Rules}, %{at_least: [[2]]})
    assert String.starts_with?(path, Path.join([store, "dl", "rules"]) <> "/")
    assert %File.Stat{mode: mode} = File.stat!(store)
    assert Bitwise.band(mode, 0o777) == 0o700
    assert File.regular?(Path.join(store, "FORMAT"))
  end
end
