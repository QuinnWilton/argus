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

  for guide <- ~w(design-review.md package-author.md reading-facts.md rule-author.md) do
    path = Path.join(@guides, guide)
    @external_resource path
    DocExamples.compile!(path, beams: Path.join(@beams, Path.rootname(guide)))
    doctest_file(path)
  end

  # The rule-style guide shows fragments of rules beside whole modules.
  # Its whole modules are compiled, and each rule module among them is
  # linked against argus's library and checked.
  @rule_style Path.expand("../../docs/design/rule-style.md", __DIR__)
  @external_resource @rule_style
  @rule_style_modules DocExamples.compile!(@rule_style, only: :modules)

  defp rule_style_modules, do: @rule_style_modules

  test "the rule modules the rule-style guide shows whole link and check" do
    modules = Enum.filter(rule_style_modules(), &Herbrand.Rules.rules?/1)
    assert Enum.any?(modules)

    for module <- modules do
      errors =
        case Herbrand.check(module) do
          {:ok, _elaborated} -> []
          {:error, diagnostics} -> Enum.filter(diagnostics, &Herbrand.Diagnostic.error?/1)
        end

      assert errors == [], "#{inspect(module)}: #{inspect(Enum.map(errors, & &1.message))}"
    end
  end

  test "every guide under docs/guides is held here, and every fence names its language" do
    for path <- Path.wildcard(Path.join(@guides, "*.md")) do
      assert Path.basename(path) in ~w(design-review.md package-author.md reading-facts.md rule-author.md),
             "#{path} is not held"

      assert Enum.all?(DocExamples.blocks(path), &(&1.language in ["elixir", "sh", "text"]))
    end
  end
end
