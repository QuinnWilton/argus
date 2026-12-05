defmodule Argus.Kinds.AsksAgainTest do
  @moduledoc """
  A server that registers with a sibling as it starts is reported when
  the sibling's restart loses the registration, and is not when it
  registers again on the news: in code no clause of its handler is
  picked for, where the handler has no clause of its own for the news,
  or in every clause, where the sibling computes the message it tells
  the server with.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.AsksAgain, as: Fixture

  setup_all do
    %{lost: lost(found(nested(Fixture), :coupling))}
  end

  # The servers reported as losing a registration. The finding is at the
  # supervisor; its first frame is the server's registering step.
  defp lost(found) do
    for finding <-
          of_kind(found, Fixture.Sup, {:init, 1}, "sibling_dependency/restart_isolation"),
        %{module: module} <- Enum.take(finding.related, 1),
        uniq: true,
        do: module
  end

  describe "a server that monitors the sibling" do
    test "is reported when its :DOWN clause only forgets the monitor", %{lost: lost} do
      assert Fixture.ForgetsOnDown in lost
    end

    test "is not when what it has no clause for, a :DOWN among it, makes it message itself to register",
         %{lost: lost} do
      refute Fixture.MessagesItselfOnAnything in lost
    end

    test "is not when every message makes it register", %{lost: lost} do
      refute Fixture.CallsOnAnything in lost
    end

    test "is reported when the :DOWN has a clause of its own that does not", %{lost: lost} do
      assert Fixture.DownClauseForgets in lost
    end
  end

  describe "a server the restarted sibling casts" do
    test "is not reported when any cast makes it register", %{lost: lost} do
      refute Fixture.Told.Owner in lost
    end

    test "is reported when the sibling's cast has a clause of its own that does not",
         %{lost: lost} do
      assert Fixture.ToldAndIgnores.Owner in lost
    end
  end

  describe "a server the restarted sibling casts a message it computes" do
    test "is not reported when each of its clauses for a cast registers", %{lost: lost} do
      refute Fixture.ToldSomething.Owner in lost
    end

    test "is reported when one of them does not", %{lost: lost} do
      assert Fixture.ToldSomethingIgnored.Owner in lost
    end

    test "is reported when it drops a cast it has no clause for", %{lost: lost} do
      assert Fixture.ToldSomethingDropped.Owner in lost
    end
  end
end
