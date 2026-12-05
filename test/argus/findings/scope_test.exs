defmodule Argus.Findings.ScopeTest do
  use ExUnit.Case, async: true

  alias Argus.Findings
  alias Argus.Findings.{Anchor, Names, Rows, Scope}
  alias Argus.Sites

  # A table whose module is spelled otherwise than the ID's text reads:
  # whatever answers from it did not read the ID.
  defp renamed do
    table = Sites.table(Demo, [{:run, 1, 30}, {:other, 0, 4}])

    %{
      table
      | functions:
          Enum.map(table.functions, fn row -> put_elem(row, 1, "Elsewhere") |> put_elem(3, 7) end)
    }
    |> Sites.of_table()
  end

  test "outside a build an ID is read as it is spelled" do
    assert {:ok, %{module: "Demo", idx: 3}} = Scope.fetch("Demo:run/1#3")
    assert Anchor.at_instr("Demo:run/1#3").mfa == {Demo, :run, 1}
  end

  test "inside a build the anchors, the names and the row order come from the table" do
    Scope.with_sites(renamed(), fn ->
      assert %{module: Elsewhere, mfa: {Elsewhere, :run, 7}, instr: %{idx: 3}} =
               Anchor.at_instr("Demo:run/1#3")

      assert Anchor.at_instr("Demo:run/1#30") == Anchor.empty()
      assert Anchor.at_site("Demo:run/1#3", "M").module == Elsewhere
      assert Anchor.at_site_in_func("Demo:gone/1#3", "M:f/1").mfa == {M, :f, 1}
      assert Anchor.from_row(["dynamic", "Demo:other/0#1"]).module == Elsewhere
      assert Names.elsewhere("Demo:run/1#3", "Elsewhere:run/7") == ""
      assert Names.elsewhere("Demo:run/1#3", "Demo:run/1") == " in Elsewhere.run/7"
      assert Names.elsewhere("Demo:gone/1#3", "Demo:run/1") == ""

      relation = %{
        name: :r,
        doc: "",
        key: [:mod],
        earliest: :site,
        fields: [{:mod, :symbol, ""}, {:site, :instr_id, ""}]
      }

      # 12 before 6 as text, 6 before 12 in the function; an ID the
      # table does not hold comes last.
      assert Rows.dedupe(relation, [
               ["A", "Demo:run/1#12"],
               ["A", "Demo:run/1#6"],
               ["A", "Demo:run/1#99"]
             ]) ==
               [["A", "Demo:run/1#6"]]
    end)

    assert Anchor.at_instr("Demo:run/1#3").mfa == {Demo, :run, 1}
  end

  test "a scope inside another gives the outer one back, and a raise leaves none" do
    Scope.with_sites(renamed(), fn ->
      Scope.with_sites(Sites.spelled(), fn ->
        assert Anchor.at_instr("Demo:run/1#3").module == Demo
      end)

      assert Anchor.at_instr("Demo:run/1#3").module == Elsewhere
    end)

    assert_raise RuntimeError, fn -> Scope.with_sites(renamed(), fn -> raise "builder" end) end
    assert Anchor.at_instr("Demo:run/1#3").module == Demo
  end

  defmodule Sited do
    @behaviour Argus.Analysis

    @impl true
    def name, do: :sited

    @impl true
    def description, do: "Rows that name a site."

    @impl true
    # Never solved: the test hands this analysis its rows.
    def rules, do: __MODULE__.Rules

    @impl true
    def extractors, do: []

    @impl true
    def output_relations,
      do: [%{name: :sited_row, doc: "A site.", fields: [{:site, :instr_id, "the site"}]}]

    @impl true
    def finding(:sited_row, [site]),
      do: Findings.new(:info, "A site", "At a site.", at: Findings.at_instr(site))
  end

  test "a build anchors by the table it is given, `Argus.Findings.build/2` by the spelling" do
    rows = %{"sited_row" => [["Demo:run/1#3"]]}
    assert {[%{module: Elsewhere}], []} = Findings.Build.build(Sited, rows, renamed())
    assert [%{module: Demo}] = Findings.build(Sited, rows)
  end
end
