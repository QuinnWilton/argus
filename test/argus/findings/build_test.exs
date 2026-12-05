defmodule Argus.Findings.BuildTest do
  use ExUnit.Case, async: true

  alias Argus.Findings
  alias Argus.Findings.Build

  defmodule CustomEvidence do
    @moduledoc false
    alias Argus.Findings

    def name, do: :custom_evidence

    def output_relations do
      [
        %{name: :finding, fields: [{:mod, :symbol, "module"}], doc: "a finding"},
        %{
          name: :witness,
          fields: [{:mod, :symbol, "module"}, {:site, :symbol, "site"}],
          evidence: %{of: :finding, on: [:mod]},
          doc: "its witnesses"
        }
      ]
    end

    def finding(:finding, ["boom"]), do: raise("no boom")
    def finding(:finding, [mod]), do: Findings.new(:info, "t", "d", at: Findings.at_module(mod))

    def evidence(:witness, [_mod, "boom"]), do: raise("no boom")
    def evidence(:witness, [_mod, site]), do: Findings.related("witness", Findings.at_instr(site))
  end

  test "a raising row is returned as a failure beside the findings" do
    results = %{
      "finding" => [["Foo"], ["boom"]],
      "witness" => [["Foo", "Foo:f/0#1"], ["Foo", "boom"]]
    }

    {findings, failures} = Build.build(CustomEvidence, results)

    assert length(findings) == 2

    assert Enum.map(failures, &{&1.relation, &1.row}) == [
             {:finding, ["boom"]},
             {:witness, ["Foo", "boom"]}
           ]

    assert Enum.all?(failures, &match?(%RuntimeError{message: "no boom"}, &1.exception))
    assert Findings.build(CustomEvidence, results) == findings
  end

  test "evidence frames join their finding, and every finding carries its analysis" do
    results = %{"finding" => [["Foo"]], "witness" => [["Foo", "Foo:f/0#1"], ["Bar", "Bar:g/0#2"]]}

    assert {[finding], []} = Build.build(CustomEvidence, results)
    assert finding.analysis == :custom_evidence
    assert [%{label: "witness", mfa: {Foo, :f, 0}}] = finding.related
  end

  defmodule Parity do
    @moduledoc false
    # One module over the shared relations that reports each finding
    # under the name of its kind, and sends the test a message for each
    # evidence row it renders.
    alias Argus.Findings.BuildTest.CustomEvidence

    def name, do: :parity
    def analyses(_options), do: [odd: [], even: []]
    defdelegate output_relations, to: CustomEvidence

    def finding(:finding, ["Odd" <> _ = mod]), do: {:odd, CustomEvidence.finding(:finding, [mod])}
    def finding(:finding, [mod]), do: {:even, CustomEvidence.finding(:finding, [mod])}

    def evidence(:witness, row) do
      send(self(), {:rendered, row})
      CustomEvidence.evidence(:witness, row)
    end
  end

  test "a module that reports under several names builds each finding once, with its frames" do
    results = %{
      "finding" => [["Odd1"], ["Even2"], ["Odd3"]],
      "witness" => [
        ["Odd1", "Foo:f/0#1"],
        ["Even2", "Foo:f/0#2"],
        ["Even2", "boom"],
        ["Odd3", "Foo:f/0#3"],
        ["Nobody", "Foo:f/0#4"]
      ]
    }

    assert {found, [%{relation: :witness, row: ["Even2", "boom"]}]} =
             Build.build(Parity, results)

    assert Enum.sort(Enum.map(found, &{inspect(&1.module), &1.analysis})) ==
             [{"Even2", :even}, {"Odd1", :odd}, {"Odd3", :odd}]

    # Each finding has its frames, as a module with one name gives them.
    {whole, _failures} = Build.build(CustomEvidence, results)
    frames = fn findings -> Enum.sort(Enum.map(findings, &{&1.module, &1.related})) end
    assert frames.(found) == frames.(whole)
    assert Enum.all?(found, &(&1.related != []))

    # And each evidence row was rendered once, whatever its finding's name.
    rendered =
      Stream.repeatedly(fn ->
        receive do
          {:rendered, row} -> row
        after
          0 -> nil
        end
      end)
      |> Enum.take_while(&(&1 != nil))

    assert Enum.sort(rendered) == Enum.sort(results["witness"])
  end

  test "relations the analysis does not declare are ignored" do
    assert {[], []} = Build.build(CustomEvidence, %{"call_reachable" => [["x", "y"]]})
  end
end
