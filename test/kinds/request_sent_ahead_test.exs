defmodule Argus.Kinds.RequestSentAheadTest.Rules do
  @moduledoc "The callbacks holding a site no request in the program enters."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Races

  relation idle(callback: func_id)
  output idle

  rule idle(callback), do: runs.unrequested(_, callback)
end

defmodule Argus.Kinds.RequestSentAheadTest do
  @moduledoc """
  A clause asked for only by a request sent ahead of its answer is
  entered, and what it starts is started; the same clause with no such
  request in the program is not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.RequestSentAhead, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  test "a clause a request sent ahead may be for is entered", %{rows: rows} do
    assert rows_of(rows, "idle", Fixture.AskedBySendRequest) == []
  end

  test "the clause with no request for it in the program is not", %{rows: rows} do
    callback = func(Fixture.AskedByNothing, :handle_call, 3)

    assert [callback] in rows_of(rows, "idle", Fixture.AskedByNothing)
  end
end
