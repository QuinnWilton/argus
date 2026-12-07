defmodule Argus.Analyses.StartupInitSiteTest do
  @moduledoc """
  A startup finding about `init/1` is in `init/1`, with or without a
  call site: the rule that finds a wait through a closure init hands on
  has no site to give (`{:nowhere}`), and the finding is still the
  init's, where its label, its ignore entry and its reader look for it.
  """

  use ExUnit.Case, async: true

  alias Argus.Analyses.Startup

  for detail <- [{:conditional}, {:unconditional}] do
    test "a #{inspect(detail)} wait with no call site is reported in init/1" do
      row = fn site ->
        [
          "Elixir.Depot.Worker",
          "init",
          {:peer, "Elixir.Depot.Cache"},
          "call",
          "unknown",
          "",
          site
        ] ++
          [unquote(Macro.escape(detail))]
      end

      finding = Startup.finding(:blocks_on_peer, row.({:nowhere}))
      assert finding.mfa == {Depot.Worker, :init, 1}
      assert finding.module == Depot.Worker

      # A site the rule did find is where the finding is.
      placed = Startup.finding(:blocks_on_peer, row.({:at, "Elixir.Depot.Worker:init/1#3"}))
      assert placed.mfa == {Depot.Worker, :init, 1}
      assert placed.instr.idx == 3
    end
  end
end
