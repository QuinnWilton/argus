defmodule Argus.Kinds.DigestEncodingOptionsTest do
  @moduledoc """
  A MAC that goes through `:base64.encode/2` or `:base64.decode/2`
  before a constant-time compare gates the decode behind the compare; a
  hash encoded so does not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.DigestEncodingOptions, as: Fixture

  @gated "secret_gated_decode/deserialization"

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  test "a compare of the MAC encoded with options gates the decode", %{found: found} do
    assert_reports(found, Fixture.Gated, {:encoded, 3}, @gated)
    assert_reports(found, Fixture.Gated, {:decoded, 3}, @gated)
  end

  test "a compare of a hash encoded with options does not", %{found: found} do
    refute_reports(found, Fixture.Checksum, "secret_gated_decode")

    assert_reports(
      found,
      Fixture.Checksum,
      {:encoded, 2},
      "sink_without_request_path/deserialization"
    )
  end
end
