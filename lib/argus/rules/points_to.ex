defmodule Argus.Rules.PointsTo do
  @moduledoc """
  The points-to stage — which objects (processes, tables and the terms
  holding them) a variable can hold, derived once.

  Points-to (`Argus.Rules.Clientlib.Processes`) is a whole-program fixpoint
  over TermFlow's per-function summaries, and on a large program most of
  what a solve costs, the same rows for every analysis that asks. Like
  stage 0 (`Argus.Rules.Stage0`), this derives them once, and the analyses read the
  result as facts (`Argus.Rules.Staged.PointsTo` declares them for both).

  It runs after stage 0, whose call graph it reads, into the same facts
  directory, and writes only what an analysis reads: the processes, the
  resolved targets, and of what each variable points to, the processes and
  tables (not the terms that hold them, the bulk of it). For an
  incremental consumer it is a cutoff seam of its own: most edits leave
  every process and target where it was.

  Outputs are written as `.facts`, the format the analyses read.

  This is the stage as it runs by default, the full one: every object
  resolved field-sensitively, within the budget the shared program states. A program whose
  full fixpoint outgrows it runs `Argus.Rules.PointsToSelective` instead
  (Argus.Analysis.Extraction.derive_points_to/2): the same program
  (`Argus.Rules.Clientlib.PointsToStage`) in selective mode, which resolves the hub objects a
  field-insensitive pass finds with that pass (`Argus.Rules.Clientlib.HubObjects`)
  and every other one as here; and one that outgrows even that runs
  `Argus.Rules.PointsToFieldInsensitive`, which resolves every object with it.
  All three write the same relations, and points_to_mode, the one fact
  each states of itself, says which one wrote them.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.PointsToStage

  fact points_to_mode("full")
end
