defmodule Argus.Kinds.MessageFedTest do
  @moduledoc """
  What a server evaluates or runs from a message is its users' to
  choose where a client function of the module puts its own argument
  in that message.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.MessageFed, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  test "a script a client's caller hands in is evaluated as a caller's input", %{found: found} do
    assert_reports(found, Fixture.EvaluatesCallers, {:handle_call, 3}, "code_caller_fed")
  end

  test "a script the client spells is not a caller's", %{found: found} do
    refute_reports(found, Fixture.EvaluatesItsOwn, "code_caller_fed")
  end

  test "a program a client's caller hands in is run as a caller's input", %{found: found} do
    assert_reports(
      found,
      Fixture.RunsCallers,
      {:handle_cast, 2},
      "sink_without_request_path/command"
    )
  end

  test "a program the client spells is not reported", %{found: found} do
    refute_reports(found, Fixture.RunsItsOwn)
  end
end
