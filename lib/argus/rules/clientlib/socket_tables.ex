defmodule Argus.Rules.Clientlib.SocketTables do
  @moduledoc """
  The socket calls argus knows by name, as facts: which open a socket or
  set its options and where the options sit, and which wait on one and
  where the timeout sits.

  Each relation is a table a row can be added to: a transport library's
  own `setopts/2` or `recv/3` is a fact of these relations in the package
  that knows it. The rules that read them are
  `Argus.Rules.Clientlib.SocketCalls`.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both. A position is 0-based.
  """

  use Herbrand.Rules, library: true

  @doc """
  A call that opens a socket or sets its options. `transport` is what
  the socket's messages are tagged with: `tcp`, `udp`, `ssl`, or `inet`
  for `:inet.setopts/2`, a TCP or a UDP socket. `what` is `open` for a
  call that makes a socket, active unless its options say otherwise, and
  `setopts` for one that leaves the mode as it was unless they say.
  `options` is the argument holding the options, -1 for an open that
  takes none, and -2 for `:ssl.connect/3`, whose options are its second
  or its third argument by which form the call is.

  An active UDP socket delivers `{udp, Socket, IP, Port, Data}` to its
  owner and has no close message: it is here so that its `handle_info`
  is seen as taking a peer's bytes, not for a close clause.
  """
  relation socket_option_api(
             mod: symbol,
             name: symbol,
             arity: number,
             transport: symbol,
             what: symbol,
             options: number
           )

  facts socket_option_api: [
          {":gen_tcp", "connect", 3, "tcp", "open", 2},
          {":gen_tcp", "connect", 4, "tcp", "open", 2},
          {":gen_udp", "open", 1, "udp", "open", -1},
          {":gen_udp", "open", 2, "udp", "open", 1},
          {":ssl", "connect", 2, "ssl", "open", 1},
          {":ssl", "connect", 3, "ssl", "open", -2},
          {":ssl", "connect", 4, "ssl", "open", 2},
          {":inet", "setopts", 2, "inet", "setopts", 1},
          {":ssl", "setopts", 2, "ssl", "setopts", 1},
          {":ranch_tcp", "setopts", 2, "tcp", "setopts", 1},
          {":ranch_ssl", "setopts", 2, "ssl", "setopts", 1}
        ]

  @doc """
  A call that waits on a socket. `timeout` is the argument holding the
  timeout; -1 where the arity leaves it out and the call waits for ever
  (`:gen_tcp.connect/3` is bounded only by the operating system's
  connect timeout, minutes on Linux); -2 for `:ssl.connect/3`, which is
  `connect(host, port, options)` and waits for ever, or `connect(socket,
  options, timeout)`; -3 for `:ssl.handshake/2`, which is
  `handshake(socket, options)` and waits for ever, or `handshake(socket,
  timeout)`.
  """
  relation socket_wait_api(mod: symbol, name: symbol, arity: number, timeout: number)

  facts socket_wait_api: [
          {":gen_tcp", "recv", 2, -1},
          {":gen_tcp", "recv", 3, 2},
          {":gen_tcp", "connect", 3, -1},
          {":gen_tcp", "connect", 4, 3},
          {":ssl", "recv", 2, -1},
          {":ssl", "recv", 3, 2},
          {":ssl", "connect", 2, -1},
          {":ssl", "connect", 3, -2},
          {":ssl", "connect", 4, 3},
          {":ssl", "handshake", 1, -1},
          {":ssl", "handshake", 2, -3},
          {":ssl", "handshake", 3, 2}
        ]
end
