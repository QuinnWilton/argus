defmodule Argus.CorpusMilestoneTest do
  @moduledoc """
  The milestone's checkouts (`test/corpus/milestone.exs`) are checkouts
  the pairs pin: a name that is none would be left out of every
  milestone run.
  """

  use ExUnit.Case, async: true

  alias Argus.Corpus

  test "every checkout the milestone names is one a pair pins" do
    pinned =
      for {checkout, _pair, _side} <- Corpus.checkouts(Corpus.pairs()),
          into: MapSet.new(),
          do: checkout.name

    names = Corpus.milestone()
    assert names != []
    assert names == Enum.uniq(names)
    assert Enum.reject(names, &(&1 in pinned)) == []
  end
end
