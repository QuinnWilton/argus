defmodule Argus.Kinds.MapKeyPartsTest.Rules do
  @moduledoc "The fields each function's updates of a term write over."
  use Herbrand.Rules

  include Argus.Rules.Base
  include Argus.Rules.Layer2

  relation overwrites(func: func_id, field: symbol)
  output overwrites

  rule overwrites(f, field) do
    term_update_overwrites({:alloc, site}, field)
    instruction(id: site, func: f)
  end
end

defmodule Argus.Kinds.MapKeyPartsTest do
  @moduledoc """
  A put under a key whose every part is spelled writes over the map's
  entry; a put under a key with an unknown part writes over nothing,
  since two such keys spell alike and need not be equal.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.MapKeyParts, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  test "a spelled key is a field the put writes over", %{rows: rows} do
    assert [[_put, "{:worker, :first}"]] = rows_of(rows, "overwrites", Fixture.SpelledKey)
  end

  test "a key with an unknown part is no field", %{rows: rows} do
    assert rows_of(rows, "overwrites", Fixture.PartlyKnownKey) == []
  end
end
