defmodule Argus.KeyedReadsTest do
  @moduledoc """
  The reads a walk follows (`Argus.KeyedReads.reads/1`) are the calls
  of `keyed_read_api` of the classes `keyed_read_reader` gives the
  walk, but for the calls `keyed_read_uncounted` takes out
  (`Argus.Rules.Clientlib.KeyedReads`).
  """

  use ExUnit.Case, async: true

  alias Argus.KeyedReads
  alias Argus.Tables

  @tables Tables.rows(Argus.Rules.Clientlib.KeyedReads)
  @readers @tables["keyed_read_reader"] |> Enum.map(&hd/1) |> Enum.uniq()

  test "a reader reads every call of its classes but the ones taken out" do
    for reader <- @readers do
      classes = for [^reader, store, answer] <- @tables["keyed_read_reader"], do: {store, answer}
      out = for [^reader | call] <- @tables["keyed_read_uncounted"], do: Tables.call(call)

      expected =
        for [_m, _n, _a, store, _c, _k, answer, _d] = row <- @tables["keyed_read_api"],
            {store, answer} in classes,
            Tables.call(row) not in out,
            do: Tables.call(row)

      reads = KeyedReads.reads(String.to_atom(reader))
      assert Enum.sort(Map.keys(reads)) == Enum.sort(expected), reader
      assert expected != [], reader
    end
  end

  test "a call taken out of a reader is one of a class the reader reads" do
    for [reader, mod, name, arity] <- @tables["keyed_read_uncounted"] do
      classes = for [^reader, store, answer] <- @tables["keyed_read_reader"], do: {store, answer}

      assert [[_m, _n, _a, store, _c, _k, answer, _d]] =
               Enum.filter(@tables["keyed_read_api"], &match?([^mod, ^name, ^arity | _], &1))

      assert {store, answer} in classes
    end
  end

  test "a call is one row, its positions differ, and only a default answer names a default" do
    calls = Enum.map(@tables["keyed_read_api"], &Tables.call/1)
    assert calls == Enum.uniq(calls)

    for [_m, _n, arity, _store, container, key, answer, default] <- @tables["keyed_read_api"] do
      assert container != key and container < arity and key < arity
      assert default >= 0 == (answer == "default")
    end
  end

  test "the positions are the call's own" do
    assert %{container: 1, key: 0, answer: :default, default: 2} =
             KeyedReads.reads(:timer_field)[{:maps, :get, 3}]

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
    refute Map.has_key?(KeyedReads.reads(:absent), {Map, :has_key?, 2})
  end
end
