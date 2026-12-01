defmodule Argus.KeyedReadsTest do
  @moduledoc """
  The reads a walk follows (`Argus.KeyedReads.reads/1`) are the calls
  of `keyed_read_api` of the classes `keyed_read_reader` gives the
  walk (`Argus.Rules.Clientlib.KeyedReads`), and a guard BIF's row is
  read off the `bif` instruction (`Argus.KeyedReads.bif/2`).
  """

  use ExUnit.Case, async: true

  alias Argus.KeyedReads
  alias Argus.Tables

  @tables Tables.rows(Argus.Rules.Clientlib.KeyedReads)
  @readers @tables["keyed_read_reader"] |> Enum.map(&hd/1) |> Enum.uniq()

  test "a reader reads every call of its classes" do
    for reader <- @readers do
      classes = for [^reader, store, answer] <- @tables["keyed_read_reader"], do: {store, answer}

      expected =
        for [_m, _n, _a, store, _c, _k, answer, _d] = row <- @tables["keyed_read_api"],
            {store, answer} in classes,
            do: Tables.call(row)

      reads = KeyedReads.reads(String.to_atom(reader))
      assert Enum.sort(Map.keys(reads)) == Enum.sort(expected), reader
      assert expected != [], reader
    end
  end

  test "a guard BIF is the read its row names, to the walks whose classes hold it" do
    get = {:bif, :map_get, {:f, 0}, [{:atom, :timer}, {:x, 2}], {:x, 0}}
    asks = {:bif, :is_map_key, {:f, 0}, [{:x, 1}, {:x, 0}], {:x, 3}}

    assert {:ok, %{answer: :raises}, {:x, 2}, {:atom, :timer}, {:x, 0}} =
             KeyedReads.bif(:timer_field, get)

    assert {:ok, %{answer: :boolean}, {:x, 0}, {:x, 1}, {:x, 3}} = KeyedReads.bif(:absent, asks)

    # A walk reads a BIF of its classes alone, and no other instruction.
    assert KeyedReads.bif(:absent, get) == :none
    assert KeyedReads.bif(:timer_field, asks) == :none
    assert KeyedReads.bif(:timer_field, {:bif, :hd, {:f, 0}, [{:x, 0}], {:x, 0}}) == :none
    assert KeyedReads.bif(:timer_field, {:move, {:x, 0}, {:x, 1}}) == :none
  end

  test "a call is one row, its positions differ, and only a default answer names a default" do
    calls = Enum.map(@tables["keyed_read_api"], &Tables.call/1)
    assert calls == Enum.uniq(calls)

    for [_m, _n, arity, _store, container, key, answer, default] <- @tables["keyed_read_api"] do
      assert container != key and container < arity and key < arity
      assert match?({:arg, pos} when pos < arity, default) == (answer == "default")
      assert default != {:absent} == (answer == "default")
    end
  end

  test "the positions are the call's own" do
    assert %{container: 0, key: 1, answer: :default, default: 2} =
             KeyedReads.reads(:timer_field)[{Map, :get, 3}]

    assert %{container: 0, key: 1, answer: :ok_or_error} =
             KeyedReads.reads(:cookies)[{Map, :fetch, 2}]

    assert %{store: :table, answer: :rows} = KeyedReads.reads(:absent)[{:ets, :lookup, 2}]
    assert KeyedReads.writes()[{:maps, :put, 3}] == {2, 0, 1}
  end

  test "the asks of absence read every membership test the bounding walk reads" do
    for call <- Map.keys(KeyedReads.reads(:bounded_member)) do
      assert Map.has_key?(KeyedReads.reads(:absent), call), inspect(call)
    end

    assert %{container: 1, key: 0} = KeyedReads.reads(:absent)[{Enum, :__in__, 2}]
  end
end
