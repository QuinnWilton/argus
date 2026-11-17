defmodule Argus.Kinds.HandedByCallersTest do
  @moduledoc """
  A call a private helper makes with what it is handed is read with the
  term every caller hands it, and with nothing where the callers
  differ, one is out of view, or the helper changes the term on its way
  round a loop. A decode's and a TLS connect's options are what is
  handed here; a server
  started by a helper handed its module is a shape of the scenarios
  (`Argus.Test.Scenarios`, `start: :helper`), and the fixture's two
  servers are held by the relations alone.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.HandedByCallers, as: Fixture

  @sink "sink_without_request_path/deserialization"

  setup_all do
    %{
      decodes: found(nested(Fixture), :unsafe_input),
      connects: found(nested(Fixture), :exposure)
    }
  end

  defp decodes(found, module),
    do: found |> kinds(module) |> Enum.filter(&String.starts_with?(&1, @sink))

  for module <- [:OneCaller, :CallersAgree, :ThroughTwoHelpers, :LoopHandsOn] do
    test "#{module}: the options every caller hands are the call's", %{decodes: found} do
      assert decodes(found, Module.concat(Fixture, unquote(module))) == [@sink <> "_safe"]
    end
  end

  for module <- [:CallersDiffer, :CallerOutOfView, :HandedAsAFun, :LoopChanges] do
    test "#{module}: the options are not known", %{decodes: found} do
      assert decodes(found, Module.concat(Fixture, unquote(module))) == [@sink <> "_dynamic"]
    end
  end

  test "TLS options a helper is handed by its one caller are the connect's", %{connects: found} do
    assert_reports(
      found,
      Fixture.ConnectsThroughHelper,
      {:dial, 3},
      "relies_on_default_verification"
    )
  end

  test "TLS options two callers spell differently are not read", %{connects: found} do
    refute_reports(found, Fixture.ConnectsWithEither)
  end
end
