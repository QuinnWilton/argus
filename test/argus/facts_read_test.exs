defmodule Argus.FactsReadTest do
  @moduledoc """
  `Argus.facts/3`: one fact relation of some modules through the query
  graph, in one call. Held to the session a caller would otherwise
  assemble by hand (`Argus.Test.Graph.new_db/2` and
  `Argus.Graph.Relations.rows/3`), relation by relation.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.Test.Graph

  @moduletag :tmp_dir

  @modules [Argus.Test.Fixtures.EtsOwner, Argus.Tsv]

  # Every relation the modules' extraction makes: the schema's first two
  # layers. The other layers are given to a program, not read off code.
  defp fact_relations do
    for %{name: name} <- Argus.Schema.layer_1() ++ Argus.Schema.layer_2(), do: name
  end

  defp beams, do: Map.new(@modules, &{&1, to_string(:code.which(&1))})

  setup_all do
    # The session assembled by hand, once: what the one call is held to.
    %{db: Graph.new_db(beams(), store: :temporary)}
  end

  property "answers each relation as a session assembled by hand reads it", ctx do
    store = Roux.Blob.open!(Path.join(ctx.tmp_dir, "store"))

    check all(relation <- member_of(fact_relations()), max_runs: Argus.Test.Runs.runs(40)) do
      assert {:ok, rows} = Argus.facts(@modules, relation, store: store)
      assert Enum.sort(rows) == Enum.sort(Argus.Graph.Relations.rows(ctx.db, :test, relation))
    end
  end

  test "reads a function as its ID, and takes modules as atoms or paths", ctx do
    store = Roux.Blob.open!(Path.join(ctx.tmp_dir, "store"))
    assert {:ok, by_name} = Argus.facts([Argus.Tsv], :function_def, store: store)
    assert "Argus.Tsv:decode/1" in for([func | _rest] <- by_name, do: func)

    assert {:ok, by_path} =
             Argus.facts([to_string(:code.which(Argus.Tsv))], :function_def, store: store)

    assert Enum.sort(by_path) == Enum.sort(by_name)
  end

  test "answers a module that is not there as an error", ctx do
    store = Roux.Blob.open!(Path.join(ctx.tmp_dir, "store"))

    assert Argus.facts([No.Such.Module], :function_def, store: store) ==
             {:error, {:not_found, No.Such.Module}}
  end

  test "refuses a name that is no fact relation, and says what a stage's relation is" do
    assert_raise ArgumentError, ~r/`function_deff` is no fact relation/, fn ->
      Argus.facts([Argus.Tsv], :function_deff)
    end

    assert_raise ArgumentError, ~r/`call_edge` is a relation a stage derives/, fn ->
      Argus.facts([Argus.Tsv], :call_edge)
    end
  end
end
