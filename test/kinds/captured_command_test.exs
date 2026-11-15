defmodule Argus.Kinds.CapturedCommandTest do
  @moduledoc """
  A private function handed out as `&run/1` is where a caller's input
  enters, and the same function called only with a literal is not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.CapturedCommand, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  test "the captured function runs a caller's program", %{found: found} do
    assert_reports(found, Fixture.Captured, {:run, 1}, "sink_without_request_path/command")
  end

  test "the function called with a literal does not", %{found: found} do
    refute_reports(found, Fixture.CalledWithLiteral)
  end
end
