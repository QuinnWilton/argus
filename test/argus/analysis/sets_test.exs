defmodule Argus.Analysis.SetsTest do
  use ExUnit.Case, async: true

  alias Argus.Analysis.Catalog
  alias Argus.Analysis.Sets

  doctest Argus.Analysis.Sets
  doctest Argus.Analysis.Selection

  test "every analysis but coverage is in :all" do
    {:ok, all} = Sets.set(:all)
    assert Enum.sort(all ++ [:coverage]) == Enum.sort(Catalog.names())
  end

  test "the races concern is in the default set" do
    assert {:ok, default} = Sets.set(:default)
    assert :races in default
  end
end
