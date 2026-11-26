defmodule Argus.Kinds.SharedClaimShapesTest do
  @moduledoc """
  A cache read that decides a mark of the same key is one claim however
  the store and the key reach the helpers that make the two: normalized
  by the caller, spelled in each helper, or taken out of a pair; and
  whoever is told of it, an export's caller or a private caller that
  acts on it.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.SharedClaimShapes, as: Fixture

  @kind "shared_store_claim"

  setup_all do
    %{found: found(nested(Fixture), :races)}
  end

  test "a key the caller normalizes for each helper is one key", %{found: found} do
    assert kinds(found, Fixture.NormalizedByCaller) == [@kind]
  end

  test "a key normalized one way for the check and another for the mark is two",
       %{found: found} do
    refute_reports(found, Fixture.NormalizedApart)
  end

  test "a key each helper spells and normalizes itself is one key", %{found: found} do
    assert kinds(found, Fixture.FixedKey) == [@kind]
  end

  test "a cache taken out of a pair the caller spells is one store", %{found: found} do
    assert kinds(found, Fixture.StoreInTuple) == [@kind]
  end

  test "and so is one taken out of a pair handed on", %{found: found} do
    assert kinds(found, Fixture.StoreInTupleHandedOn) == [@kind]
  end

  test "a cache named by the same pure call of the options at both sites is one store",
       %{found: found} do
    assert kinds(found, Fixture.StoreByOption) == [@kind]
  end

  test "a cache named by one option for the check and another for the mark is two",
       %{found: found} do
    refute_reports(found, Fixture.StoreByOtherOption)
  end

  test "a claim a private function makes and an export hands on is reported", %{found: found} do
    assert kinds(found, Fixture.VerdictThroughWrapper) == [@kind]
  end

  test "a claim a private function makes and its caller acts on is reported", %{found: found} do
    assert kinds(found, Fixture.VerdictDecidesACall) == [@kind]
  end
end
