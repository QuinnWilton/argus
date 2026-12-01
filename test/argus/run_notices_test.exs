defmodule Argus.RunNoticesTest do
  @moduledoc """
  What a library caller learns of a stage that did not run in full: the
  result's `notices`, with no log to read.

  The points-to stage runs selective over a copy of argus's rules whose
  full program is held to a limit of no rows, so that its engine always
  refuses it (`:dl_root`, which is VM-wide, so the runs are in this
  module's peer).
  """

  use ExUnit.Case, async: true
  use Argus.Test.Peer

  alias Argus.Analysis.Extraction
  alias Argus.Test.Fixtures.PidFlow
  alias Argus.Test.Peer

  @moduletag :flowlog
  @moduletag timeout: 300_000

  @modules [PidFlow.Hub, PidFlow.Listener]
  # The full program's file alone is held to a limit of no rows, which
  # any row it finds outgrows; the selective one's keeps its own, and
  # runs as it would.
  @full_program "points_to.dl"
  @limit ".limitsize var_points_to(n=100000)"
  @no_rows ".limitsize var_points_to(n=0)"

  test "a stage that ran selective is in the result of the analyses that read it" do
    names = [:mailbox, :failure, :startup, :structure]
    reader = Enum.find(names, &Extraction.reads_points_to?/1)
    other = Enum.find(names, &(not Extraction.reads_points_to?(&1)))
    assert reader != nil and other != nil

    peer = Peer.start!(store: :own)
    modules = @modules
    {full_program, limit, no_rows} = {@full_program, @limit, @no_rows}

    {read, unread, both} =
      Peer.run(peer, fn ->
        root = Path.join(System.tmp_dir!(), "argus_dl_#{System.unique_integer([:positive])}")
        File.cp_r!(Argus.RuleTree.path(""), root)
        full = Path.join(root, full_program)
        text = File.read!(full)
        # The limit as the program states it: an edit that finds none edits nothing.
        [_before, _after] = String.split(text, limit)
        File.write!(full, String.replace(text, limit, no_rows))
        Application.put_env(:argus_beam, :dl_root, root)

        try do
          ExUnit.CaptureLog.capture_log(fn ->
            send(self(), {
              :found,
              Argus.run_analyses(modules, analyses: [reader]),
              Argus.run_analyses(modules, analyses: [other]),
              Argus.run_analyses(modules, analyses: [reader, other])
            })
          end)

          receive do
            {:found, read, unread, both} -> {read, unread, both}
          end
        after
          Application.delete_env(:argus_beam, :dl_root)
          File.rm_rf!(root)
        end
      end)

    assert {:ok, %Argus.Findings{degraded: [], notices: [{:points_to_selective, hubs}]}} = read
    assert is_list(hubs)

    # An analysis that reads no points-to is told nothing of it, though
    # the store holds the stage the run before solved.
    assert {:ok, %Argus.Findings{degraded: [], notices: []}} = unread
    assert {:ok, %Argus.Findings{notices: [{:points_to_selective, ^hubs}]}} = both
  end
end
