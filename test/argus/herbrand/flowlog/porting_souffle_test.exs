defmodule Herbrand.FlowLog.PortingSouffleTest do
  @moduledoc """
  FlowLog held to Soufflé on the porting table's rules
  (`docs/herbrand/porting-from-souffle.md`): the rules as the table
  spells them (`Herbrand.Test.PortingRules`), lowered, answer the rows
  Soufflé 2.5 answered for the fixture's facts
  (`Herbrand.Test.SouffleFixtures`). The reference engine is held to the
  same rows in `Herbrand.PortingSouffleTest`.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Test.Engines
  alias Herbrand.Test.PortingRules
  alias Herbrand.Test.SouffleFixtures, as: Fixtures

  @tag :flowlog
  test "FlowLog answers Soufflé's rows for the rules as the table spells them" do
    program = Herbrand.Link.link!(PortingRules)
    answer = Engines.flowlog_facts(program, Fixtures.porting_facts())

    assert Fixtures.porting_differences(answer) == []
  end
end
