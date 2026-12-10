defmodule Argus.Kinds.PerformanceTest do
  @moduledoc """
  A list a loop appends to and a receive loop that grows the stack are
  reported, each beside the nearest loop that is not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.Performance, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :performance)}
  end

  describe "an append in a loop" do
    test "is reported when a recursion hands it back to itself", %{found: found} do
      assert_reports(found, Fixture.AppendsInRecursion, {:collect, 2}, "append_in_loop")
    end

    test "is reported when a recursion appends to its own answer", %{found: found} do
      assert_reports(found, Fixture.AppendsToItsAnswer, {:reversed, 1}, "append_in_loop")
    end

    test "is reported when a fold's fun answers it", %{found: found} do
      assert_reports(
        found,
        Fixture.AppendsInReduce,
        {:"-squares/1-fun-0-", 2},
        "append_in_loop"
      )
    end

    test "is not when the loop prepends, or appends to what it does not carry",
         %{found: found} do
      refute_reports(found, Fixture.PrependsInRecursion)
      refute_reports(found, Fixture.AppendsOnceInReduce)
    end

    test "is not when the fold runs over a list whose length the code fixes",
         %{found: found} do
      refute_reports(found, Fixture.AppendsOverFields)
      refute_reports(found, Fixture.AppendsOverAttribute)
      refute_reports(found, Fixture.AppendsOverConstant)
    end

    test "is not when its call of itself lands on a clause that does not call again",
         %{found: found} do
      refute_reports(found, Fixture.AppendsToItsBase)
      refute_reports(found, Fixture.AppendsToAShape)
    end
  end

  describe "a list read by position in a loop" do
    test "is reported when a recursion keeps it unchanged", %{found: found} do
      assert_reports(found, Fixture.IndexesInRecursion, {:sum, 3}, "list_indexed_in_loop")
    end

    test "is reported when a fun a library runs captured it", %{found: found} do
      assert "list_indexed_in_loop" in kinds(found, Fixture.IndexesInFold)
    end

    test "is not when the loop walks it, reads each element, or shortens it",
         %{found: found} do
      refute_reports(found, Fixture.WalksWithHead)
      refute_reports(found, Fixture.IndexesItsElement)
      refute_reports(found, Fixture.DropsAsItGoes)
    end
  end

  describe "a receive loop" do
    test "is reported when it calls itself inside a try", %{found: found} do
      assert_reports(found, Fixture.ReceivesInTry, {:loop, 1}, "receive_loop_grows")
    end

    test "is reported when it calls itself on an empty mailbox to compare the answer",
         %{found: found} do
      assert_reports(found, Fixture.PollsAgainBeforeAnswering, {:gather, 2}, "receive_loop_grows")
    end

    test "is not when it calls itself last", %{found: found} do
      refute_reports(found, Fixture.ReceivesInTail)
    end
  end
end
