defmodule Argus.Rules.Clientlib.TlsTables do
  @moduledoc """
  The calls that take TLS options and the calls that build an option
  list, as facts: what the host's walk of a TLS configuration reads
  (`Argus.Extractors.Tls`, `Argus.Extractors.Tls.Options`).

  Each walk reads its table when argus is compiled, and a fact a
  package adds does not reach it.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both. A position is 0-based.
  """

  use Herbrand.Rules, library: true

  @doc """
  A call that takes TLS options in its argument `options`, by the side
  of the connection the walk reads it for: a `connect` (a client's
  connect, a handshake, a listen, read for what it verifies) or a
  `server` (a listener's start, read for what it serves with).
  `:ssl.handshake/2,3` and `:ssl.listen/2` are read for both.
  """
  relation tls_api(mod: symbol, name: symbol, arity: number, options: number, side: symbol)

  facts tls_api: [
          {":ssl", "connect", 2, 1, "connect"},
          {":ssl", "connect", 3, 2, "connect"},
          {":ssl", "connect", 4, 2, "connect"},
          {":ssl", "handshake", 2, 1, "connect"},
          {":ssl", "handshake", 3, 1, "connect"},
          {":ssl", "listen", 2, 1, "connect"},
          {"Bandit", "child_spec", 1, 0, "server"},
          {"Bandit", "start_link", 1, 0, "server"},
          {"Plug.Cowboy", "child_spec", 1, 0, "server"},
          {"Plug.Cowboy", "https", 3, 2, "server"},
          {"ThousandIsland", "child_spec", 1, 0, "server"},
          {"ThousandIsland", "start_link", 1, 0, "server"},
          {":cowboy", "start_tls", 3, 1, "server"},
          {":ranch", "child_spec", 5, 2, "server"},
          {":ranch", "child_spec", 6, 3, "server"},
          {":ranch", "start_listener", 5, 2, "server"},
          {":ranch", "start_listener", 6, 3, "server"},
          {":ssl", "handshake", 2, 1, "server"},
          {":ssl", "handshake", 3, 1, "server"},
          {":ssl", "listen", 2, 1, "server"}
        ]

  @doc """
  A call that builds an option list or map of its arguments: a `merge`
  of the collection `into` with the collection `from`, or a `put` into
  the collection `into` of the value `from` under the key `key`, each
  the position of an argument. A value handed to one is in what it
  returns.
  """
  relation option_merge_api(mod: symbol, name: symbol, arity: number, builds: option_build)

  facts option_merge_api: [
          {"Enum", "concat", 2, {:merge, 0, 1}},
          {"Keyword", "merge", 2, {:merge, 0, 1}},
          {"Keyword", "merge", 3, {:merge, 0, 1}},
          {"Keyword", "put", 3, {:put, 0, 1, 2}},
          {"Keyword", "put_new", 3, {:put, 0, 1, 2}},
          {"Map", "merge", 2, {:merge, 0, 1}},
          {"Map", "merge", 3, {:merge, 0, 1}},
          {"Map", "put", 3, {:put, 0, 1, 2}},
          {"Map", "put_new", 3, {:put, 0, 1, 2}},
          {":erlang", "++", 2, {:merge, 0, 1}},
          {":lists", "append", 2, {:merge, 0, 1}},
          {":lists", "keystore", 4, {:put, 2, 0, 3}},
          {":maps", "merge", 2, {:merge, 0, 1}},
          {":maps", "put", 3, {:put, 2, 0, 1}}
        ]

  @doc """
  A call of `option_merge_api` that the walk of where an option's
  value passes (`Argus.Extractors.Tls`) does not follow, though the
  walk that reads an option list's contents
  (`Argus.Extractors.Tls.Options`) reads through it: its list did not
  hold the call, with nothing to say why.
  """
  relation option_merge_unfollowed(mod: symbol, name: symbol, arity: number)

  facts option_merge_unfollowed: [{"Map", "put_new", 3}]
end
