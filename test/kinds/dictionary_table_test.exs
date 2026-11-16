defmodule Argus.Kinds.DictionaryTableTest do
  @moduledoc """
  A read that decides a write on a table its maker keeps in its own
  dictionary is reported once the table has left that process: as an
  argument of a process it starts, or in a closure that runs in one.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.DictionaryTable, as: Fixture

  @kind "ets_check_then_act/write"

  setup_all do
    %{found: found(nested(Fixture), :races)}
  end

  test "a table kept in the dictionary alone is its maker's", %{found: found} do
    refute_reports(found, Fixture.KeptAlone)
  end

  test "a table handed to a spawned process as an argument is not", %{found: found} do
    assert_reports(found, Fixture.HandedToSpawn, {:bump, 1}, @kind)
  end

  test "nor one a spawned closure captured, though one a closure run in place did is",
       %{found: found} do
    assert_reports(found, Fixture.CapturedBySpawn, {:bump, 1}, @kind)
    refute_reports(found, Fixture.CapturedByEach)
  end
end
