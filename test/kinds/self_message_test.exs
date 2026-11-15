defmodule Argus.Kinds.SelfMessageTest.Rules do
  @moduledoc "The run-order relations the tests read."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Mailbox
  include Argus.Rules.Clientlib.Runs

  output produced
  output once_clause
  output runs_again
end

defmodule Argus.Kinds.SelfMessageTest do
  @moduledoc """
  Where a server's messages to itself come from: a helper's timer is
  the callback's, under the clause that called the helper where one is
  named, and a cast to itself carries the tag it spells or any. And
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
               [[{:from, func(module, :handle_info, 2)}, "*", inspect(module), "info", ":tick"]]
    end

    test "is the clause's that called the helper, when the clause names its message",
         %{rows: rows} do
      module = Fixture.RearmsInClause

      assert rows_of(rows, "produced", module) ==
               [
                 [
                   {:from, func(module, :handle_info, 2)},
                   ":tick",
                   inspect(module),
                   "info",
                   ":tick"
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
               ":sweep",
               inspect(module),
               "info",
               ":expire"
             ] in produced

      # Whatever else the closure is put down to, it is this callback's `:expire`.
      for row <- produced do
        assert [{:from, _handle_info}, _part, _module, "info", ":expire"] = row
      end
    end
  end

  describe "a cast a server makes to itself" do
    test "of a request it was handed is one of any tag", %{rows: rows} do
      module = Fixture.CastsWhatItWasSent

      assert rows_of(rows, "produced", module) ==
               [[{:from, func(module, :handle_info, 2)}, ":retry", inspect(module), "cast", "*"]]
    end

    test "of a request it spells is one of that tag", %{rows: rows} do
      module = Fixture.CastsFlush

      assert rows_of(rows, "produced", module) ==
               [
                 [
                   {:from, func(module, :handle_info, 2)},
                   ":retry",
                   inspect(module),
                   "cast",
                   ":flush"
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
