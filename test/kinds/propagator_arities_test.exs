defmodule Argus.Kinds.PropagatorAritiesTest do
  @moduledoc """
  The result of a padded zip, a stream copied into a collectable, a
  keyword list made, merged or updated and a struct copied carries the
  data of the arguments it is made of, and of no other: a request's
  parameter is followed through each to the atom made of it. A slice
  of a bounded binary is bounded.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.PropagatorArities, as: Fixture

  @fed "sink_reachable/atom/fed/controller"

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  for name <- [
        :zip_first,
        :zip_second,
        :zip_padding,
        :stream_into,
        :stream_into_mapped,
        :keyword_new,
        :put_new_into,
        :put_new_value,
        :merge_left,
        :merge_right,
        :update_in,
        :update_default,
        :struct_of,
        :struct_of!
      ] do
    test "#{name}'s atom is made of the request's data", %{found: found} do
      assert_reports(found, Fixture.Carried, {unquote(name), 2}, @fed)
    end
  end

  test "a key and a collectable carry nothing of the request's", %{found: found} do
    for name <- [:stream_into, :put_new_key, :update_key] do
      assert of_kind(found, Fixture.NotCarried, {name, 2}, @fed) == []
    end
  end

  test "a slice of an open binary is open, and of a bounded one bounded", %{found: found} do
    assert_reports(found, Fixture.SliceOfOpen, {:atom, 1}, "sink_without_request_path/atom")
    refute_reports(found, Fixture.SliceOfBounded)
  end
end
