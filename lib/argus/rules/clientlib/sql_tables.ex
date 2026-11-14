defmodule Argus.Rules.Clientlib.SqlTables do
  @moduledoc """
  The calls that hand a SQL statement to a database, as facts: what
  the host's walk of a statement's text reads
  (`Argus.Extractors.SqlInjection`).

  The walk reads its table when argus is compiled, and a fact a
  package adds does not reach it.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both. A position is 0-based.
  """

  use Herbrand.Rules, library: true

  @doc """
  A function of a database driver that takes a SQL statement in its
  argument `statement`, at every arity that has one: a query takes it
  after the connection, and a named prepare after the name (but in
  `Exqlite.Sqlite3`, whose prepare takes no name).
  """
  relation sql_query_function(mod: symbol, name: symbol, statement: number)

  facts sql_query_function: [
          {"Postgrex", "query", 1},
          {"Postgrex", "query!", 1},
          {"Postgrex", "prepare", 2},
          {"Postgrex", "prepare!", 2},
          {"Postgrex", "prepare_execute", 2},
          {"Postgrex", "prepare_execute!", 2},
          {"Mariaex", "query", 1},
          {"Mariaex", "query!", 1},
          {"Mariaex", "prepare", 2},
          {"Mariaex", "prepare!", 2},
          {"Mariaex", "prepare_execute", 2},
          {"Mariaex", "prepare_execute!", 2},
          {"MyXQL", "query", 1},
          {"MyXQL", "query!", 1},
          {"MyXQL", "prepare", 2},
          {"MyXQL", "prepare!", 2},
          {"MyXQL", "prepare_execute", 2},
          {"MyXQL", "prepare_execute!", 2},
          {"Exqlite.Sqlite3", "query", 1},
          {"Exqlite.Sqlite3", "query!", 1},
          {"Exqlite.Sqlite3", "prepare", 1},
          {"Exqlite.Sqlite3", "prepare!", 1},
          {"Exqlite.Sqlite3", "prepare_execute", 1},
          {"Exqlite.Sqlite3", "prepare_execute!", 1},
          {"Ecto.Adapters.SQL", "query", 1},
          {"Ecto.Adapters.SQL", "query!", 1},
          {"Ecto.Adapters.SQL", "prepare", 2},
          {"Ecto.Adapters.SQL", "prepare!", 2},
          {"Ecto.Adapters.SQL", "prepare_execute", 2},
          {"Ecto.Adapters.SQL", "prepare_execute!", 2}
        ]

  @doc """
  The SQL dialect a driver's statements are written in. A driver with
  no row (`Ecto.Adapters.SQL`, which serves every adapter) speaks one
  the walk does not know.
  """
  relation sql_dialect(mod: symbol, dialect: symbol)

  facts sql_dialect: [
          {"Postgrex", "postgres"},
          {"Exqlite.Sqlite3", "sqlite"},
          {"Mariaex", "mysql"},
          {"MyXQL", "mysql"}
        ]
end
