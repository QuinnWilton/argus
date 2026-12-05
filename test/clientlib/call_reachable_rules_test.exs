defmodule Argus.Clientlib.CallReachableRulesTest.Rules do
  @moduledoc "The transitive call reachability the imports bundle."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  output call_reachable
end

defmodule Argus.Clientlib.CallReachableRulesTest do
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Pipeline

  @moduletag :tmp_dir

  describe "call_reachable_rules.dl" do
    @tag :tmp_dir
    test "computes transitive call reachability", %{tmp_dir: tmp_dir} do
      facts_dir = Path.join(tmp_dir, "facts")
      {:ok, _} = Pipeline.run([Enum, :lists], facts_dir)
      # imports.dl reads the staged call graph rather than deriving it.
      :ok = Argus.FactsDir.derive_stage0(facts_dir)

      # Use imports.dl which bundles cfg + callgraph + call_reachable.
      assert {:ok, results} = Argus.Test.Rules.run(__MODULE__.Rules, facts_dir)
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
