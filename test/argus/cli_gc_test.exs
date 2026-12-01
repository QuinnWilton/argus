defmodule Argus.CLIGcTest do
  @moduledoc """
  `argus gc` collects the blob store the environment names, the rule
  trees other builds unpacked, and the written rule modules no run used
  for a week; a store another user could have written is refused, and a
  rule module is never written into a root the store did not make.

  A collection that reaches the unpacked rule trees is run over roots of
  the test's own (`Argus.CLI.collect/3`): the command's are the
  machine's, which every checkout shares, and a test that counted or
  removed what stood there answered for what other builds had left.
  """

  # ARGUS_CACHE_DIR is VM-wide.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Argus.Analysis.Catalog
  alias Argus.Dl.Embedded
  alias Argus.Test.Package

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    previous = System.get_env("ARGUS_CACHE_DIR")
    store = Path.join(dir, "store")
    System.put_env("ARGUS_CACHE_DIR", store)

    on_exit(fn ->
      if previous,
        do: System.put_env("ARGUS_CACHE_DIR", previous),
        else: System.delete_env("ARGUS_CACHE_DIR")
    end)

    unpacked = Path.join(dir, "unpacked")
    File.mkdir_p!(unpacked)
    %{store: store, unpacked: unpacked}
  end

  test "no store is nothing to collect", %{store: store} do
    output = capture_io(fn -> assert Argus.CLI.run(["gc"]) == 0 end)
    assert output == "argus gc: #{store}: nothing to collect\n"
  end

  test "an unretained entry past its grace goes; another build's rules go", %{
    store: store,
    unpacked: unpacked
  } do
    {:ok, blob} = Roux.Blob.open(store)
    {:ok, digest} = Roux.Blob.put(blob, "an entry nothing retains")
    # Past the store's window (twice its refresh interval), which a
    # collection's grace is never shorter than.
    past = System.os_time(:second) - Roux.Blob.window(blob) - 60
    File.touch!(Roux.Blob.path(blob, digest), past)

    # A tree an earlier argus unpacked in the store, and a rule module
    # written there that no run has used for a week beside one used
    # today.
    old = Path.join([store, "dl", String.duplicate("0", 64)])
    File.mkdir_p!(old)
    File.touch!(old, System.os_time(:second) - 2 * 24 * 60 * 60)
    current = Embedded.unpack!(Path.join(store, "dl"))

    # The same beside the toolchain, where a build unpacks its own: one
    # of another version, a day old, and one of this version.
    stale = Path.join(unpacked, String.duplicate("1", 64))
    File.mkdir_p!(stale)
    File.touch!(stale, System.os_time(:second) - 2 * 24 * 60 * 60)
    own = Embedded.unpack!(unpacked)

    {:ok, {:custom, used}} = Catalog.written({:rules, Package.Rules}, %{at_least: [[2]]})
    {:ok, {:custom, unused}} = Catalog.written({:rules, Package.Rules}, %{at_least: [[3]]})
    assert String.starts_with?(used, Path.join([store, "dl", "rules"]) <> "/")
    File.touch!(Path.dirname(unused), System.os_time(:second) - 8 * 24 * 60 * 60)

    output = capture_io(fn -> assert Argus.CLI.collect(store, unpacked, grace: 0) == 0 end)

    assert output =~ "removed 1 ("
    assert output =~ "removed 2 unpacked rule trees of other versions"
    assert output =~ "removed 1 written rule modules unused for a week"
    refute Roux.Blob.member?(blob, digest)
    refute File.exists?(old)
    refute File.exists?(stale)
    assert File.dir?(current)
    assert File.dir?(own)
    assert File.regular?(used)
    refute File.exists?(unused)
  end

  test "a collection that could not read a root says it removed no entry", %{
    store: store,
    unpacked: unpacked
  } do
    {:ok, blob} = Roux.Blob.open(store)
    {:ok, digest} = Roux.Blob.put(blob, "an entry nothing retains")
    File.touch!(Roux.Blob.path(blob, digest), System.os_time(:second) - 2 * 24 * 60 * 60)
    File.mkdir_p!(Path.join(store, "roots"))
    File.write!(Path.join([store, "roots", "unreadable"]), "not a root")

    output = capture_io(fn -> assert Argus.CLI.collect(store, unpacked) == 0 end)

    assert output =~ "so no stored entry was removed: run argus gc again"
    assert Roux.Blob.member?(blob, digest)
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
    assert {:ok, {:custom, path}} = Catalog.written({:rules, Package.Rules}, %{at_least: [[2]]})
    assert String.starts_with?(path, Path.join([store, "dl", "rules"]) <> "/")
    assert %File.Stat{mode: mode} = File.stat!(store)
    assert Bitwise.band(mode, 0o777) == 0o700
    assert File.regular?(Path.join(store, "FORMAT"))
  end
end
