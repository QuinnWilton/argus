defmodule Argus.Kinds.DuplicatesTest do
  @moduledoc """
  One bug is reported once (`Argus.Test.Duplicates`): no finding is at
  a helper and again, as the same kind, at the helper's only caller.
  Held of the kinds fixtures by every run, and of every fixture module
  the suite compiles under `:parity`. The pairs that are two faults
  and not one are listed with what was read to say so
  (`test/kinds/duplicates_exceptions.exs`), and each must still be
  there. The scenarios hold the same of every generated program
  (`Argus.Test.Scenarios`).
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Duplicates
  alias Argus.Test.Metamorphic
  alias Argus.Test.Metamorphic.Relations

  @moduletag :flowlog

  exceptions = Path.expand("duplicates_exceptions.exs", __DIR__)
  @external_resource exceptions
  @exceptions exceptions |> Code.eval_file() |> elem(0)

  # The pairs of a report, each as an exception is written.
  defp pairs(findings, beams, name) do
    for %{analysis: analysis, kind: kind, helper: {module, helper, arity}, caller: caller} <-
          Duplicates.pairs(findings, beams),
        {_module, caller, caller_arity} = caller,
        do: %{
          analysis: analysis,
          kind: kind,
          module: name.(module),
          helper: {helper, arity},
          caller: {caller, caller_arity}
        }
  end

  defp check!(found, listed) do
    assert found -- listed == [],
           "reported at a helper and again at its only caller, which is one bug said " <>
             "twice unless the two are read to be two (then list the pair in " <>
             "test/kinds/duplicates_exceptions.exs with the reason):\n" <>
             inspect(found -- listed, pretty: true, limit: :infinity)

    assert listed -- found == [],
           "listed in test/kinds/duplicates_exceptions.exs and no longer reported twice: " <>
             "remove the entry\n" <> inspect(listed -- found, pretty: true, limit: :infinity)
  end

  defp listed(corpus) do
    for %{corpus: ^corpus} = exception <- @exceptions,
        do: Map.drop(exception, [:reason, :corpus])
  end

  test "no finding of the kinds fixtures is at a helper and again at its only caller" do
    %{program: program, findings: findings} = Relations.fixtures()

    findings
    |> pairs(program.beams, &Metamorphic.local_name(&1, program.root))
    |> check!(listed(:kinds))
  end

  @tag :parity
  test "nor is any finding of the fixture modules the suite compiles" do
    prefixes = ["Elixir.Argus.Test.Fixtures.", "Elixir.Argus.Test.Soundness.", "Elixir.Excl."]

    beams =
      for beam <- Path.wildcard(Path.join(Mix.Project.compile_path(), "*.beam")),
          String.starts_with?(Path.basename(beam), prefixes),
          do: beam

    beams |> Metamorphic.findings() |> pairs(beams, &inspect/1) |> check!(listed(:suite))
  end
end
