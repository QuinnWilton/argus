defmodule Argus.Kinds.DecodeOptionsTest do
  @moduledoc """
  A `binary_to_term/2` is reported by what its options say: a list
  handed in says nothing, and is a kind of its own beside a list that
  spells `:safe` and one that spells no `:safe`.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.DecodeOptions, as: Fixture

  @sink "sink_without_request_path/deserialization"

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  # The decode kinds reported at a module.
  defp decodes(found, module),
    do: found |> kinds(module) |> Enum.filter(&String.starts_with?(&1, @sink))

  test "options handed in are not known", %{found: found} do
    assert decodes(found, Fixture.OptionsHandedIn) == [@sink <> "_dynamic"]
  end

  test "options spelled with :safe", %{found: found} do
    assert decodes(found, Fixture.OptionsSpelledSafe) == [@sink <> "_safe"]
  end

  test "options spelled without it", %{found: found} do
    assert decodes(found, Fixture.OptionsSpelledWithout) == [@sink]
  end

  @compressed "compressed_etf_from_input"

  test "an unsafe decode behind a delegate is reported once", %{found: found} do
    assert kinds(found, Fixture.WithoutBehindADelegate) == [@sink]
  end

  test "a safe decode behind a delegate still allocates what compressed input says",
       %{found: found} do
    assert Enum.sort(kinds(found, Fixture.SafeBehindADelegate)) == [@compressed, @sink <> "_safe"]
    assert_reports(found, Fixture.SafeBehindADelegate, {:decode, 1}, @compressed)
  end

  test "a delegate that takes the bytes second is a delegate, and a helper that does more is none",
       %{found: found} do
    assert_reports(found, Fixture.SafeBehindALabelledDelegate, {:decode, 1}, @compressed)
    assert_reports(found, Fixture.NoDelegate, {:checked, 1}, @compressed)
  end
end
