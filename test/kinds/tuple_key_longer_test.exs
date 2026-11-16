defmodule Argus.Kinds.TupleKeyLongerTest do
  @moduledoc """
  A read that decides a write under a tuple key races with a delete
  under that key, and not with one under a key of fewer elements.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.TupleKeyLonger, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :races)}
  end

  test "a delete under a shorter key is of another row", %{found: found} do
    refute_reports(found, Fixture.ShorterRival)
  end

  test "a delete under the same key is a rival", %{found: found} do
    assert_reports(found, Fixture.SameRival, {:handle_cast, 2}, "ets_check_then_act/write")
  end
end
