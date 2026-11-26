defmodule Argus.Docs.GuidesTest do
  @moduledoc """
  The start-here guides (`docs/guides/`), held to the code: every
  `elixir` block of each is compiled or run as a doctest
  (`Herbrand.Test.DocExamples`), over the engines and the store the
  suite's other tests use.

  The modules a guide defines are written as BEAM files too, since the
  guides analyze them, and argus reads a module's compiled code.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Test.DocExamples

  @moduletag :flowlog

  @guides Path.expand("../../docs/guides", __DIR__)
  @beams Path.join([System.tmp_dir!(), "argus-guides", Atom.to_string(Mix.env())])

  for guide <- ~w(package-author.md reading-facts.md rule-author.md) do
    path = Path.join(@guides, guide)
    @external_resource path
    DocExamples.compile!(path, beams: @beams)
    doctest_file(path)
  end

  test "every guide under docs/guides is held here, and every fence names its language" do
    for path <- Path.wildcard(Path.join(@guides, "*.md")) do
      assert Path.basename(path) in ~w(package-author.md reading-facts.md rule-author.md),
             "#{path} is not held"

      assert Enum.all?(DocExamples.blocks(path), &(&1.language in ["elixir", "sh", "text"]))
    end
  end
end
