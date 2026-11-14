defmodule Argus.HostTablesTest do
  @moduledoc """
  The tables of calls a single walk of the host reads as an attribute,
  computed from a rule module's facts when argus is compiled: each
  table states its rows once, and a row that names a call names one
  `Argus.Tables.call/1` reads.
  """

  use ExUnit.Case, async: true

  alias Argus.Rules.Clientlib
  alias Argus.Tables

  @modules [Clientlib.HandleTables]

  test "every relation states facts, and no fact twice" do
    for module <- @modules, {relation, rows} <- Tables.rows(module) do
      assert rows != [], "#{inspect(module)} #{relation}"
      assert rows == Enum.uniq(rows), "#{inspect(module)} #{relation}"
    end
  end

  test "a relation named for a call names a module, a function and an arity" do
    for module <- @modules,
        {relation, rows} <- Tables.rows(module),
        String.ends_with?(relation, "_api"),
        row <- rows do
      assert {mod, name, arity} = Tables.call(row)
      assert is_atom(mod) and is_atom(name) and arity in 0..255
    end
  end

  describe "handles" do
    test "an open answers the handle bare or in an ok tuple, and no use or release opens one" do
      opens = Tables.by_call(Clientlib.HandleTables, "handle_open_api")
      assert Enum.all?(opens, fn {_call, [answer]} -> answer in ["ok", "bare"] end)
      assert {{File, :open!, 2}, ["bare"]} in opens

      calls = Enum.map(opens, &elem(&1, 0))
      assert calls -- Tables.calls(Clientlib.HandleTables, "handle_use_api") == calls
      assert calls -- Tables.calls(Clientlib.HandleTables, "release_api") == calls
    end
  end
end
