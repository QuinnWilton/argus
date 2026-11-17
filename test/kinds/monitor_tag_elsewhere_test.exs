defmodule Argus.Kinds.MonitorTagElsewhereTest.Rules do
  @moduledoc "The functions that handle a monitor's end."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Coupling

  output down_handler
end

defmodule Argus.Kinds.MonitorTagElsewhereTest do
  @moduledoc """
  A clause headed by the tag a monitor names handles that monitor's
  end, though the monitor is taken in another module; a clause headed
  by a tag no monitor names handles none.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.MonitorTagElsewhere, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  test "the clause for a tag a monitor of another module names", %{rows: rows} do
    assert [[_mod, handler]] = rows_of(rows, "down_handler", Fixture.HandlesTheTag)
    assert handler == func(Fixture.HandlesTheTag, :handle_info, 2)
  end

  test "the clause for a tag no monitor names", %{rows: rows} do
    assert rows_of(rows, "down_handler", Fixture.HandlesAnotherTag) == []
  end
end
