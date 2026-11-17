defmodule Argus.Kinds.ReadAfterAckTest do
  @moduledoc """
  A socket read with no timeout in `init/1` holds the start where it
  comes before the acknowledgement, and not where it comes after.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ReadAfterAck, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :startup)}
  end

  test "a read before the acknowledgement", %{found: found} do
    assert_reports(found, Fixture.ReadsBeforeAck, {:init, 1}, "unbounded_effect_in_init/recv")
  end

  test "a read after the acknowledgement", %{found: found} do
    refute_reports(found, Fixture.ReadsAfterAck)
  end
end
