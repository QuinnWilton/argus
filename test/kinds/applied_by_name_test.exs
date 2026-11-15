defmodule Argus.Kinds.AppliedByNameTest do
  @moduledoc """
  An `apply/3` of a spelled module and function on arguments built
  beforehand is a call of that function: its shared-table write is
  reported inside the transaction. The same apply of a module the
  caller hands in is a call of nothing known.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.AppliedByName, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :effects)}
  end

  test "a module and function spelled at the apply", %{found: found} do
    finding = assert_reports(found, Fixture.AppliesNamed, {:save, 1}, "effect_in_context/ets")
    assert_frame_in(finding, Fixture.Cache)
  end

  test "a module handed in", %{found: found} do
    refute_reports(found, Fixture.AppliesHandedIn)
  end
end
