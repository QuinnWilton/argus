defmodule Argus.TablesTest do
  use ExUnit.Case, async: true

  alias Argus.Tables

  doctest Argus.Tables

  test "a rule module's facts by relation, each row's columns in order" do
    rows = Tables.rows(Argus.Rules.Clientlib.ApiTables)
    assert ["GenServer", "call", 2, 0, {:ms, 5000}] in rows["sync_call_api"]
    assert Enum.all?(rows["async_cast_api"], &match?([_mod, _name, _arity], &1))
  end

  test "a row's call as a value and as a pattern" do
    assert Tables.call([":gen_server", "call", 3, 0, 2, 0]) == {:gen_server, :call, 3}

    assert Macro.to_string(Tables.call_pattern(["Task.Supervisor", "async", -1])) ==
             "{Task.Supervisor, :async, _}"
  end
end
