defmodule Argus.PropagatorTableTest do
  @moduledoc """
  The host's views of the calls whose result is made of their
  arguments (`Argus.PropagatorTable`) are the facts of
  `Argus.Rules.Clientlib.PropagatorTables`, and the narrower tables
  stand to `propagator_api` as their docs say.
  """

  use ExUnit.Case, async: true

  alias Argus.Extractors.ParamFlow.Propagators
  alias Argus.PropagatorTable
  alias Argus.Tables

  @tables Tables.rows(Argus.Rules.Clientlib.PropagatorTables)

  defp calls(relation), do: @tables[relation] |> Enum.map(&Tables.call/1) |> Enum.uniq()
  defp carried({mod, fun, arity}), do: Propagators.positions(inspect(mod), to_string(fun), arity)
  defp fresh(calls), do: calls |> Enum.reject(&carried/1) |> Enum.sort()

  test "every propagator fact is answered, for one function or a module's every one" do
    for [mod, name, arities, from] <- @tables["propagator_api"] do
      arity =
        case arities do
          {:any_arity} -> from + 1
          {:arity, arity} -> arity
        end

      if from < arity, do: assert(from in Propagators.positions(mod, name, arity))
    end

    for [mod, from] <- @tables["propagator_module"] do
      assert from in Propagators.positions(mod, "no_such_function", from + 1)
    end

    assert Propagators.positions(":binary", "part", 3) == [0]
    assert Propagators.positions("GenServer", "call", 2) == nil
    assert PropagatorTable.bifs()[{"map_get", 2}] == [1]
    assert PropagatorTable.counted_calls()[{:lists, :enumerate, 3}] == {0, [0, 1]}
  end

  test "a call whose result is made of its fun's returns is an element call" do
    elements =
      Enum.map(Tables.rows(Argus.Rules.Clientlib.ApiTables)["element_call_api"], &Tables.call/1)

    assert calls("fun_result_api") -- elements == []
    assert PropagatorTable.fun_results()[{:lists, :foldl, 3}] == {0, [2, 1], [1]}
    assert PropagatorTable.fun_results()[{Enum, :map, 2}] == {1, [0], []}
    assert calls("each_call_api") -- elements == []
    assert PropagatorTable.each_calls()[{:lists, :foreach, 2}] == {1, 0}
  end

  test "the narrower tables hold calls the propagators do not, as their docs say" do
    assert fresh(PropagatorTable.bounded_calls(:atom_name)) == []

    assert fresh(PropagatorTable.text_conversions()) == [{IO, :iodata_to_binary, 1}]

    assert fresh(PropagatorTable.digest_encodings()) == [
             {Base, :encode16, 1},
             {Base, :encode16, 2},
             {Base, :url_encode64, 1},
             {Base, :url_encode64, 2},
             {:base64, :decode, 1},
             {:base64, :decode, 2},
             {:base64, :encode, 1},
             {:base64, :encode, 2}
           ]

    assert fresh(PropagatorTable.byte_transforms()) ==
             Enum.sort(PropagatorTable.byte_transforms())

    assert fresh(Map.keys(PropagatorTable.selections())) == [
             {Enum, :dedup_by, 2},
             {Enum, :drop_while, 2},
             {Enum, :split_with, 2},
             {Enum, :take_while, 2},
             {:lists, :filter, 2}
           ]
  end

  test "a module that is a function of its arguments alone is one the effect model calls pure" do
    pure = for [mod] <- Tables.rows(Argus.Rules.Clientlib.EffectTables)["pure_module"], do: mod
    assert for([mod] <- @tables["argument_only_module"], mod not in pure, do: mod) == []
  end

  test "each view holds its relation's calls" do
    assert Enum.sort(PropagatorTable.nonatom_calls()) == Enum.sort(calls("nonatom_call_api"))
    assert Enum.sort(Map.keys(PropagatorTable.selections())) == Enum.sort(calls("selection_api"))

    assert Enum.sort(
             PropagatorTable.bounded_calls(:conversion) ++
               PropagatorTable.bounded_calls(:atom_name)
           ) ==
             Enum.sort(calls("bounded_call_api"))
  end
end
