defmodule Argus.Design.AnalysisTest do
  # The design review as an analysis of a package's own: its program
  # links against the facts a run extracts, and its rows are findings,
  # each under its kind's name.
  use ExUnit.Case, async: false

  alias Argus.Analysis.Packaged

  @moduletag :flowlog
  @moduletag timeout: 300_000

  @precise [:private_candidate, :constant_argument, :unread_parameter, :unpassed_option]

  test "the kinds that state nothing untrue run by default, the others where named" do
    declared = Packaged.declared!(Argus.Design.Analysis)

    assert for(%{name: name, default: true} <- declared, do: name) == @precise

    assert Enum.sort(for %{name: name} <- declared, do: name) ==
             Enum.sort(for %{name: name} <- Argus.Design.Analysis.output_relations(), do: name)
  end

  test "a run that names it reports its default kinds, and a kind named beside it too" do
    # The project the review reads is this one, as the test build holds
    # it; the run extracts the modules named.
    modules = [Argus.Design.Ratchet, Argus.Design.Report, Argus.Design]

    {:ok, found} = Argus.run_analyses(modules, analyses: [Argus.Design.Analysis])

    # Whether these modules have findings is the review's to say (the
    # task's test holds what it finds): here, that each is a lead of a
    # default kind.
    assert Enum.all?(found.findings, &(&1.analysis in @precise and &1.severity == :info))

    {:ok, named} =
      Argus.run_analyses(modules, analyses: [Argus.Design.Analysis, :unused_export])

    assert Enum.all?(named.findings, &(&1.analysis in [:unused_export | @precise]))

    # Every row is built by the module's own builder, none falls back to
    # its raw columns.
    assert Enum.all?(named.findings, &is_binary(&1.title))
    refute Enum.any?(named.findings, &String.contains?(&1.title, "{:mfa"))
  end
end
