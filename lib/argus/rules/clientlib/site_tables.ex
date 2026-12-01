defmodule Argus.Rules.Clientlib.SiteTables do
  @moduledoc """
  The calls an analysis asks for by what they do, as facts: a call that
  runs an external program, one that hands a port or a socket to another
  process, one that asks for node events, and the like.

  Each relation is a table a row can be added to, and each is read at a
  call site by a relation of `Argus.Rules.Clientlib.SiteCalls`, which is
  what an analysis reads. An analysis names what a call does and never
  the call: a library's own `cmd/2` or `controlling_process/2` is a fact
  of these relations in the package that knows it.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both. A position is 0-based. A row whose
  arity is `any_arity` is a call of the function at whatever arity.
  """

  use Herbrand.Rules, library: true

  @doc """
  A call that runs an external program through a port and waits for it,
  or opens a port to one. Killing the caller closes the port and leaves
  the program running.
  """
  relation port_program_api(mod: symbol, name: symbol, arity: arities)

  facts port_program_api: [
          {"System", "cmd", {:any_arity}},
          {"System", "shell", {:any_arity}},
          {":os", "cmd", {:any_arity}},
          {":erlang", "open_port", {:arity, 2}}
        ]

  @doc """
  A call that opens a port owned by its caller, which the port's data
  arrives at as messages. `Port.open/2` compiles to `:erlang.open_port/2`.
  """
  relation port_open_api(mod: symbol, name: symbol, arity: number)

  facts port_open_api: [{":erlang", "open_port", 2}]

  @doc """
  A call that makes another process the owner of a port or a socket,
  whose messages then arrive there: `what` is `port` or `socket`.
  `Port.connect/2` compiles to `:erlang.port_connect/2`.
  """
  relation handover_api(mod: symbol, name: symbol, arity: number, what: symbol)

  facts handover_api: [
          {":erlang", "port_connect", 2, "port"},
          {":gen_tcp", "controlling_process", 2, "socket"},
          {":ssl", "controlling_process", 2, "socket"}
        ]

  @doc """
  A call that asks for a node's coming or going as a message, where the
  argument `flag` is `true`: `event` is the tag of a message it then
  sends its caller, a row for each. Each call is a row of
  `node_operation_api` or the `:erlang` call one of them compiles to.
  """
  relation node_monitor_api(
             mod: symbol,
             name: symbol,
             arity: number,
             flag: number,
             event: symbol
           )

  facts node_monitor_api: [
          {":net_kernel", "monitor_nodes", 1, 0, ":nodeup"},
          {":net_kernel", "monitor_nodes", 1, 0, ":nodedown"},
          {":net_kernel", "monitor_nodes", 2, 0, ":nodeup"},
          {":net_kernel", "monitor_nodes", 2, 0, ":nodedown"},
          {":erlang", "monitor_node", 2, 1, ":nodedown"},
          {":erlang", "monitor_node", 3, 1, ":nodedown"},
          {"Node", "monitor", 2, 1, ":nodedown"},
          {"Node", "monitor", 3, 1, ":nodedown"}
        ]

  @doc """
  A start of a task that links it to the caller, so that the task's exit
  reaches the caller as a signal. A part of what a task start may be:
  `task_start_api` (`Argus.Rules.Clientlib.RunsElsewhere`) holds the
  starts whose reply the caller is sent.
  """
  relation task_link_api(mod: symbol, name: symbol, arity: arities)

  facts task_link_api: [
          {"Task", "async", {:any_arity}},
          {"Task", "async_stream", {:any_arity}},
          {"Task.Supervisor", "async", {:any_arity}},
          {"Task.Supervisor", "async_stream", {:any_arity}}
        ]

  @doc """
  A behaviour's own stop of a process its caller names. Wider than
  `process_stop_api` (`Argus.Rules.Clientlib.ProcessTables`), which
  says where the process is among the arguments and so lists each
  arity: this one is for a reader that asks only whether a function
  stops a process.
  """
  relation server_stop_api(mod: symbol, name: symbol, arity: arities)

  facts server_stop_api: [
          {"GenServer", "stop", {:any_arity}},
          {":gen_server", "stop", {:any_arity}},
          {":gen_statem", "stop", {:any_arity}},
          {":proc_lib", "stop", {:any_arity}},
          {"Supervisor", "stop", {:any_arity}},
          {":supervisor", "stop", {:any_arity}},
          {"DynamicSupervisor", "stop", {:any_arity}},
          {"Agent", "stop", {:any_arity}}
        ]

  @doc """
  A call that turns the running process into a behaviour's loop and
  never returns. Each is a row of `start_api`
  (`Argus.Rules.Clientlib.ApiTables`) at each arity it has.
  """
  relation loop_entry_api(mod: symbol, name: symbol, arity: arities)

  facts loop_entry_api: [
          {":gen_server", "enter_loop", {:any_arity}},
          {":gen_statem", "enter_loop", {:any_arity}}
        ]

  @doc """
  A call by which a process started through `:proc_lib` tells its
  starter that it has started. `start_acked` is the host's reading of
  the same call (`Argus.Extractors.Otp`).
  """
  relation start_ack_api(mod: symbol, name: symbol, arity: arities)

  facts start_ack_api: [{":proc_lib", "init_ack", {:any_arity}}]

  @doc """
  A read of a socket that waits for its bytes: `timeout` is the argument
  holding how long, absent where the call waits for ever. Each is a row
  of `socket_wait_api` (`Argus.Rules.Clientlib.SocketTables`), which
  holds the connects and handshakes too.
  """
  relation socket_read_api(mod: symbol, name: symbol, arity: number, timeout: optional_arg)

  facts socket_read_api: [
          {":gen_tcp", "recv", 2, {:absent}},
          {":gen_tcp", "recv", 3, {:arg, 2}},
          {":ssl", "recv", 2, {:absent}},
          {":ssl", "recv", 3, {:arg, 2}}
        ]

  @doc """
  An update of an ETS row that writes the row it is given where the key
  has none: the form of `:ets.update_counter` that takes a default.
  """
  relation ets_upsert_api(mod: symbol, name: symbol, arity: number)

  facts ets_upsert_api: [{":ets", "update_counter", 4}]

  @doc "A call that deletes a whole ETS table, and no row of one."
  relation table_drop_api(mod: symbol, name: symbol, arity: number)

  facts table_drop_api: [{":ets", "delete", 1}]

  @doc """
  A call that makes an array of counters, whose updates are atomic
  whoever makes them.
  """
  relation counter_array_api(mod: symbol, name: symbol, arity: number)

  facts counter_array_api: [{":atomics", "new", 2}, {":counters", "new", 2}]

  @doc """
  A function of a module that behaves as an `Ecto.Repo` which runs what
  it is handed inside a transaction, at every arity.
  """
  relation repo_transaction_name(name: symbol)

  facts repo_transaction_name: [{"transaction"}, {"transact"}]

  @doc """
  A call outside a repo that runs what it is handed inside a database
  transaction.
  """
  relation transaction_api(mod: symbol, name: symbol, arity: arities)

  facts transaction_api: [{"Postgrex", "transaction", {:any_arity}}]
end
