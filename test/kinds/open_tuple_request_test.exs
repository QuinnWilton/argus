defmodule Argus.Kinds.OpenTupleRequestTest do
  @moduledoc """
  A tuple a server's API sends that no clause names is taken by a
  clause open to any tuple, and is reported where the open clause takes
  a tuple of another size.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.OpenTupleRequest, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a clause that takes any tuple takes the request", %{found: found} do
    refute_reports(found, Fixture.TakesAnyTuple)
  end

  test "a clause that takes a pair does not take three elements", %{found: found} do
    assert_reports(found, Fixture.TakesPairs, {:configure, 3}, "reply_defect/unhandled_tag")
  end
end
