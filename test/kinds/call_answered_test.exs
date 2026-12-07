defmodule Argus.Kinds.CallAnsweredTest do
  @moduledoc """
  Which `{:call, from}` clauses of a `gen_statem` leave their caller
  waiting, and where the finding is placed (issue 18): a clause that
  answers in an action list is not reported whatever follows it; one
  that keeps `from` in a record, in a fun's environment or by handing
  it to a fun is not; each twin that does none of those is; and a
  clause that tests nothing is placed at its own head, not at the
  callback's first clause.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.CallAnswered, as: Fixture

  @kind "reply_defect/statem_unreplied"
  @erlang [:statem_from_record, :statem_record_without_from]

  setup_all do
    %{found: found(nested(Fixture) ++ @erlang, :mailbox)}
  end

  test "a clause that answers any call of a tuple state, before the state's :internal clauses",
       %{found: found} do
    refute_reports(found, Fixture.AnswersWhileDraining)
  end

  test "the same clause returning with no reply is reported, at that clause", %{found: found} do
    finding = assert_reports(found, Fixture.SilentWhileDraining, {:handle_event, 4}, @kind)

    assert finding.at_source == ":draining"
    assert line_of(finding) =~ "def handle_event({:call, _from}, _event, {:draining, _reason}"
  end

  test "a call that falls to a clause testing nothing is placed at that clause", %{found: found} do
    assert [finding] = of_kind(found, Fixture.FallsToCatchAll, {:handle_event, 4}, @kind)

    assert finding.at_source == "handle_event(_type, _event, _state, _data)"
    assert finding.at_label =~ "`handle_event(_type, _event, _state, _data)`"
    assert line_of(finding) =~ "def handle_event(_type, _event, _state, _data) do"
  end

  test "a reply sent by a spawned fun that captures from", %{found: found} do
    refute_reports(found, Fixture.AnswersFromClosure)
    assert_reports(found, Fixture.ClosureWithoutFrom, {:handle_event, 4}, @kind)
  end

  test "from handed to a fun the data holds", %{found: found} do
    refute_reports(found, Fixture.AnswersByFun)
    assert_reports(found, Fixture.FunWithoutFrom, {:handle_event, 4}, @kind)
  end

  test "from kept in a field of an Erlang record", %{found: found} do
    refute_reports(found, :statem_from_record)
  end

  test "an Erlang clause that updates another field, and the catch-all placed by its head",
       %{found: found} do
    found = of_kind(found, :statem_record_without_from, {:handle_event, 4}, @kind)

    assert [":data", "handle_event(_Type, _Event, _State, _Data)"] ==
             found |> Enum.map(& &1.at_source) |> Enum.sort()

    catch_all = Enum.find(found, &(&1.at_source =~ "handle_event("))
    assert line_of(catch_all) =~ "handle_event(_Type, _Event, _State, _Data) ->"
  end

  # The source line a finding is placed at.
  defp line_of(%{file: file, line: line}) do
    file |> File.read!() |> String.split("\n") |> Enum.at(line - 1)
  end
end
