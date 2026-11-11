defmodule Herbrand.FlowLog.ValuesSouffleTest do
  @moduledoc """
  FlowLog held to Soufflé on union values and lists: the rules of
  `Herbrand.Test.SpikeRules`, lowered (`Herbrand.Pass.Constructors`),
  answer the rows Soufflé 2.5 answered on each of the fixture's inputs
  (`Herbrand.Test.SouffleFixtures`). The reference engine is held to the
  same rows in `Herbrand.ValuesSouffleTest`.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Test.Engines
  alias Herbrand.Test.SouffleFixtures, as: Fixtures
  alias Herbrand.Test.SpikeRules, as: Rules

  setup_all do
    dir = Path.join(System.tmp_dir!(), "herbrand-spike-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)
    Fixtures.extract_spike!(dir)

    %{fixture: dir, program: Herbrand.Link.link!(Rules)}
  end

  for n <- Fixtures.spike_inputs() do
    @tag :flowlog
    test "FlowLog answers Soufflé's rows for the lowered rules, on input #{n}",
         %{fixture: dir, program: program} do
      n = unquote(n)
      answer = Engines.flowlog_facts(program, Path.join(dir, "in#{n}"))
      assert Fixtures.spike_differences(dir, n, answer) == []
    end
  end
end
