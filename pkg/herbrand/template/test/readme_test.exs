defmodule Herbrand.ReadmeTest do
  @moduledoc """
  The README's examples, held to the library: the modules it shows
  compile, link and check, and the calls it shows answer what it says.

  A block that is a fragment of a project's own file (its `deps`, its
  `project`, its formatter) defines no module and is not run.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Test.DocExamples

  @readme Path.expand("../README.md", __DIR__)
  @external_resource @readme

  # The modules the README defines, compiled before its doctests.
  @modules DocExamples.compile!(@readme, only: :modules)
  doctest_file(@readme)

  defp modules, do: @modules

  test "the modules the README shows link and check" do
    rules = Enum.filter(modules(), &Herbrand.Rules.rules?/1)
    programs = Enum.filter(modules(), &Herbrand.Program.program?/1)
    assert rules != [] and programs != []

    for module <- rules ++ programs do
      assert {:ok, %Herbrand.Elaborated{}} = Herbrand.check(module), inspect(module)
    end
  end

  test "every fence names its language, and some of them run" do
    blocks = DocExamples.blocks(@readme)
    assert Enum.all?(blocks, &(&1.language in ["elixir", "sh", "text"]))
    assert Enum.any?(blocks, &DocExamples.doctest?(&1.code))
  end
end
