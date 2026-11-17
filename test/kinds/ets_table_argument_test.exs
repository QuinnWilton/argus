defmodule Argus.Kinds.EtsTableArgumentTest.Rules do
  @moduledoc "The table each function's `:ets` calls work on, as the facts name it."
  use Herbrand.Rules

  include Argus.Rules.Layer2

  relation works_on(func: func_id, table: symbol, operation: symbol)
  output works_on

  rule works_on(f, table, operation),
    do: ets_operation(func: f, table_ref: table, operation: operation)
end

defmodule Argus.Kinds.EtsTableArgumentTest do
  @moduledoc """
  An `:ets` call works on the table its own argument names: the third
  of a fold, and none of a call that takes no table.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.EtsTableArgument, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  test "a lookup and a fold work on the table they name", %{rows: rows} do
    assert [[_func, ":folded", "lookup"]] = rows_of(rows, "works_on", Fixture.LooksUp)
    assert [[_func, ":folded", "foldl"]] = rows_of(rows, "works_on", Fixture.Folds)
  end

  test "a call that takes no table works on none", %{rows: rows} do
    assert rows_of(rows, "works_on", Fixture.RunsMatchSpec) == []
  end
end
