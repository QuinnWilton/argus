defmodule Argus.Kinds.ForwardsFirstTest.Rules do
  @moduledoc "The literal a function's clause hands on as the first argument of a call."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Blocking

  output literal_first
end

defmodule Argus.Kinds.ForwardsFirstTest do
  @moduledoc """
  A clause that takes a literal atom and hands it on enters the callee
  with that atom. A clause that takes a binary or `nil` there says
  nothing of the callee's clause.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ForwardsFirst, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  test "an atom the clause takes is what the callee is entered with", %{rows: rows} do
    module = Fixture.ByAtom

    assert rows_of(rows, "literal_first", module) ==
             [[func(module, :route, 2), func(module, :deliver, 2), ":status"]]
  end

  test "a binary the clause takes names no clause of the callee", %{rows: rows} do
    assert rows_of(rows, "literal_first", Fixture.ByBinary) == []
  end

  test "nor does nil", %{rows: rows} do
    assert rows_of(rows, "literal_first", Fixture.ByNil) == []
  end

  test "a state machine's event clause hands on the event's type", %{rows: rows} do
    module = Fixture.ByEventType

    assert rows_of(rows, "literal_first", module) ==
             [[func(module, :handle_event, 4), func(module, :on_event, 4), ":info"]]
  end
end
