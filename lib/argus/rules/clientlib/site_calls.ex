defmodule Argus.Rules.Clientlib.SiteCalls do
  @moduledoc """
  The calls an analysis asks for by what they do, at their sites: each
  relation joins a table of calls with the call facts, so that an
  analysis reads `hands_over(func, "socket")` and neither `remote_call`
  nor the name of a function.

  The tables are `Argus.Rules.Clientlib.SiteTables`' and, where a table
  of the same calls was there already, `Argus.Rules.Clientlib.ApiTables`',
  `ProcessTables`' and `StartTables`'. Every relation is inline: a rule
  that reads one reads the table and the call fact in its place, and a
  program that reads none holds nothing of this module.

  A site is a `remote_call`, as it was where each analysis read the fact
  itself: a call the compiler emits as an instruction of its own (a
  guard BIF) or a function only captured (`&Port.connect/2`) is no row
  of it, and `hands_over` alone reads the captures too.
  """

  use Herbrand.Rules, library: true

  include Argus.Rules.Clientlib.SiteTables
  include Argus.Rules.Clientlib.ApiTables
  include Argus.Rules.Clientlib.ProcessTables
  include Argus.Rules.Clientlib.StartTables

  @doc "A call that runs an external program through a port, with the function called."
  relation port_program_call(id: instr_id, func: func_id, api: func_id), inline: true

  rule port_program_call(id, f, {:mfa, m, n, a}) do
    remote_call(id: id, caller: f, mod: m, func: n, arity: a)
    port_program_api(mod: m, name: n, arity: {:arity, a})
  end

  rule port_program_call(id, f, {:mfa, m, n, a}) do
    remote_call(id: id, caller: f, mod: m, func: n, arity: a)
    port_program_api(mod: m, name: n, arity: {:any_arity})
  end

  @doc "A call that opens a port its caller owns."
  relation port_open_call(id: instr_id, func: func_id), inline: true

  rule port_open_call(id, f) do
    remote_call(id: id, caller: f, mod: m, func: n, arity: a)
    port_open_api(mod: m, name: n, arity: a)
  end

  @doc """
  `func` makes another process the owner of a port or a socket (`what`),
  by a call of its own or by a capture of the call it hands to one that
  runs it (`Enum.zip_with(sockets, pids, &:gen_tcp.controlling_process/2)`).
  """
  relation hands_over(func: func_id, what: symbol), inline: true

  rule hands_over(f, what) do
    remote_call(caller: f, mod: m, func: n, arity: a)
    handover_api(mod: m, name: n, arity: a, what: what)
  end

  rule hands_over(f, what) do
    fun_handed(caller: f, callee: {:mfa, m, n, a})
    handover_api(mod: m, name: n, arity: a, what: what)
  end

  @doc """
  A call that asks for node events, in a function that hands such a call
  a literal `true` for its flag: `event` is the tag of a message the
  caller is then sent. The flag is read by caller and callee, so a
  function that turns the events on at one call and off at another has a
  row at both.
  """
  relation node_monitor_on(id: instr_id, func: func_id, event: symbol), inline: true

  rule node_monitor_on(id, f, event) do
    remote_call(id: id, caller: f, mod: m, func: n)
    node_monitor_api(mod: m, name: n, arity: a, flag: flag, event: event)
    call_arg(caller: f, callee: {:mfa, as(m, symbol), n, a}, arg_pos: flag, value: "true")
  end

  @doc "An operation on a task (`task_operation_api`), by what it does with it."
  relation task_operation_call(id: instr_id, func: func_id, operation: symbol), inline: true

  rule task_operation_call(id, f, operation) do
    remote_call(id: id, caller: f, mod: m, func: n, arity: a)
    task_operation_api(mod: m, name: n, arity: a, operation: operation)
  end

  @doc "`func` starts a task linked to it."
  relation links_task(func: func_id), inline: true

  rule links_task(f) do
    remote_call(caller: f, mod: m, func: n, arity: a)
    task_link_api(mod: m, name: n, arity: {:arity, a})
  end

  rule links_task(f) do
    remote_call(caller: f, mod: m, func: n)
    task_link_api(mod: m, name: n, arity: {:any_arity})
  end

  @doc "A start through a supervisor that answers the child's pid (`child_start_api`)."
  relation child_start_call(site: instr_id), inline: true

  rule child_start_call(id) do
    remote_call(id: id, mod: m, func: n, arity: a)
    child_start_api(mod: m, name: n, arity: a)
  end

  @doc "A behaviour's stop of a process, at its call."
  relation server_stop_call(id: instr_id, func: func_id), inline: true

  rule server_stop_call(id, f) do
    remote_call(id: id, caller: f, mod: m, func: n, arity: a)
    server_stop_api(mod: m, name: n, arity: {:arity, a})
  end

  rule server_stop_call(id, f) do
    remote_call(id: id, caller: f, mod: m, func: n)
    server_stop_api(mod: m, name: n, arity: {:any_arity})
  end

  @doc "The argument of a monitor call that names what it monitors (`monitor_api`)."
  relation monitor_target_arg(id: instr_id, func: func_id, arg: number), inline: true

  rule monitor_target_arg(id, f, p) do
    remote_call(id: id, caller: f, mod: m, func: n, arity: a)
    monitor_api(mod: m, name: n, arity: a, target: p)
  end

  @doc "A call that turns the running process into a behaviour's loop."
  relation loop_entry_call(id: instr_id, func: func_id), inline: true

  rule loop_entry_call(id, f) do
    remote_call(id: id, caller: f, mod: m, func: n, arity: a)
    loop_entry_api(mod: m, name: n, arity: {:arity, a})
  end

  rule loop_entry_call(id, f) do
    remote_call(id: id, caller: f, mod: m, func: n)
    loop_entry_api(mod: m, name: n, arity: {:any_arity})
  end

  @doc "`func` tells the process that started it that it has started."
  relation acks_start(func: func_id), inline: true

  rule acks_start(f) do
    remote_call(caller: f, mod: m, func: n, arity: a)
    start_ack_api(mod: m, name: n, arity: {:arity, a})
  end

  rule acks_start(f) do
    remote_call(caller: f, mod: m, func: n)
    start_ack_api(mod: m, name: n, arity: {:any_arity})
  end

  @doc """
  A read of a socket, with the function called and the argument that
  holds its timeout, absent where the call takes none and waits for ever.
  """
  relation socket_read_call(id: instr_id, func: func_id, api: func_id, timeout: optional_arg),
    inline: true

  rule socket_read_call(id: id, func: f, api: {:mfa, m, n, a}, timeout: timeout) do
    remote_call(id: id, caller: f, mod: m, func: n, arity: a)
    socket_read_api(mod: m, name: n, arity: a, timeout: timeout)
  end

  @doc "An ETS update that writes the row it is given where the key has none."
  relation ets_upsert_call(site: instr_id), inline: true

  rule ets_upsert_call(id) do
    remote_call(id: id, mod: m, func: n, arity: a)
    ets_upsert_api(mod: m, name: n, arity: a)
  end

  @doc "A call that deletes a whole ETS table."
  relation table_drop_call(site: instr_id), inline: true

  rule table_drop_call(id) do
    remote_call(id: id, mod: m, func: n, arity: a)
    table_drop_api(mod: m, name: n, arity: a)
  end

  @doc "A call that makes an array of counters."
  relation counter_array_call(site: instr_id), inline: true

  rule counter_array_call(id) do
    remote_call(id: id, mod: m, func: n, arity: a)
    counter_array_api(mod: m, name: n, arity: a)
  end

  @doc """
  A call of a module's function that is named as a repo's transaction
  is: a transaction where the module behaves as an `Ecto.Repo`, which
  the reader asks.
  """
  relation repo_transaction_call(id: instr_id, caller: func_id, mod: module_name), inline: true

  rule repo_transaction_call(id, caller, m) do
    remote_call(id: id, caller: caller, mod: m, func: n)
    repo_transaction_name(n)
  end

  @doc "A call outside a repo that runs what it is handed inside a database transaction."
  relation transaction_call(id: instr_id, caller: func_id, mod: module_name), inline: true

  rule transaction_call(id, caller, m) do
    remote_call(id: id, caller: caller, mod: m, func: n, arity: a)
    transaction_api(mod: m, name: n, arity: {:arity, a})
  end

  rule transaction_call(id, caller, m) do
    remote_call(id: id, caller: caller, mod: m, func: n)
    transaction_api(mod: m, name: n, arity: {:any_arity})
  end
end
