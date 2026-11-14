defmodule Argus.Findings.RowsTest do
  use ExUnit.Case, async: true

  alias Argus.Findings
  alias Argus.Findings.Rows

  doctest Argus.Findings.Rows

  @relation %{
    name: :r,
    doc: "",
    key: {:kind, %{"a" => [:mod]}},
    fields: [{:kind, :symbol, ""}, {:mod, :symbol, ""}, {:site, :symbol, ""}]
  }

  test "a kind the key map does not name, with no default, is one finding per row" do
    rows = [["a", "M", "2"], ["a", "M", "1"], ["b", "M", "2"], ["b", "M", "1"]]
    assert Rows.dedupe(@relation, rows) == [["a", "M", "1"], ["b", "M", "1"], ["b", "M", "2"]]
    assert Findings.dedupe_rows(@relation, rows) == Rows.dedupe(@relation, rows)
  end

  describe "a column that holds a where" do
    @placed %{
      name: :r,
      doc: "",
      key: [:mod],
      fields: [{:mod, :symbol, ""}, {:site, {:value, :where}, ""}]
    }

    # What each constructor stood as while the column was text.
    defp spelled(rows) do
      for [mod, site] <- rows do
        [
          mod,
          case site do
            {:at, id} -> id
            {:nowhere} -> ""
            {:somewhere} -> "dynamic"
          end
        ]
      end
    end

    test "keeps the row, and the order, the text it stood for kept" do
      rows = [
        ["B", {:somewhere}],
        ["B", {:at, "B:f/0#1"}],
        ["A", {:at, "A:f/0#7"}],
        ["A", {:nowhere}],
        ["C", {:at, ":c:f/0#1"}],
        ["C", {:somewhere}]
      ]

      kept = Rows.dedupe(@placed, rows)
      assert kept == [["A", {:nowhere}], ["B", {:at, "B:f/0#1"}], ["C", {:at, ":c:f/0#1"}]]

      text = %{@placed | fields: [{:mod, :symbol, ""}, {:site, :symbol, ""}]}
      assert spelled(kept) == Rows.dedupe(text, spelled(rows))
      assert spelled(Rows.sort(rows)) == Enum.sort(spelled(rows))
    end

    test "is ranked by its instruction's index where a relation keeps the earliest" do
      relation = Map.put(@placed, :earliest, :site)
      rows = [["A", {:nowhere}], ["A", {:at, "A:f/0#10"}], ["A", {:at, "A:f/0#9"}]]
      assert Rows.dedupe(relation, rows) == [["A", {:at, "A:f/0#9"}]]

      assert Rows.dedupe(relation, [["A", {:somewhere}], ["A", {:nowhere}]]) == [
               ["A", {:nowhere}]
             ]
    end

    test "is shown in the generic rendering as the text it stood for" do
      assert Rows.raw_columns(@placed, ["M", {:at, "M:f/1#3"}]) == "mod=M, site=M:f/1#3"
      assert Rows.raw_columns(@placed, ["M", {:nowhere}]) == "mod=M, site="
      assert Rows.raw_columns(@placed, ["M", {:somewhere}]) == "mod=M, site=dynamic"
    end
  end

  test "position/2 finds a column and raises on one the relation lacks" do
    assert Rows.position(@relation, :site) == 2

    assert_raise ArgumentError, ~r/:nope is not in :r/, fn ->
      Rows.position(@relation, :nope)
    end
  end
end
