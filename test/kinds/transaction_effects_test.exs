defmodule Argus.Kinds.TransactionEffectsTest do
  @moduledoc """
  An effect a rollback cannot undo is reported where a transaction's body
  reaches it, by its category, and not where the same call is made after
  the commit or only reads.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.TransactionEffects, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :effects)}
  end

  for {inside, after_commit, reads, category} <- [
        {LocksInside, LocksAfter, ReadsNodeInside, "node"},
        {CachesInside, CachesAfter, ReadsTableInside, "ets"},
        {WritesFileInside, WritesFileAfter, nil, "io"},
        {RunsProgramInside, RunsProgramAfter, nil, "port"}
      ] do
    test "a #{category} effect inside a transaction, and not after it", %{found: found} do
      inside = Module.concat(Fixture, unquote(inside))
      kind = "effect_in_context/" <> unquote(category)

      finding = assert_reports(found, inside, {:save, 1}, kind)
      assert_frame_in(finding, Fixture.Health)
      assert kinds(found, inside) == [kind]

      refute_reports(found, Module.concat(Fixture, unquote(after_commit)))

      if unquote(reads) do
        refute_reports(found, Module.concat(Fixture, unquote(reads)))
      end
    end
  end
end
