defmodule Argus.Kinds.LateConfigTest do
  @moduledoc """
  The application environment written after a supervision tree has
  started is reported as state its children may have read already.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.LateConfig, as: Fixture

  @kind "post_start_initialization"

  setup_all do
    %{found: found(nested(Fixture), :startup)}
  end

  test "Application.put_env/3 after the start", %{found: found} do
    assert_reports(found, Fixture.EnvAfterStart, {:start_link, 1}, @kind)
  end

  test "Application.put_all_env/1 after the start", %{found: found} do
    assert_reports(found, Fixture.AllEnvAfterStart, {:start_link, 1}, @kind)
  end

  test "not a write before the start, nor a read after it", %{found: found} do
    refute_reports(found, Fixture.EnvBeforeStart)
    refute_reports(found, Fixture.ReadAfterStart)
  end
end
