defmodule Argus.Kinds.DictionaryPidTest.Rules do
  @moduledoc "The process each synchronous call is resolved to."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Staged.PointsTo

  relation asks(func: func_id, process: object)
  output asks

  rule asks(f, p), do: process_call(func: f, api_kind: "call", process: p)
end

defmodule Argus.Kinds.DictionaryPidTest do
  @moduledoc """
  A pid a process keeps in its dictionary is the target of a call that
  reads it back through a term's field, a second key, a helper of a
  helper or an updated term; a key another process put names no target.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.DictionaryPid, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  # The one process the module's call is resolved to, which must be the
  # server its own run/0 starts.
  defp assert_asks_own_server(rows, module, asker) do
    assert [[^asker, "start " <> start]] = rows_of(rows, "asks", module)
    assert String.starts_with?(start, func(module, :run, 0) <> "#")
  end

  test "read into a field of a term", %{rows: rows} do
    assert_asks_own_server(rows, Fixture.IntoField, func(Fixture.IntoField, :ask, 0))
  end

  test "put again under a second key", %{rows: rows} do
    assert_asks_own_server(rows, Fixture.UnderAnotherKey, func(Fixture.UnderAnotherKey, :run, 0))
  end

  test "read by a helper of a helper", %{rows: rows} do
    assert_asks_own_server(rows, Fixture.ThroughHelpers, func(Fixture.ThroughHelpers, :run, 0))
  end

  test "kept as a term that is read back and updated", %{rows: rows} do
    assert_asks_own_server(rows, Fixture.UpdatedTerm, func(Fixture.UpdatedTerm, :ask, 0))
  end

  test "registered under a name the call is made to", %{rows: rows} do
    module = Fixture.RegisteredFromDictionary
    assert_asks_own_server(rows, module, func(module, :run, 0))
  end

  test "a pid looked up by one name and registered under a second", %{rows: rows} do
    module = Fixture.RegisteredUnderSecondName
    assert_asks_own_server(rows, module, func(module, :run, 0))
  end

  test "a key put by another process names no target", %{rows: rows} do
    assert rows_of(rows, "asks", Fixture.PutElsewhere) == []
  end
end
