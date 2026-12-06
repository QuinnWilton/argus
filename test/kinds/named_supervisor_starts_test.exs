defmodule Argus.Kinds.NamedSupervisorStartsTest do
  @moduledoc """
  A lookup that found nothing followed by `:supervisor.start_child/2`,
  or by a `DynamicSupervisor.start_link/1,3` that claims the name
  looked up, races with the same steps in another process.
  `Supervisor.start_link/2` claims a name where its first argument is a
  list of children, and none where it is a callback module.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.NamedSupervisorStarts, as: Fixture

  @race "registry_race/start"

  setup_all do
    %{found: found(nested(Fixture), :races)}
  end

  test "a registry lookup, then :supervisor.start_child/2", %{found: found} do
    assert_reports(found, Fixture.LooksUpThenAddsChild, {:get_or_start, 1}, @race)
  end

  test "the start with no lookup before it", %{found: found} do
    refute_reports(found, Fixture.AddsChild)
  end

  test "a lookup of the name DynamicSupervisor.start_link/3 claims", %{found: found} do
    assert_reports(found, Fixture.PoolByModule, {:ensure, 0}, @race)
  end

  test "a lookup of the name DynamicSupervisor.start_link/1 claims", %{found: found} do
    assert_reports(found, Fixture.PoolByOptions, {:ensure, 0}, @race)
  end

  test "a lookup of another name than the start claims", %{found: found} do
    refute_reports(found, Fixture.PoolUnderAnotherName)
  end

  test "Supervisor.start_link/2 with children first claims the name in its options",
       %{found: found} do
    assert_reports(found, Fixture.ChildrenUnderName, {:ensure, 1}, @race)
  end

  test "with a callback module first its second argument is no options", %{found: found} do
    refute_reports(found, Fixture.ModuleWithNamedArgument)
  end
end
