defmodule Argus.FactsDirTest do
  use ExUnit.Case, async: true

  alias Argus.FactsDir
  alias Argus.Test.Files

  @moduletag :tmp_dir

  @tag :flowlog
  test "an extraction is staged: stage 0 is in the directory it returns" do
    assert {:ok, facts_dir} = FactsDir.extract([:lists], [:startup])

    try do
      assert "call_edge" in FactsDir.stage0_relations()

      for relation <- FactsDir.stage0_relations() do
        assert File.exists?(Path.join(facts_dir, "#{relation}.facts"))
      end
    after
      Files.rm_rf!(Path.dirname(facts_dir))
    end
  end

  describe "through a store" do
    @describetag :flowlog

    @describetag :cache

    test "the directory is read-only links into the store", %{tmp_dir: store} do
      modules = [Argus.Test.Fixtures.EtsBounded, Argus.Test.Fixtures.MissingRow, :gen_server]
      assert {:ok, dir} = FactsDir.extract(modules, [:startup, :races], store: store)

      try do
        linked = Path.join(dir, "call_arg.facts")
        assert File.stat!(linked).links > 1
        assert File.stat!(linked).access == :read
      after
        Files.rm_rf!(Path.dirname(dir))
      end
    end
  end

  describe "the points-to stage" do
    @tag :flowlog
    test "is derived when an analysis reads it, and only then" do
      assert {:ok, reads} = FactsDir.extract([:lists], [:startup])
      assert {:ok, reads_not} = FactsDir.extract([:lists], [:state_machine])

      assert {:ok, deferred} =
               FactsDir.extract([:lists], [:startup], points_to: :deferred)

      try do
        staged = &File.exists?(Path.join(&1, "#{&2}.facts"))

        for relation <- FactsDir.points_to_relations() do
          assert staged.(reads, relation)
          refute staged.(reads_not, relation)
          refute staged.(deferred, relation)
        end
      after
        for dir <- [reads, reads_not, deferred], do: Files.rm_rf!(Path.dirname(dir))
      end
    end

    @tag :flowlog
    test "is read by the analyses that ask about processes" do
      assert FactsDir.reads_points_to?(:startup)
      assert FactsDir.reads_points_to?(:races)
      # The task a transaction waits on, by its handle.
      assert FactsDir.reads_points_to?(:effects)
      refute FactsDir.reads_points_to?(:state_machine)
      refute FactsDir.reads_points_to?(:structure)
    end

    # An option nobody reads is refused where it is given, as the calls
    # over the graph refuse one: a misspelt timeout is no timeout.
    test "run_rules/3 and input_relations/2 refuse an option they do not take", %{tmp_dir: dir} do
      error =
        assert_raise ArgumentError, fn -> FactsDir.run_rules(dir, :startup, timout: 600_000) end

      assert error.message =~ "Argus.FactsDir.run_rules/3 takes no option `:timout`"
      assert error.message =~ "`:timeout`"

      assert_raise ArgumentError, ~r/input_relations\/2 takes no option `:stor`/, fn ->
        FactsDir.input_relations(:startup, stor: dir)
      end
    end

    test "extract/3 refuses a name that is no analysis's, as a run does" do
      assert FactsDir.extract([:lists], [:startup, :nonsense]) ==
               {:error, {:unknown_analysis, :nonsense}}

      assert Argus.run_analyses([:lists], analyses: [:nonsense]) ==
               {:error, {:unknown_analysis, :nonsense}}
    end

    test "stage0: :provided trusts the caller for it too", %{tmp_dir: dir} do
      assert :ok = FactsDir.ensure_points_to(dir, [:startup], stage0: :provided)
      assert File.ls!(dir) == []
    end

    @tag :flowlog
    test "is not derived for analyses that do not read it", %{tmp_dir: dir} do
      assert :ok = FactsDir.ensure_points_to(dir, [:state_machine, :structure], [])
      assert File.ls!(dir) == []
    end

    test "a staged directory is left as it is", %{tmp_dir: dir} do
      for relation <- FactsDir.points_to_relations() do
        File.write!(Path.join(dir, "#{relation}.facts"), "")
      end

      assert :ok = FactsDir.ensure_points_to(dir, [:startup], [])
      assert length(File.ls!(dir)) == length(FactsDir.points_to_relations())
    end

    test "the program ships in the rules' tree" do
      assert File.exists?(FactsDir.points_to_rules_path())
    end
  end

  describe "ensure_stage0/2" do
    test "stage0: :provided trusts the caller, even with nothing there", %{tmp_dir: dir} do
      assert :ok = FactsDir.ensure_stage0(dir, stage0: :provided)
      assert File.ls!(dir) == []
    end

    test "a staged directory is left as it is", %{tmp_dir: dir} do
      relations = FactsDir.stage0_relations()

      for relation <- relations do
        File.write!(Path.join(dir, "#{relation}.facts"), "")
      end

      assert :ok = FactsDir.ensure_stage0(dir, [])
      assert length(File.ls!(dir)) == length(relations)
    end
  end

  test "the stage-0 program ships in the rules' tree" do
    assert File.exists?(FactsDir.stage0_rules_path())
    assert FactsDir.stage0_rules_path() == FactsDir.stage0_rules_path()
  end
end
