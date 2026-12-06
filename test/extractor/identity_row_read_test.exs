defmodule Argus.Extractor.IdentityRowReadTest do
  @moduledoc """
  The reads whose rows hold what they were asked for
  (`Argus.Extractor.Identity.row_read/2`) are the facts of
  `row_read_api` (`Argus.Rules.Clientlib.RowReads`): every fact is
  answered, and no other call or element is.
  """

  use ExUnit.Case, async: true

  alias Argus.Extractor.Identity

  @rows Argus.Tables.rows(Argus.Rules.Clientlib.RowReads)["row_read_api"]

  test "every fact answers where the read keeps that element of a row" do
    for [_mod, _name, _arity, element, arg, part] = row <- @rows do
      assert Identity.row_read(Argus.Tables.call(row), element) == {:ok, {arg, part}}
    end
  end

  test "an element the table does not name, and a call it does not hold, have no answer" do
    named = for [_m, _n, _a, element | _] = row <- @rows, do: {Argus.Tables.call(row), element}

    for row <- @rows,
        call = Argus.Tables.call(row),
        element <- 0..3,
        {call, element} not in named do
      assert Identity.row_read(call, element) == :error
    end

    # An ETS row's other elements are the store's.
    assert Identity.row_read({:ets, :lookup, 2}, 1) == :error
    assert Identity.row_read({:ets, :lookup_element, 3}, 0) == :error
    # A read by an index answers records of other keys.
    assert Identity.row_read({:mnesia, :dirty_index_read, 3}, 1) == :error
  end

  test "a read inside an activity answers records as its dirty twin does" do
    assert Identity.row_read({:mnesia, :read, 2}, 1) == {:ok, {1, -1}}
    assert Identity.row_read({:mnesia, :read, 3}, 0) == {:ok, {0, -1}}
    assert Identity.row_read({:mnesia, :read, 1}, 1) == {:ok, {0, 1}}
  end

  test "a Mnesia read handed one tuple keeps the table and the key in it" do
    assert Identity.row_read({:mnesia, :dirty_read, 2}, 1) == {:ok, {1, -1}}
    assert Identity.row_read({:mnesia, :dirty_read, 1}, 1) == {:ok, {0, 1}}
  end
end
