defmodule Argus.Rules.PointsToFieldInsensitive do
  @moduledoc """
  The points-to stage, field-insensitive: what Argus.Analysis.Extraction
  runs when even the selective stage (`Argus.Rules.PointsToSelective`) outgrows
  its budget. The same program, held to the same budget, with every
  object resolved by the field-insensitive pass (`Argus.Rules.Clientlib.HubObjects`),
  hub or not. The selective stage outgrows its budget where the
  program's terms merge into each other, each holding every other's
  fields through the helpers they are handed to, whatever objects they
  hold; the field-insensitive pass follows the objects alone, a row per
  variable an object reaches, so its rows grow with the variables and
  the objects, never with the terms. It writes the same relations,
  points_to_mode saying "field_insensitive", and every object as a hub
  (hub_object.csv).
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.PointsToStage

  fact points_to_mode("field_insensitive")
end
