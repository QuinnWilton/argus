defmodule Argus.Kinds.HandedByCallersTest do
  @moduledoc """
  A call a private helper makes with what it is handed is read with the
  term every caller hands it, and with nothing where the callers
  differ, one is out of view, or the helper changes the term on its way
  round a loop.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.HandedByCallers, as: Fixture

  @sink "sink_without_request_path/deserialization"

  setup_all do
    %{
      decodes: found(nested(Fixture), :unsafe_input),
      messages: found(nested(Fixture), :mailbox)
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

  test "a server started by a helper handed its module is that module's", %{messages: found} do
    assert_reports(found, Fixture.StartsThroughHelper, {:init, 1}, "unhandled_info/sent/crash")
  end

  test "a helper that starts whatever it is handed starts no server that can be read",
       %{messages: found} do
    refute_reports(found, Fixture.HelperStartsAny, "unhandled_info")
  end
end
