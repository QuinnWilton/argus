defmodule Argus.Kinds.NameOfReceivedPidTest.Rules do
  @moduledoc "The process each synchronous call is resolved to."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Staged.PointsTo

  relation asks(func: func_id, process: object)
  output asks

  rule asks(f, p), do: process_call(func: f, api_kind: "call", process: p)
end

defmodule Argus.Kinds.NameOfReceivedPidTest do
  @moduledoc """
  A call to a registered name is resolved to the registering module's
  server only where value flow does not say whose pid was registered.
  It is a guess the rules document, and the fixture holds where it is
  made and where it is not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.NameOfReceivedPid, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  test "a name registered for a pid a receive took is put down to the module's server",
       %{rows: rows} do
    module = Fixture.TakesInReceive

    assert [[asker, "server " <> start]] = rows_of(rows, "asks", module)
    assert asker == func(module, :ask, 0)
    assert String.starts_with?(start, func(module, :start_link, 1) <> "#")
  end

  test "a name registered for a pid a callback was handed is not", %{rows: rows} do
    assert rows_of(rows, "asks", Fixture.TakesInCallback) == []
  end
end
