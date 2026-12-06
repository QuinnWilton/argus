defmodule Argus.Rules.Clientlib.HandleTables do
  @moduledoc """
  The calls that open a handle, use it and release it, as facts: what
  the host's walks of a handle's life read
  (`Argus.Extractors.Handles`, `Argus.Extractors.ErrorHandling.Release`).

  Each walk reads its table when argus is compiled, and a fact a
  package adds does not reach it.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both.
  """

  use Herbrand.Rules, library: true

  @doc """
  A call that opens a handle (a file, a socket, a port), and how it
  answers: `ok` for `{:ok, handle}`, `bare` for the handle itself (or
  a raise).
  """
  relation handle_open_api(mod: symbol, name: symbol, arity: number, answer: symbol)

  facts handle_open_api: [
          {"File", "open", 1, "ok"},
          {"File", "open", 2, "ok"},
          {"File", "open!", 1, "bare"},
          {"File", "open!", 2, "bare"},
          {"Port", "open", 2, "bare"},
          {":erlang", "open_port", 2, "bare"},
          {":file", "open", 2, "ok"},
          {":gen_tcp", "accept", 1, "ok"},
          {":gen_tcp", "accept", 2, "ok"},
          {":gen_tcp", "connect", 2, "ok"},
          {":gen_tcp", "connect", 3, "ok"},
          {":gen_tcp", "connect", 4, "ok"},
          {":gen_tcp", "listen", 2, "ok"},
          {":gen_udp", "open", 1, "ok"},
          {":gen_udp", "open", 2, "ok"},
          {":socket", "accept", 1, "ok"},
          {":socket", "accept", 2, "ok"},
          {":socket", "open", 1, "ok"},
          {":socket", "open", 2, "ok"},
          {":socket", "open", 3, "ok"},
          {":socket", "open", 4, "ok"},
          {":ssl", "connect", 2, "ok"},
          {":ssl", "connect", 3, "ok"},
          {":ssl", "connect", 4, "ok"},
          {":ssl", "listen", 2, "ok"}
        ]

  @doc """
  An operation on a handle, its first argument, that leaves it open
  and owned by the caller: a read, a write, a setting, a look for a
  log line.
  """
  relation handle_use_api(mod: symbol, name: symbol, arity: number)

  facts handle_use_api: [
          {":gen_tcp", "send", 2},
          {":inet", "send", 2},
          {":socket", "getopt", 3},
          {":socket", "setopt", 4},
          {"IO", "read", 2},
          {":ssl", "peercert", 1},
          {":socket", "send", 4},
          {":ssl", "recv", 3},
          {"Port", "command", 3},
          {":socket", "send", 2},
          {":gen_udp", "send", 4},
          {":gen_tcp", "recv", 2},
          {":inet", "setopts", 2},
          {"Port", "command", 2},
          {":file", "pread", 3},
          {"Port", "info", 1},
          {"Kernel", "inspect", 1},
          {":file", "pread", 2},
          {":ssl", "getopts", 2},
          {":ssl", "send", 2},
          {":file", "allocate", 3},
          {":erlang", "port_control", 3},
          {":file", "sync", 1},
          {":ssl", "recv", 2},
          {":inet", "peername", 1},
          {"Kernel", "inspect", 2},
          {":file", "read_line", 1},
          {":io", "format", 3},
          {":file", "datasync", 1},
          {"IO", "inspect", 1},
          {":socket", "recv", 3},
          {":socket", "send", 3},
          {":file", "read", 2},
          {":socket", "recv", 4},
          {":gen_udp", "send", 2},
          {":io", "fwrite", 3},
          {":file", "advise", 4},
          {":inet", "port", 1},
          {":io", "get_line", 2},
          {"Port", "info", 2},
          {":file", "sendfile", 5},
          {":ssl", "peername", 1},
          {":io", "put_chars", 2},
          {"IO", "binwrite", 2},
          {":erlang", "port_info", 2},
          {":ssl", "connection_information", 2},
          {":socket", "sockname", 1},
          {":file", "pwrite", 2},
          {":ssl", "sockname", 1},
          {"IO", "puts", 2},
          {":socket", "setopt", 3},
          {":ssl", "connection_information", 1},
          {":file", "truncate", 1},
          {"IO", "write", 2},
          {":file", "write", 2},
          {":socket", "recv", 1},
          {":socket", "peername", 1},
          {":erlang", "port_command", 2},
          {":socket", "recv", 2},
          {":inet", "sockname", 1},
          {":erlang", "port_info", 1},
          {"IO", "gets", 2},
          {":inet", "getopts", 2},
          {":file", "position", 2},
          {":gen_udp", "send", 5},
          {":gen_udp", "send", 3},
          {":file", "pwrite", 3},
          {":ssl", "setopts", 2},
          {"IO", "binread", 2},
          {":erlang", "port_command", 3},
          {"IO", "inspect", 2},
          {":gen_tcp", "recv", 3},
          {":socket", "getopt", 2},
          {":gen_udp", "recv", 2},
          {":gen_udp", "recv", 3}
        ]

  @doc """
  A call of the runtime's that releases a resource: closes a handle,
  deletes a table or a file, cancels a timer. A region of code that
  does this and nothing else that can raise is a release.

  `Port.close/1` is compiled to `:erlang.port_close/1`, which is the
  call a module's bytecode holds: both are listed.
  """
  relation release_api(mod: symbol, name: symbol, arity: number)

  facts release_api: [
          {"File", "close", 1},
          {"File", "rm!", 1},
          {"File", "rm_rf!", 1},
          {"Port", "close", 1},
          {":dets", "close", 1},
          {":disk_log", "close", 1},
          {":erlang", "cancel_timer", 1},
          {":erlang", "cancel_timer", 2},
          {":erlang", "port_close", 1},
          {":ets", "delete", 1},
          {":file", "close", 1},
          {":file", "del_dir", 1},
          {":file", "delete", 1},
          {":file", "delete", 2},
          {":gen_sctp", "close", 1},
          {":gen_tcp", "close", 1},
          {":gen_udp", "close", 1},
          {":inet", "close", 1},
          {":socket", "close", 1},
          {":ssl", "close", 1},
          {":ssl", "close", 2},
          {":timer", "cancel", 1},
          {":zlib", "close", 1}
        ]

  @doc """
  A function name that says a release, in a module that is not the
  runtime's: a call to one is taken for a release where its callee
  cannot fail.
  """
  relation release_name(name: symbol)

  facts release_name: [
          {"close"},
          {"stop"},
          {"shutdown"},
          {"delete"},
          {"cancel"},
          {"release"},
          {"disconnect"}
        ]
end
