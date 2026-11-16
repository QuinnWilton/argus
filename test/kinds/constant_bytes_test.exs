defmodule Argus.Kinds.ConstantBytesTest do
  @moduledoc """
  A decoder handed only the program's own literal is not reported,
  unless what it decodes is what a function it cannot see made of it.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ConstantBytes, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  test "the literal decoded is constant input", %{found: found} do
    refute_reports(found, Fixture.Literal)
  end

  test "the answer of a configured function called on it is not", %{found: found} do
    assert_reports(
      found,
      Fixture.ThroughConfiguredFun,
      {:decode, 1},
      "sink_without_request_path/deserialization"
    )
  end
end
