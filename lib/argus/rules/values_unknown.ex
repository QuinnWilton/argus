defmodule Argus.Rules.ValuesUnknown do
  @moduledoc """
  The values stage, unknown: what the stage runs when the full one
  (`Argus.Rules.Values`) outgrows its budget. The same program, knowing no literal:
  every parameter a call reaches is unknown, and no value is published,
  so no consumer takes a truncated set for a complete one. It writes the
  same relations, each without a row.
  """

  use Herbrand.Rules

  include Argus.Rules.Values

  fact values_program("unknown")
end
