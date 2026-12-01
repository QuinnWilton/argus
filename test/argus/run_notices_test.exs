defmodule Argus.RunNoticesTest do
  @moduledoc """
  What a library caller learns of a stage that did not run in full: the
  result's `notices`, with no log to read.

  The points-to stage runs selective over a copy of argus's rules whose
  full program always says it outgrew its budget (`:dl_root`, which is
  VM-wide, so the runs are in this module's peer).
  """

  use ExUnit.Case, async: true
  use Argus.Test.Peer

  alias Argus.Analysis.Extraction
  alias Argus.Test.Fixtures.PidFlow
  alias Argus.Test.Peer

  @moduletag :flowlog
  @moduletag timeout: 300_000

  @modules [PidFlow.Hub, PidFlow.Listener]
  @stage_programs ~w(points_to.dl points_to_selective.dl points_to_field_insensitive.dl)

  # The full stage says it outgrew its budget, whatever it found; the
  # selective one, which holds the same rule, runs as it would.
  @full_overflows """

  points_to_overflow("var_points_to", 1, 0) :- stage_mode("full"), !stage_mode("selective").
  """

  test "a stage that ran selective is in the result of the analyses that read it" do
    names = [:mailbox, :failure, :startup, :structure]
    reader = Enum.find(names, &Extraction.reads_points_to?/1)
    other = Enum.find(names, &(not Extraction.reads_points_to?(&1)))
    assert reader != nil and other != nil

    peer = Peer.start!(store: :own)
    modules = @modules
    programs = @stage_programs
    appended = @full_overflows

    {read, unread, both} =
      Peer.run(peer, fn ->
        root = Path.join(System.tmp_dir!(), "argus_dl_#{System.unique_integer([:positive])}")
        File.cp_r!(Argus.RuleTree.path(""), root)
        for file <- programs, do: File.write!(Path.join(root, file), appended, [:append])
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
