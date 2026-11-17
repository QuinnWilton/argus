defmodule Argus.Kinds.ArgumentListTailTest.Rules do
  @moduledoc "The function each start of a process is read as running."
  use Herbrand.Rules

  include Argus.Rules.Layer2

  relation starts(func: func_id, runs: func_id)
  output starts

  rule starts(f, g), do: process_start(func: f, runs: {:runs_function, g})
end

defmodule Argus.Kinds.ArgumentListTailTest do
  @moduledoc """
  A task started with a spelled argument list runs the function of
  that arity; one whose list is consed onto an unknown tail runs a
  function of no known arity, and is not read as running the function
  one longer than the cells in view.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ArgumentListTail, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  test "a spelled list names the function run", %{rows: rows} do
    assert [func(Fixture.SpelledList, :start, 2), func(Fixture.Worker, :run, 2)] in rows["starts"]
  end

  test "a list with an unknown tail names none", %{rows: rows} do
    assert rows_of(rows, "starts", Fixture.UnknownTail) == []
  end
end
