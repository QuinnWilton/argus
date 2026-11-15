defmodule Argus.Kinds.ToolingReachTest do
  @moduledoc """
  A finding in a module under `Mix.` steps down a level, unless the
  product calls into the module, directly or through another module
  under `Mix.`: then it is the product's, at its full severity.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ToolingReach, as: Fixture
  alias Mix.ArgusFixtures.Kinds, as: Tools

  @kind "sink_without_request_path/command"

  setup_all do
    %{found: found(Fixture.modules(), :unsafe_input)}
  end

  test "a module the product reaches through another under Mix. keeps its severity",
       %{found: found} do
    assert %{severity: :error} = assert_reports(found, Tools.Exec, {:run, 1}, @kind)
  end

  test "the same call in a module only tooling reaches steps down", %{found: found} do
    assert %{severity: :warning} = assert_reports(found, Tools.SetupExec, {:run, 1}, @kind)
  end
end
