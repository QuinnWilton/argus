defmodule Argus.Clientlib.SupervisionTest.Rules do
  @moduledoc "The supervision relations of the OTP vocabulary, as outputs."

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp

  output child_subtree
  output starts_before
end

defmodule Argus.Clientlib.SupervisionTest do
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Pipeline

  @moduletag :tmp_dir

  describe "supervision.dl" do
    @tag :tmp_dir
    test "computes child_subtree and starts_before", %{tmp_dir: tmp_dir} do
      facts_dir = Path.join(tmp_dir, "facts")

      modules = [
        Argus.Test.Fixtures.GoodSupervisor,
        Argus.Test.Fixtures.WorkerA,
        Argus.Test.Fixtures.WorkerB
      ]

      {:ok, _} =
        Pipeline.run(modules, facts_dir,
          extractors: [
            Argus.Extractors.OTP,
            Argus.Extractors.Arguments,
            Argus.Extractors.CallVerdicts,
            Argus.Extractors.Supervision
          ]
        )

      # imports.dl reads the staged call graph rather than deriving it.
      Argus.Test.Stages.derive!(facts_dir)

      assert {:ok, results} = Argus.Test.Rules.run(__MODULE__.Rules, facts_dir)

      # GoodSupervisor has WorkerA and WorkerB as children.
      assert Map.has_key?(results, "child_subtree")
      subtree = results["child_subtree"]
      assert subtree != []

      # WorkerA and WorkerB should appear as children of GoodSupervisor.
      assert Enum.any?(subtree, fn [sup, _branch, child] ->
               sup == "Argus.Test.Fixtures.GoodSupervisor" and
                 child == "Argus.Test.Fixtures.WorkerA"
             end)

      assert Enum.any?(subtree, fn [sup, _branch, child] ->
               sup == "Argus.Test.Fixtures.GoodSupervisor" and
                 child == "Argus.Test.Fixtures.WorkerB"
             end)
    end
  end
end
