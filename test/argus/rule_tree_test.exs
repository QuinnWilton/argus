defmodule Argus.RuleTreeTest do
  @moduledoc """
  The rules a build carries (`Argus.RuleTree.Embedded`) are the tree the rule
  modules are written as (`Argus.Rules.tree/0`), file for file, and
  unpack once per tree, atomically.
  """

  use ExUnit.Case, async: true

  alias Argus.RuleTree.Embedded

  doctest Argus.RuleTree, only: [program: 1]

  @moduletag :tmp_dir

  # Some file of the tree: a program's.
  @program "stage0.dl"

  test "the rules are the tree the code carries, unpacked beside the toolchain" do
    assert Argus.RuleTree.unpacked() == Path.join(Argus.FlowLog.Toolchain.root(), "dl")
    assert Argus.RuleTree.shipped() == Path.join(Argus.RuleTree.unpacked(), Embedded.digest())
    refute String.starts_with?(Argus.RuleTree.shipped(), Argus.Graph.store_root() <> "/")
    assert File.regular?(Path.join(Argus.RuleTree.root(), @program))
    assert Argus.RuleTree.path(@program) == Path.join(Argus.RuleTree.root(), @program)

    for {relative, content} <- Embedded.files() do
      assert File.read!(Path.join(Argus.RuleTree.shipped(), relative)) == content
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
    stat = File.stat!(Path.join(target, @program))
    assert Embedded.unpack!(dir) == target
    assert File.stat!(Path.join(target, @program)) == stat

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

    assert {@program, File.read!(Path.join(hd(targets), @program))} in Embedded.files()
  end
end
