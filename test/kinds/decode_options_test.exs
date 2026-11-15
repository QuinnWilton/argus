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
end
