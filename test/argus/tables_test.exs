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
    assert Tables.call([":gen_server", "call", 3, 0, {:arg, 2}]) == {:gen_server, :call, 3}

    assert Tables.call([":erlang", "binary_to_term", {:arity, 1}]) ==
             {:erlang, :binary_to_term, 1}

    assert Macro.to_string(Tables.call_pattern(["Task.Supervisor", "async", {:any_arity}])) ==
             "{Task.Supervisor, :async, _}"

    assert Macro.to_string(Tables.call_pattern(["Task.Supervisor", "async", {:arity, 3}])) ==
             "{Task.Supervisor, :async, 3}"
  end

  test "the rows a program of tables derives, by output" do
    assert %{"raising_call_counted" => counted} = Tables.derived(Argus.Raises.Counted)

    # A join of the tables: a call of a class the reader counts, less
    # what the reader leaves out.
    assert ["term_validation", ":erlang", "error", 1] in counted
    refute ["term_validation", ":erlang", "error", 2] in counted
    assert ["never_returns", ":erlang", "error", 2] in counted
    assert counted == Enum.sort(counted)
  end

  test "a table module alone is no program to solve: it declares no output" do
    assert_raise ArgumentError, ~r/could not be solved/, fn ->
      Tables.derived(Argus.Rules.Clientlib.RaiseTables)
    end
  end
end
