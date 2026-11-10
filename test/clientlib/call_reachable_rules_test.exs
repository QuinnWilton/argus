defmodule Argus.Clientlib.CallReachableRulesTest do
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Pipeline

  @moduletag :tmp_dir

  defp dl_root, do: Argus.Dl.root()

  describe "call_reachable_rules.dl" do
    @tag :tmp_dir
    test "computes transitive call reachability", %{tmp_dir: tmp_dir} do
      facts_dir = Path.join(tmp_dir, "facts")
      {:ok, _} = Pipeline.run([Enum, :lists], facts_dir)
      # imports.dl reads the staged call graph rather than deriving it.
      :ok = Argus.Analysis.derive_stage0(facts_dir)

      # Use imports.dl which bundles cfg + callgraph + call_reachable.
      rules = """
      .include "#{Path.join(dl_root(), "clientlib/imports.dl")}"
      .output call_reachable
      """

      rules_path = Path.join(tmp_dir, "test_reachable.dl")
      File.write!(rules_path, rules)

      assert {:ok, results} = Argus.FlowLog.run(facts_dir, rules_path)
      assert Map.has_key?(results, "call_reachable")

      reachable = results["call_reachable"]
      assert reachable != []

      # Enum functions should transitively reach :erlang functions
      # (Enum -> :lists -> :erlang).
      assert Enum.any?(reachable, fn [from, to] ->
               String.starts_with?(from, "Enum:") and
                 String.contains?(to, ":erlang")
             end)
    end
  end
end
