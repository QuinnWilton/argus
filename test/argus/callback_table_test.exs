defmodule Argus.CallbackTableTest do
  @moduledoc """
  The callbacks a walk reads (`Argus.CallbackTable.callbacks/1`) are
  the rows of `callback_api` of the roles `callback_reader` gives the
  walk (`Argus.Rules.Clientlib.CallbackTables`).
  """

  use ExUnit.Case, async: true

  alias Argus.CallbackTable
  alias Argus.Tables

  @tables Tables.rows(Argus.Rules.Clientlib.CallbackTables)

  test "a reader reads the callbacks of its roles, each with its state's parameter" do
    for reader <- @tables["callback_reader"] |> Enum.map(&hd/1) |> Enum.uniq() do
      roles = for [^reader, role] <- @tables["callback_reader"], do: role

      expected =
        for [name, arity, state, role] <- @tables["callback_api"], role in roles, into: %{} do
          {{String.to_atom(name), arity}, state}
        end

      assert CallbackTable.callbacks(String.to_atom(reader)) == expected
      assert expected != %{}
    end
  end

  test "a callback's state is one of its parameters, or none" do
    for [_name, arity, state, _role] <- @tables["callback_api"] do
      assert state in -1..(arity - 1)//1
    end

    assert CallbackTable.callbacks(:state_gate)[{:handle_call, 3}] == 2
    assert CallbackTable.callbacks(:state_setting)[{:init, 1}] == -1
    refute Map.has_key?(CallbackTable.callbacks(:state_gate), {:init, 1})
  end

  test "every callback the host reads by name is one the rules know as a callback" do
    known = for [name] <- Tables.rows(Argus.Rules.Clientlib.Callbacks)["callback_name"], do: name
    assert for([name | _] <- @tables["callback_api"], name not in known, do: name) == []
  end

  test "a gen_statem module's standard callbacks are no state functions" do
    assert :callback_mode in CallbackTable.statem_callback_names()
    refute :idle in CallbackTable.statem_callback_names()
  end
end
