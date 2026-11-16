defmodule Argus.Kinds.HandsOffOrAnswersTest do
  @moduledoc """
  A server five modules wait on is no bottleneck where it hands every
  request to a process of its own and defers the reply. It is reported
  where some return of `handle_call/3` may answer there.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.HandsOffOrAnswers, as: Fixture

  @kind "sync_call_fan_in"

  setup_all do
    %{found: found(nested(Fixture), :blocking)}
  end

  test "a server that defers every reply is not reported", %{found: found} do
    refute_reports(found, Fixture.DefersAll)
  end

  test "one clause tail-calling another module's function may answer there", %{found: found} do
    assert_reports(found, Fixture.TailCallsModule, {:handle_call, 3}, @kind)
  end

  test "one clause tail-calling a function of a module it is handed may", %{found: found} do
    assert_reports(found, Fixture.TailCallsHandedModule, {:handle_call, 3}, @kind)
  end

  @tag skip: "no fact says a return is a fun's answer: a call_fun is never a tail call"
  test "one clause returning what a function it is handed answers may", %{found: found} do
    assert_reports(found, Fixture.TailCallsHandedFun, {:handle_call, 3}, @kind)
  end

  @tag skip:
         "no fact says a return's shape is not known: only a literal tuple or a tail call is seen"
  test "one clause returning a term read from the state may", %{found: found} do
    assert_reports(found, Fixture.TailReadsField, {:handle_call, 3}, @kind)
  end
end
