defmodule Argus.Rules.Clientlib.StoreTables do
  @moduledoc """
  What the host's walks of a shared store read by name, as facts: the
  Mnesia activities that take no lock, the operations of a modeled
  cache, the operations on the process dictionary
  (`Argus.Extractors.Mnesia`, `Argus.Extractors.SharedStore`,
  `Argus.Extractors.TermFlow`).

  Each walk reads its table when argus is compiled, and a fact a
  package adds does not reach it. The Mnesia and ETS operations
  themselves, whose operands are parts of arguments, are still the
  walks' own.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both.
  """

  use Herbrand.Rules, library: true

  @doc """
  A Mnesia activity context in which a plain read, write and delete
  take no lock: the function of `:mnesia` that runs a fun in it, and
  the context `:mnesia.activity/2,3,4` is given.
  """
  relation mnesia_dirty_context(context: symbol)

  facts mnesia_dirty_context: [{"async_dirty"}, {"sync_dirty"}, {"ets"}]

  @doc "An operation of a modeled shared cache: a read or a write of `ConCache`."
  relation shared_store_api(mod: symbol, name: symbol, arity: number)

  facts shared_store_api: [{"ConCache", "get", 2}, {"ConCache", "put", 3}]

  @doc """
  An operation on the process dictionary, by what it does: the key is
  its first argument and a `put`'s value its second. Each answers the
  key's value (a put and an erase the old one); `Process.get/2`'s
  second argument is its answer when the key is unset. The `get`s are
  `config_read_api`'s lookups of the process dictionary
  (`Argus.Rules.Clientlib.ConfigTables`).
  """
  relation dictionary_api(mod: symbol, name: symbol, arity: number, operation: symbol)

  facts dictionary_api: [
          {"Process", "delete", 1, "erase"},
          {"Process", "get", 1, "get"},
          {"Process", "get", 2, "get"},
          {"Process", "put", 2, "put"},
          {":erlang", "erase", 0, "erase"},
          {":erlang", "erase", 1, "erase"},
          {":erlang", "get", 1, "get"},
          {":erlang", "put", 2, "put"}
        ]
end
