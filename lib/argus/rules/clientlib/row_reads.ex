defmodule Argus.Rules.Clientlib.RowReads do
  @moduledoc """
  The reads of a store whose answer holds what the read was asked for,
  as facts.

  A row an ETS lookup found is keyed by the key the lookup was handed,
  and a record a Mnesia read found holds the table and the key of the
  read. A walk that names a value by where it came from
  (`Argus.Extractor.Identity`) uses that: the key matched out of the
  row a read found is the key the read was asked for, however the
  compiler hands it on. Which calls are such reads, and which element
  of what they find is which argument, is this table.

  The host's walk is generated from the facts here when argus is
  compiled (`Argus.Extractor.Identity.row_read/2`), and a fact a package
  adds does not reach it.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both. Positions are 0-based.
  """

  use Herbrand.Rules, library: true

  @doc """
  A read that answers a list of the rows it found, where element
  `element` of each row is what the read was asked for: its argument
  `arg` when `part` is -1, and otherwise element `part` of the tuple
  that argument holds (`:mnesia.dirty_read({table, key})`).

  An ETS row's key is its first element only in a table keyed there
  (`keypos` 1, the default); the walk takes every table for one.
  """
  relation row_read_api(
             mod: symbol,
             name: symbol,
             arity: number,
             element: number,
             arg: number,
             part: number
           )

  facts row_read_api: [
          {":mnesia", "dirty_read", 2, 0, 0, -1},
          {":mnesia", "dirty_read", 2, 1, 1, -1},
          {":mnesia", "dirty_read", 1, 0, 0, 0},
          {":mnesia", "dirty_read", 1, 1, 0, 1},
          {":mnesia", "read", 2, 0, 0, -1},
          {":mnesia", "read", 2, 1, 1, -1},
          {":mnesia", "read", 3, 0, 0, -1},
          {":mnesia", "read", 3, 1, 1, -1},
          {":mnesia", "read", 1, 0, 0, 0},
          {":mnesia", "read", 1, 1, 0, 1},
          {":ets", "lookup", 2, 0, 1, -1}
        ]
end
