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
  `options` is the argument holding the options, absent for an open
  that takes none, and for `:ssl.connect/3` and `:gen_tcp.connect/3`
  its second or its third argument by which form the call is.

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
             options: options_place
           )

  facts socket_option_api: [
          {":gen_tcp", "connect", 2, "tcp", "open", {:arg, 1}},
          {":gen_tcp", "connect", 3, "tcp", "open", {:by_form, 1, 2}},
          {":gen_tcp", "connect", 4, "tcp", "open", {:arg, 2}},
          {":gen_udp", "open", 1, "udp", "open", {:absent}},
          {":gen_udp", "open", 2, "udp", "open", {:arg, 1}},
          {":ssl", "connect", 2, "ssl", "open", {:arg, 1}},
          {":ssl", "connect", 3, "ssl", "open", {:by_form, 1, 2}},
          {":ssl", "connect", 4, "ssl", "open", {:arg, 2}},
          {":inet", "setopts", 2, "inet", "setopts", {:arg, 1}},
          {":ssl", "setopts", 2, "ssl", "setopts", {:arg, 1}},
          {":ranch_tcp", "setopts", 2, "tcp", "setopts", {:arg, 1}},
          {":ranch_ssl", "setopts", 2, "ssl", "setopts", {:arg, 1}}
        ]

  @doc """
  A call that waits on a socket, and where its timeout is: an argument;
  none, where the arity leaves it out and the call waits for ever
  (`:gen_tcp.connect/2` is bounded only by the operating system's
  connect timeout, minutes on Linux); or an argument in one of the
  call's two forms. `:ssl.connect/3` is `connect(host, port, options)`
  and waits for ever, or `connect(socket, options, timeout)`;
  `:ssl.handshake/2` is `handshake(socket, options)` and waits for ever,
  or `handshake(socket, timeout)`. `:gen_tcp.connect/3` is
  `connect(address, port, options)` and waits for ever, or
  `connect(socket_address, options, timeout)`: a call no argument tells
  the form of is taken for the first, which is how nearly every one is
  written.
  """
  relation socket_wait_api(mod: symbol, name: symbol, arity: number, timeout: timeout_form)

  facts socket_wait_api: [
          {":gen_tcp", "recv", 2, {:forever}},
          {":gen_tcp", "recv", 3, {:arg, 2}},
          {":gen_tcp", "connect", 2, {:forever}},
          {":gen_tcp", "connect", 3, {:if_address, 2}},
          {":gen_tcp", "connect", 4, {:arg, 3}},
          {":ssl", "recv", 2, {:forever}},
          {":ssl", "recv", 3, {:arg, 2}},
          {":ssl", "connect", 2, {:forever}},
          {":ssl", "connect", 3, {:if_upgrade, 2}},
          {":ssl", "connect", 4, {:arg, 3}},
          {":ssl", "handshake", 1, {:forever}},
          {":ssl", "handshake", 2, {:unless_options, 1}},
          {":ssl", "handshake", 3, {:arg, 2}}
        ]
end
