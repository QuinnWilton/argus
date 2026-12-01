defmodule Argus.Rules.PointsToSelective do
  @moduledoc """
  The points-to stage, selective: what Argus.Analysis.Extraction runs
  when the full stage (`Argus.Rules.PointsTo`) outgrows its budget. The same
  program, held to the same budget, with the hub objects (those a
  field-insensitive pass finds held by a large share of the program's
  variables) resolved by that pass (`Argus.Rules.Clientlib.HubObjects`) and every
  other object field-sensitively. It writes the same relations,
  points_to_mode saying "selective", and which objects it resolved so
  (hub_object.csv), for the caller to report.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.PointsToStage

  fact points_to_mode("selective")
end
