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
    assert finding.analysis == :custom_evidence and finding.concern == :custom_evidence
    assert [%{label: "witness", mfa: {Foo, :f, 0}}] = finding.related
  end

  for {module, mine} <- [{Odd, "odd"}, {Even, "even"}] do
    defmodule Module.concat(__MODULE__, module) do
      @moduledoc false
      # A category over the shared relations: the findings of its kind,
      # and a message to the test for each evidence row it renders.
      alias Argus.Findings.BuildTest.CustomEvidence

      def name, do: unquote(String.to_atom(mine))
      defdelegate output_relations, to: CustomEvidence

      def finding(:finding, [unquote(mine) <> _ = mod]),
        do: CustomEvidence.finding(:finding, [mod])

      def finding(:finding, _another), do: :skip

      def evidence(:witness, row) do
        send(self(), {:rendered, name(), row})
        CustomEvidence.evidence(:witness, row)
      end
    end
  end

  test "analyses that share a relation each build the frames of the findings they report" do
    results = %{
      "finding" => [["odd1"], ["even2"], ["odd3"]],
      "witness" => [
        ["odd1", "Foo:f/0#1"],
        ["even2", "Foo:f/0#2"],
        ["even2", "boom"],
        ["odd3", "Foo:f/0#3"],
        ["nobody", "Foo:f/0#4"]
      ]
    }

    assert {odd, []} = Build.build(__MODULE__.Odd, results)

    assert {even, [%{relation: :witness, row: ["even2", "boom"]}]} =
             Build.build(__MODULE__.Even, results)

    # Each finding has its frames, as the whole relation's builder gives them.
    {whole, _failures} = Build.build(CustomEvidence, results)
    frames = fn findings -> Enum.sort(Enum.map(findings, &{&1.module, &1.related})) end
    assert frames.(odd ++ even) == frames.(whole)
    assert Enum.all?(odd ++ even, &(&1.related != []))

    # And each evidence row of a reported finding was rendered once, by
    # the analysis that reports it; the row that joins no finding by none.
    rendered = fn name ->
      Stream.repeatedly(fn ->
        receive do
          {:rendered, ^name, row} -> row
        after
          0 -> nil
        end
      end)
      |> Enum.take_while(&(&1 != nil))
    end

    assert rendered.(:odd) == [["odd1", "Foo:f/0#1"], ["odd3", "Foo:f/0#3"]]
    assert rendered.(:even) == [["even2", "Foo:f/0#2"], ["even2", "boom"]]
  end

  test "relations the analysis does not declare are ignored" do
    assert {[], []} = Build.build(CustomEvidence, %{"call_reachable" => [["x", "y"]]})
  end
end
