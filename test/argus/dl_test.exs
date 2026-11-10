defmodule Argus.DlTest do
  @moduledoc """
  The rules a build carries (`Argus.Dl.Embedded`) are the tree the rule
  modules are written as (`Argus.Rules.tree/0`), file for file, and
  unpack once per tree, atomically.
  """

  use ExUnit.Case, async: true

  alias Argus.Dl.Embedded

  @moduletag :tmp_dir

  test "the rules are the tree the code carries, unpacked under the store" do
    assert Argus.Dl.shipped() == Path.join(Argus.Dirs.dl(), Embedded.digest())
    assert File.regular?(Path.join(Argus.Dl.root(), "base.dl"))
    assert Argus.Dl.path("stage0.dl") == Path.join(Argus.Dl.root(), "stage0.dl")

    for {relative, content} <- Embedded.files() do
      assert File.read!(Path.join(Argus.Dl.shipped(), relative)) == content
    end
  end

  test "the embedded tree is the one the rule modules are written as, file for file" do
    assert Embedded.files() == Argus.Rules.tree()
  end

  # The rules are written once, as modules: a `.dl` file in the
  # repository would be a second copy that nothing reads.
  test "the application keeps no rule file of its own on disk" do
    assert Path.wildcard(Path.join(:code.priv_dir(:argus_beam), "**/*.dl")) == []
  end

  test "unpacking writes the tree under its digest, once", %{tmp_dir: dir} do
    target = Embedded.unpack!(dir)
    assert target == Path.join(dir, Embedded.digest())

    for {relative, content} <- Embedded.files() do
      assert File.read!(Path.join(target, relative)) == content
    end

    # A second unpack finds it there and writes nothing.
    stat = File.stat!(Path.join(target, "base.dl"))
    assert Embedded.unpack!(dir) == target
    assert File.stat!(Path.join(target, "base.dl")) == stat

    # No staging directory is left behind.
    assert File.ls!(dir) == [Embedded.digest()]
  end

  test "runs racing to unpack agree on one tree", %{tmp_dir: dir} do
    targets =
      1..8
      |> Task.async_stream(fn _ -> Embedded.unpack!(dir) end, timeout: :infinity)
      |> Enum.map(fn {:ok, target} -> target end)
      |> Enum.uniq()

    assert targets == [Path.join(dir, Embedded.digest())]
    assert File.ls!(dir) == [Embedded.digest()]

    assert {"base.dl", File.read!(Path.join(hd(targets), "base.dl"))} in Embedded.files()
  end
end
