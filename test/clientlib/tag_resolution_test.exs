defmodule Argus.Clientlib.TagResolutionTest.Rules do
  @moduledoc "The tag-resolution relations of the OTP vocabulary, as outputs."

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp

  output tag_resolved_call
  output sync_dependency
  output tag_handler
end

defmodule Argus.Clientlib.TagResolutionTest do
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Pipeline
  alias Argus.Test.Memo

  @moduletag :tmp_dir

  defp solve(tmp_dir, modules, outputs) do
    facts_dir = Path.join(tmp_dir, "facts")

    {:ok, _} =
      Pipeline.run(modules, facts_dir,
        extractors: [
          Argus.Extractors.OTP,
          Argus.Extractors.Arguments,
          Argus.Extractors.CallVerdicts,
          Argus.Extractors.CallbackTag
        ]
      )

    Argus.Test.Stages.derive!(facts_dir)

    # One program outputs every relation the tests read: a relation's
    # rows do not depend on which others are output.
    {:ok, results} = Argus.Test.Rules.run(__MODULE__.Rules, facts_dir)
    Map.take(results, outputs)
  end

  test "a dynamic-target call is attributed to the one module handling its tag",
       %{tmp_dir: tmp_dir} do
    results =
      solve(tmp_dir, [Argus.Test.Fixtures.TagServerA, Argus.Test.Fixtures.TagServerB], [
        "tag_resolved_call",
        "sync_dependency"
      ])

    a = "Argus.Test.Fixtures.TagServerA"
    b = "Argus.Test.Fixtures.TagServerB"

    assert [a <> ":handle_call/3", "call", b] in results["tag_resolved_call"]
    assert [b <> ":handle_call/3", "call", a] in results["tag_resolved_call"]
    assert [a <> ":handle_call/3", b] in results["sync_dependency"]
    assert [b <> ":handle_call/3", a] in results["sync_dependency"]
  end

  test "a tag handled by more than one module attributes nothing", %{tmp_dir: tmp_dir} do
    results =
      solve(
        tmp_dir,
        [
          Argus.Test.Fixtures.TagServerA,
          Argus.Test.Fixtures.TagServerB,
          Argus.Test.Fixtures.TagProxy
        ],
        ["tag_handler", "tag_resolved_call"]
      )

    handlers = for [mod, "call", ":shared_status"] <- results["tag_handler"], do: mod
    assert length(handlers) == 2

    refute Enum.any?(results["tag_resolved_call"], fn [func, _kind, _mod] ->
             func == "Argus.Test.Fixtures.TagProxy:status/1"
           end)
  end

  test "a generic tag names no server even with one handler", %{tmp_dir: tmp_dir} do
    results =
      solve(tmp_dir, [Argus.Test.Fixtures.TagGetServer, Argus.Test.Fixtures.TagGenericClient], [
        "tag_handler",
        "tag_resolved_call"
      ])

    handlers = for [mod, "call", ":get"] <- results["tag_handler"], do: mod
    assert handlers == ["Argus.Test.Fixtures.TagGetServer"]
    assert results["tag_resolved_call"] == []
  end

  test "a tag a handle_info also matches is not evidence", %{tmp_dir: tmp_dir} do
    results =
      solve(
        tmp_dir,
        [
          Argus.Test.Fixtures.TagBumpServer,
          Argus.Test.Fixtures.TagBumpListener,
          Argus.Test.Fixtures.TagBumpClient
        ],
        ["tag_resolved_call"]
      )

    assert results["tag_resolved_call"] == []
  end

  test "among several handlers, the one the caller's module refers to wins",
       %{tmp_dir: tmp_dir} do
    results =
      solve(
        tmp_dir,
        [
          Argus.Test.Fixtures.TagServerA,
          Argus.Test.Fixtures.TagServerB,
          Argus.Test.Fixtures.TagPool
        ],
        ["tag_resolved_call"]
      )

    pool = "Argus.Test.Fixtures.TagPool:handle_call/3"

    assert [pool, "call", "Argus.Test.Fixtures.TagServerA"] in results["tag_resolved_call"]
    refute [pool, "call", "Argus.Test.Fixtures.TagServerB"] in results["tag_resolved_call"]
  end

  test "a cycle edge that exists only by tag attribution says so" do
    {:ok, results} =
      Memo.analyze(
        [Argus.Test.Fixtures.TagServerA, Argus.Test.Fixtures.TagServerB],
        :blocking
      )

    assert [[_, _, _, _, "call", _, _]] = results["call_cycle"]

    assert Enum.all?(results["call_cycle_path"], fn [_, _, _, _, _, how, _site] ->
             how == "tag"
           end)

    assert results["call_cycle_path"] != []
  end
end
