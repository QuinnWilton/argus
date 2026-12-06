defmodule Argus.Kinds.ElementFunAritiesTest do
  @moduledoc """
  `Enum.find/3`, `Enum.sort_by/3` and `Enum.group_by/3` run their fun
  on each element: a function handed there by name is called at the
  call, and the keys `Enum.group_by/3` answers are what its key fun
  returns.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ElementFunArities, as: Fixture

  @inflates "sink_without_request_path/decompression"
  @fed "sink_reachable/atom/fed/controller"

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  test "a function handed by name where the fun sits is called on each element",
       %{found: found} do
    assert_reports(found, Fixture.ByName, {:first_inflated, 1}, @inflates)
    assert_reports(found, Fixture.ByName, {:by_contents, 1}, @inflates)
    assert_reports(found, Fixture.ByName, {:by_content, 1}, @inflates)
  end

  test "one handed as Enum.find/3's default is not, nor is one no table names",
       %{found: found} do
    refute_reports(found, Fixture.NotRunOnElements)
  end

  test "Enum.group_by/3's keys carry what the key fun returns", %{found: found} do
    assert_reports(found, Fixture.Keys, {:of_request, 2}, @fed)
  end

  test "a key fun that answers the program's own words carries none of the request's",
       %{found: found} do
    assert of_kind(found, Fixture.Keys, {:of_program, 2}, @fed) == []
  end
end
