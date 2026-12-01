defmodule Argus.Kinds.SelfMessageTest.Rules do
  @moduledoc "The run-order relations the tests read."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Mailbox
  include Argus.Rules.Clientlib.Runs

  output produced
  output once_clause
  output runs_again
  output hands_on
end

defmodule Argus.Kinds.SelfMessageTest do
  @moduledoc """
  Where a server's messages to itself come from: a helper's timer is
  the callback's, under the clause that called the helper where one is
  named, a timer a helper arms with the message it is handed carries
  the tag its caller spells, and a cast to itself carries the tag it
  spells or any. Where a state machine's clauses are. And
  whether a clause can run again: one that only `init/1`
  feeds runs once, unless another module broadcasts its message.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.SelfMessage, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  describe "a timer a helper arms" do
    test "is the callback's, under any clause, when a catch-all calls the helper",
         %{rows: rows} do
      module = Fixture.RearmsInCatchAll

      assert rows_of(rows, "produced", module) ==
               [
                 [
                   {:from, func(module, :handle_info, 2)},
                   {:any},
                   inspect(module),
                   "info",
                   {:tag, ":tick"}
                 ]
               ]
    end

    test "is the clause's that called the helper, when the clause names its message",
         %{rows: rows} do
      module = Fixture.RearmsInClause

      assert rows_of(rows, "produced", module) ==
               [
                 [
                   {:from, func(module, :handle_info, 2)},
                   {:tag, ":tick"},
                   inspect(module),
                   "info",
                   {:tag, ":tick"}
                 ]
               ]
    end
  end

  describe "a timer a closure arms" do
    test "is the callback's, under the clause that hands the closure on", %{rows: rows} do
      module = Fixture.RearmsInClosure
      produced = rows_of(rows, "produced", module)

      assert [
               {:from, func(module, :handle_info, 2)},
               {:tag, ":sweep"},
               inspect(module),
               "info",
               {:tag, ":expire"}
             ] in produced

      # Whatever else the closure is put down to, it is this callback's `:expire`.
      for row <- produced do
        assert [{:from, _handle_info}, _part, _module, "info", {:tag, ":expire"}] = row
      end
    end
  end

  describe "a timer armed by a helper that is handed the message" do
    # The tags `init/1` may send the server through the helper.
    defp armed_at_start(rows, module) do
      for [{:start}, _part, _module, "info", tag] <- rows_of(rows, "produced", module), do: tag
    end

    test "carries the tag of the tuple its caller spells", %{rows: rows} do
      assert armed_at_start(rows, Fixture.ArmsTaggedTuple) == [{:tag, ":poll"}]
    end

    test "carries any tag where its caller computes the message", %{rows: rows} do
      assert armed_at_start(rows, Fixture.ArmsWhatItComputes) == [{:any}]
    end

    test "carries any tag where the message is past the arguments a call is read at",
         %{rows: rows} do
      assert armed_at_start(rows, Fixture.ArmsFifthArgument) == [{:any}]
    end
  end

  describe "a state machine's event function" do
    test "hands its clauses on to the same function of another module with the whole event",
         %{rows: rows} do
      module = Fixture.HandsEventOn

      assert [[_module, from, to, _site, "internal"]] = rows_of(rows, "hands_on", module)
      assert from == func(module, :handle_event, 4)
      assert to == func(Fixture.HandsEventOn.Events, :handle_event, 4)
    end

    test "keeps them where it hands on the content alone", %{rows: rows} do
      assert rows_of(rows, "hands_on", Fixture.HandsContentOn) == []
    end
  end

  describe "a cast a server makes to itself" do
    test "of a request it was handed is one of any tag", %{rows: rows} do
      module = Fixture.CastsWhatItWasSent

      assert rows_of(rows, "produced", module) ==
               [
                 [
                   {:from, func(module, :handle_info, 2)},
                   {:tag, ":retry"},
                   inspect(module),
                   "cast",
                   {:any}
                 ]
               ]
    end

    test "of a request it spells is one of that tag", %{rows: rows} do
      module = Fixture.CastsFlush

      assert rows_of(rows, "produced", module) ==
               [
                 [
                   {:from, func(module, :handle_info, 2)},
                   {:tag, ":retry"},
                   inspect(module),
                   "cast",
                   {:tag, ":flush"}
                 ]
               ]
    end
  end

  describe "a clause for a message init/1 sends" do
    test "runs once when nothing else sends the message", %{rows: rows} do
      module = Fixture.LoadsOnce
      assert rows_of(rows, "once_clause", module) == [[func(module, :handle_info, 2), ":warm"]]
      assert rows_of(rows, "runs_again", module) == []
    end

    test "runs again when the broadcast is made by a closure the wrapper hands a task",
         %{rows: rows} do
      module = Fixture.LoadsOnTaskBroadcast
      assert rows_of(rows, "once_clause", module) == []

      assert rows_of(rows, "runs_again", module) ==
               [[inspect(module), func(module, :handle_info, 2), ":rebuild"]]
    end

    test "runs again when another module broadcasts it through a wrapper of a wrapper",
         %{rows: rows} do
      module = Fixture.LoadsOnBroadcast
      assert rows_of(rows, "once_clause", module) == []

      assert rows_of(rows, "runs_again", module) ==
               [[inspect(module), func(module, :handle_info, 2), ":reload"]]
    end
  end
end
