defmodule Argus.Kinds.BuiltKeyTest do
  @moduledoc """
  A check and an act on a row under a key the function builds meet
  where the key is handed to a helper that holds one of them, or to two
  that hold both, and do not where the helpers are handed two keys or
  the write cannot clobber.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.BuiltKey, as: Fixture

  @kind "ets_check_then_act/write"

  setup_all do
    %{found: found(nested(Fixture), :races)}
  end

  test "the lookup in a helper handed the key the function inserts under", %{found: found} do
    assert_reports(found, Fixture.ReadInHelper, {:hit, 2}, @kind)
  end

  test "the lookup and the insert in helpers handed the one key", %{found: found} do
    assert_reports(found, Fixture.BothInHelpers, {:hit, 2}, @kind)
  end

  test "helpers handed two keys the function builds hold no pair", %{found: found} do
    refute_reports(found, Fixture.AnotherKeyWritten)
  end

  test "an insert_new in the helper is no clobber", %{found: found} do
    refute_reports(found, Fixture.InsertsNewInHelper)
  end
end
