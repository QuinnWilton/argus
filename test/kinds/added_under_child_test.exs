defmodule Argus.Kinds.AddedUnderChildTest.Rules do
  @moduledoc "Which modules a supervisor's subtree holds, and under which of its children."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Coupling

  output child_subtree
end

defmodule Argus.Kinds.AddedUnderChildTest do
  @moduledoc """
  A child added to a supervisor with a spec of its own is in the
  subtree of every supervisor above that one, under the branch it was
  added to.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.AddedUnderChild, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  # The modules under `supervisor`, each with the child of it that heads its branch.
  defp subtree(rows, supervisor) do
    Enum.sort(
      for [sup, branch, module] <- Map.fetch!(rows, "child_subtree"),
          sup == inspect(supervisor),
          do: {branch, module}
    )
  end

  test "a child added to a supervisor's child is under that child's branch", %{rows: rows} do
    assert subtree(rows, Fixture.Top) == [
             {inspect(Fixture.Mid), inspect(Fixture.Leaf)},
             {inspect(Fixture.Mid), inspect(Fixture.Mid)}
           ]
  end

  test "a child added to a supervisor nothing starts is under that one alone", %{rows: rows} do
    assert subtree(rows, Fixture.Loose) == [{inspect(Fixture.Stray), inspect(Fixture.Stray)}]
  end
end
