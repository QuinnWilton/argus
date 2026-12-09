defmodule Argus.Design.RatchetTest do
  use ExUnit.Case, async: true

  alias Argus.Design.Presubmit, as: DesignPresubmit
  alias Argus.Design.Ratchet
  alias Presubmit.Rule

  @rows %{
    "unused_export" => [[{:mfa, "App.A", "dead", 0}]],
    "constant_argument" => [[{:mfa, "App.A", "f", 2}, 1, ":fast", 3]],
    "stateless_server" => [["App.S", "call"]]
  }

  test "a finding is named by what stays when unrelated code moves, and only findings are named" do
    assert Ratchet.lines(@rows) == [
             "constant_argument App.A.f/2 1 :fast",
             "stateless_server App.S",
             "unused_export App.A.dead/0"
           ]

    # A helper its module calls, reached by tests, is an observation.
    reached = Map.put(@rows, "test_only_export", [[{:mfa, "App.A", "seam", 1}, 1]])
    assert Ratchet.lines(reached) == Ratchet.lines(@rows)

    # One more call with the constant is the same finding.
    more = put_in(@rows["constant_argument"], [[{:mfa, "App.A", "f", 2}, 1, ":fast", 9]])
    assert Ratchet.lines(more) == Ratchet.lines(@rows)
  end

  test "a check refuses what the baseline does not list, and says what it lists that is gone" do
    baseline = [
      "constant_argument App.A.f/2 1 :fast",
      "stateless_server App.S",
      "unused_export App.A.gone/1"
    ]

    assert Ratchet.check(@rows, baseline) == %{
             new: ["unused_export App.A.dead/0"],
             fixed: ["unused_export App.A.gone/1"]
           }

    assert Ratchet.check(@rows, Ratchet.lines(@rows)) == %{new: [], fixed: []}
  end

  @tag :tmp_dir
  test "the baseline is written and read back, and a missing one holds nothing", %{tmp_dir: dir} do
    path = Path.join(dir, ".argus/design.baseline")
    assert Ratchet.read(path) == []
    Ratchet.write(path, Ratchet.lines(@rows))
    assert Ratchet.read(path) == Ratchet.lines(@rows)
  end

  @tag :tmp_dir
  test "a baseline line says why its finding is held, and the reason outlives an update", %{
    tmp_dir: dir
  } do
    path = Path.join(dir, "design.baseline")

    Ratchet.write(path, Ratchet.lines(@rows), %{
      "unused_export App.A.dead/0" => "a remote console calls it"
    })

    assert Ratchet.entries(path) == %{
             "constant_argument App.A.f/2 1 :fast" => nil,
             "stateless_server App.S" => nil,
             "unused_export App.A.dead/0" => "a remote console calls it"
           }

    assert Ratchet.check(@rows, Ratchet.read(path)) == %{new: [], fixed: []}

    report =
      Argus.Design.Report.render(%{
        project: %Argus.Design.Project{
          root: dir,
          apps: ["app"],
          ebins: [],
          deps: [],
          kind: :library,
          repo: nil,
          sources: [],
          tests: []
        },
        rows: @rows,
        consumers: [],
        baseline: Ratchet.entries(path)
      })

    assert report =~ "| `unused_export App.A.dead/0` | a remote console calls it |"
    refute report =~ "- `App.A`: `dead/0`"
  end

  test "the presubmit rule skips a change that touches no code" do
    commit = %Presubmit.Commit{
      source: :index,
      before: nil,
      after: nil,
      changes: [%Presubmit.FileChange{status: :modified, path: "README.md"}]
    }

    assert [%Rule{id: :design_ratchet, severity: :error}] = DesignPresubmit.rules([])
    assert {:skip, _why} = DesignPresubmit.check(commit, [])
  end
end
