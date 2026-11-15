defmodule Argus.Clientlib.TablesTest.Rules do
  @moduledoc "The tables each ETS operation may touch, and the table of each site."

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.Vocabulary
  include Argus.Rules.Clientlib.Tables

  relation op_table(func: func_id, op: symbol, table: table_ident)
  output op_table

  rule op_table(func: f, op: o, table: t) do
    ets_operation(id: id, func: f, operation: o)
    ets_table(id, t)
  end

  relation op_any(func: func_id, op: symbol)
  output op_any

  rule op_any(f, o) do
    ets_operation(id: id, func: f, operation: o)
    may_touch_any_table(id)
  end

  relation site_of(site: symbol, table: table_ident)
  output site_of
  rule site_of(n, t), do: site_table(n, t)
end

defmodule Argus.Clientlib.TablesTest do
  @moduledoc """
  clientlib/tables.dl's one table identity (`table_ident`): which tables an
  operation may touch, as every analysis that asks "the same table?" reads
  it.
  """
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Pipeline
  alias Argus.Test.Fixtures.CheckThenAct
  alias Argus.Test.Fixtures.MissingRow

  @modules [
    CheckThenAct.EnsuredCache,
    CheckThenAct.TwoTablesOneName,
    MissingRow.HandedDebounce,
    MissingRow.OwnPrivateTable
  ]

  setup_all do
    tmp_dir = Path.join(System.tmp_dir!(), "tables_test_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(tmp_dir) end)

    facts_dir = Path.join(tmp_dir, "facts")
    {:ok, _} = Pipeline.run(@modules, facts_dir, extractors: Argus.Analyses.Races.extractors())
    Argus.Test.Stages.derive!(facts_dir)

    %{
      full: solve(facts_dir),
      approximated: solve_approximated(tmp_dir, facts_dir)
    }
  end

  # The words over every operation of the fixtures, keyed by the
  # operation's function.
  defp solve(facts_dir) do
    {:ok, results} = Argus.Test.Rules.run(__MODULE__.Rules, facts_dir)
    results
  end

  # The same facts, as a selective stage that resolved EnsuredCache's
  # table field-insensitively would leave them: its var_table rows kept,
  # and the table marked approximated.
  defp solve_approximated(tmp_dir, facts_dir) do
    approximated_dir = Path.join(tmp_dir, "approximated-facts")
    File.cp_r!(facts_dir, approximated_dir)

    # The file names each function by its id: read back with the
    # functions' given rows, a row names its function.
    read = fn relation ->
      facts_dir |> Path.join("#{relation}.facts") |> File.read!() |> Argus.Tsv.decode()
    end

    allocations = read.(:table_allocation)

    named =
      %{
        table_allocation: allocations,
        func_id__mfa__given: read.(:func_id__mfa__given),
        object__ets__given: read.(:object__ets__given)
      }
      |> Argus.Test.Facts.decode()
      |> Map.fetch!(:table_allocation)

    # A table is an object, which the stage's file holds as its id, as
    # the allocation's row does.
    tables =
      allocations
      |> Enum.zip(named)
      |> Enum.filter(fn {_row, [_, func, _]} -> func =~ "EnsuredCache" end)
      |> Enum.map_join(fn {row, _named} -> List.last(row) <> "\n" end)

    File.write!(Path.join(approximated_dir, "approximated_table.facts"), tables)
    solve(approximated_dir)
  end

  defp tables(results, func_part, op) do
    for [f, o, t] <- results["op_table"], f =~ func_part, o == op, uniq: true, do: t
  end

  defp any?(results, func_part, op),
    do: Enum.any?(results["op_any"], fn [f, o] -> f =~ func_part and o == op end)

  test "a table a helper returns is its :ets.new/2's named table", %{full: r} do
    assert tables(r, "EnsuredCache:put_if_absent", "lookup") == [{:named, ":ensured_cache"}]
    assert tables(r, "EnsuredCache:put_if_absent", "insert") == [{:named, ":ensured_cache"}]
  end

  test "two unnamed tables made under one atom are two sites", %{full: r} do
    [{:new, seen}] = tables(r, "TwoTablesOneName:copy", "lookup")
    [{:new, totals}] = Enum.uniq(tables(r, "TwoTablesOneName:copy", "insert"))
    assert seen != totals
  end

  test "a handed-in table is named by the way in, below it too", %{full: r} do
    [{:handed_in, 0, way_in} = handed] = tables(r, "HandedDebounce:log", "lookup")
    assert way_in =~ ~r/HandedDebounce:log\/3$/
    assert tables(r, "HandedDebounce:drop", "delete") == [handed]
    assert any?(r, "HandedDebounce:drop", "delete")
  end

  test "a parameter the program fills with its own table is that table", %{full: r} do
    assert [{:new, _site}] = tables(r, "OwnPrivateTable:log", "lookup")
    refute any?(r, "OwnPrivateTable:log", "lookup")
  end

  test "a table a selective stage resolved field-insensitively names no table",
       %{approximated: r} do
    assert tables(r, "EnsuredCache:put_if_absent", "lookup") == []
    assert any?(r, "EnsuredCache:put_if_absent", "lookup")
    # What the other fixtures' operations name is left alone.
    assert [{:new, _}] = tables(r, "OwnPrivateTable:log", "lookup")
  end
end
