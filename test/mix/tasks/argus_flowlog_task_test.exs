defmodule Mix.Tasks.Argus.FlowlogTaskTest do
  @moduledoc """
  `mix argus.flowlog` in a project: the commands that manage argus's
  engines read the machine's cache, and neither compile the project nor
  run the `:argus` compiler's analyses on it. In a peer
  (`Argus.Test.Peer`): `ARGUS_FLOWLOG_DIR` is VM-wide.
  """
  use ExUnit.Case, async: true
  @moduletag :project
  use Argus.Test.Peer

  alias Argus.Test.{Fixture, Peer}
  alias Mix.Tasks.Argus.Flowlog

  @moduletag :tmp_dir

  test "status and clean leave the project uncompiled and unanalyzed", %{tmp_dir: tmp} do
    copy = Fixture.checkout!(Path.join(tmp, "project"), [], :depot_flowlog_task)
    root = Path.join(tmp, "cache")
    failure = Path.join([root, "prebuilt", String.duplicate("a", 64) <> ".failed"])

    output =
      Fixture.in_peer(Peer.start!(), copy, :depot_flowlog_task, fn _log ->
        System.put_env("ARGUS_FLOWLOG_DIR", root)
        File.mkdir_p!(Path.dirname(failure))
        File.write!(failure, "another release's")

        output =
          ExUnit.CaptureIO.capture_io(fn ->
            Mix.Task.run("argus.flowlog", ["status"])
            Mix.Task.rerun("argus.flowlog", ["clean"])
          end)

        refute File.exists?(Mix.Project.compile_path())
        refute File.exists?(Argus.Driver.manifest_file())
        output
      end)

    assert output =~ "cache:     #{root}"
    assert output =~ ~r/^prebuilt:  /m
    assert output =~ "removed 1 unused toolchain(s) and bundle(s)"
    refute File.exists?(failure)
  end

  describe "the directory `facts` writes into" do
    test "is one the command may replace: absent, empty or a previous run's", %{tmp_dir: tmp} do
      assert Flowlog.replaceable!(Path.join(tmp, "absent")) == :ok

      empty = Path.join(tmp, "empty")
      File.mkdir_p!(empty)
      assert Flowlog.replaceable!(empty) == :ok

      earlier = Path.join(tmp, "earlier")
      File.mkdir_p!(earlier)
      File.write!(Path.join(earlier, "remote_call.facts"), "")
      assert Flowlog.replaceable!(earlier) == :ok
    end

    test "is refused where it holds anything else, and nothing is removed", %{tmp_dir: tmp} do
      notes = Path.join(tmp, "notes")
      File.mkdir_p!(notes)
      File.write!(Path.join(notes, "plan.md"), "kept")
      File.write!(Path.join(notes, "remote_call.facts"), "")

      assert_raise Mix.Error, ~r/holds files that are not facts \(plan\.md\)/, fn ->
        Flowlog.replaceable!(notes)
      end

      assert File.read!(Path.join(notes, "plan.md")) == "kept"
    end
  end

  describe "a PROGRAM argument" do
    test "names a file, or a program argus ships by its path in the rules' tree",
         %{tmp_dir: tmp} do
      own = Path.join(tmp, "own.dl")
      File.write!(own, "")

      assert Flowlog.program_path(own) == own

      assert Flowlog.program_path("analyses/blocking.dl") ==
               Argus.RuleTree.path("analyses/blocking.dl")

      assert Flowlog.program_path("stage0.dl") == Argus.RuleTree.path("stage0.dl")

      # A path that names neither is left for the solve to report.
      assert Flowlog.program_path("analyses/nowhere.dl") ==
               Path.expand("analyses/nowhere.dl")
    end
  end
end
