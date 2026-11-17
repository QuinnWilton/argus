defmodule Argus.Kinds.IsolationTest do
  @moduledoc """
  What argus reports of the kinds fixtures does not depend on what
  they are solved beside, on which analyses are solved with which, or
  on whether the store has seen them: a family alone is reported as it
  is among the others, an analysis asked for alone as it is among the
  others, and a run answered from a store as the run that filled it.

  The first is what lets a test read one fixture's findings out of a
  solve of many, and a relation that fails it names a rule that joined
  one family's code to another's. It takes a solve a family, so it
  runs with the graph's other parity checks (`mix test --only parity`)
  and not on every edit.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Metamorphic
  alias Argus.Test.Metamorphic.Relations

  @moduletag :flowlog
  @moduletag :parity

  setup_all do
    %{base: Relations.fixtures()}
  end

  test "a family alone is reported as it is among the others", %{base: base} do
    differing =
      Metamorphic.families()
      |> Task.async_stream(
        fn {family, _source} ->
          alone = Relations.alone(family)
          modules = Metamorphic.modules(alone.program)

          among =
            MapSet.filter(base.places, fn {_analysis, _kind, module, _function, _arity} ->
              MapSet.member?(modules, module)
            end)

          {family, Metamorphic.differences(among, alone.places)}
        end,
        max_concurrency: 4,
        timeout: :infinity
      )
      |> Enum.flat_map(fn {:ok, {family, differences}} ->
        for {module, moved} <- differences, do: {family, module, moved}
      end)

    assert differing == [],
           "these modules are reported differently alone (gained) and among the other " <>
             "families (lost), so a rule joins one family's code to another's:\n" <>
             inspect(differing, pretty: true, limit: :infinity)
  end

  test "an analysis asked for alone reports what it reports among the others", %{base: base} do
    {:ok, analyses} = Argus.Analysis.set(:all)
    # One store for the analyses asked for one at a time, which has
    # never solved them together: in the store the base was solved in,
    # each would be answered from the solve this compares it with.
    store = Metamorphic.fresh_store!()

    alone =
      for analysis <- analyses, reduce: MapSet.new() do
        places ->
          base.program
          |> Metamorphic.findings(analyses: [analysis], store: store)
          |> Metamorphic.places(base.program.root)
          |> MapSet.union(places)
      end

    assert Metamorphic.differences(base.places, alone) == %{}
  end

  test "a run answered from a store reports what the run that filled it did", %{base: base} do
    store = Metamorphic.fresh_store!()
    cold = Metamorphic.findings(base.program, store: store)
    warm = Metamorphic.findings(base.program, store: store)

    # Whole findings: prose, anchors, frames and lines, not only kinds.
    assert Enum.sort(warm) == Enum.sort(cold)
    assert Enum.sort(cold) == Enum.sort(base.findings)
  end
end
