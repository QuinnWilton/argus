defmodule Argus.Clientlib.CallgraphRulesTest.Rules do
  @moduledoc "The call graph rules over the base relations, with `call_edge` an output."
  use Herbrand.Rules

  include Argus.Rules.Base

  relation call_edge(caller: func_id, callee: func_id)
  output call_edge
  include Argus.Rules.Clientlib.CallgraphRules
end

defmodule Argus.Clientlib.CallgraphRulesTest do
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Pipeline

  @moduletag :tmp_dir

  describe "callgraph_rules.dl" do
    @tag :tmp_dir
    test "derives call_edge from remote, BIF, and local calls", %{tmp_dir: tmp_dir} do
      facts_dir = Path.join(tmp_dir, "facts")
      {:ok, _} = Pipeline.run([Enum], facts_dir)

      assert {:ok, results} = Argus.Test.Rules.run(__MODULE__.Rules, facts_dir)
      assert Map.has_key?(results, "call_edge")

      edges = results["call_edge"]
      assert edges != []

      # Enum calls :lists functions (remote calls).
      callee_strs = Enum.map(edges, fn [_caller, callee] -> callee end)
      assert Enum.any?(callee_strs, &String.contains?(&1, ":lists"))

      # Should also contain :erlang BIF calls.
      assert Enum.any?(callee_strs, &String.contains?(&1, ":erlang"))
    end

    @tag :tmp_dir
    test "follows closures lifted by the compiler into call_edge", %{tmp_dir: tmp_dir} do
      facts_dir = Path.join(tmp_dir, "facts")
      {:ok, _} = Pipeline.run([Argus.Test.Fixtures.ClosureModule], facts_dir)

      assert {:ok, results} = Argus.Test.Rules.run(__MODULE__.Rules, facts_dir)
      edges = results["call_edge"]

      # spans_telemetry/1 builds a closure pointing at a lifted body whose
      # function name starts with "-spans_telemetry/1-". The closure_def fact
      # gets derived into a call_edge by the rule we just added.
      parent = "Argus.Test.Fixtures.ClosureModule:spans_telemetry/1"

      assert Enum.any?(edges, fn [caller, callee] ->
               caller == parent and String.contains?(callee, "-spans_telemetry/1-")
             end),
             "expected closure_def-derived edge from #{parent} to its lifted body, " <>
               "got: #{inspect(Enum.filter(edges, fn [c, _] -> c == parent end))}"

      # Same shape for the Enum.map closure.
      maps_parent = "Argus.Test.Fixtures.ClosureModule:maps_through_enum/1"

      assert Enum.any?(edges, fn [caller, callee] ->
               caller == maps_parent and String.contains?(callee, "-maps_through_enum/1-")
             end)
    end
  end
end
