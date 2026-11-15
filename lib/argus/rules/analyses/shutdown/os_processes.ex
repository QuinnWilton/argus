defmodule Argus.Rules.Analyses.Shutdown.OsProcesses do
  @moduledoc """
  External programs outliving a killed task

  A task that runs an external program (System.cmd, :os.cmd, a port to a spawned
  executable) holds it through a port. Killing the task (Task.shutdown, an exit signal)
  closes the port, and closing a port does not stop the program: it runs on, an
  orphan, unless it exits when its stdin closes or a write to its closed stdout kills
  it. A task the program's caller only waits for is not reported, nor a port owner
  whose own shutdown closes the port: what that does to the program depends on the
  program.
  """

  use Herbrand.Rules

  @doc "A call that runs an external program through a port."
  relation port_program_call(id: instr_id, func: func_id, api: symbol), inline: true

  rule port_program_call(id, f, "System.cmd") do
    remote_call(id: id, caller: f, mod: "System", func: "cmd")
  end

  rule port_program_call(id, f, "System.shell") do
    remote_call(id: id, caller: f, mod: "System", func: "shell")
  end

  rule port_program_call(id, f, ":os.cmd") do
    remote_call(id: id, caller: f, mod: ":os", func: "cmd")
  end

  rule port_program_call(id, f, "Port.open") do
    remote_call(id: id, caller: f, mod: "Port", func: "open", arity: 2)
  end

  rule port_program_call(id, f, ":erlang.open_port") do
    remote_call(id: id, caller: f, mod: ":erlang", func: "open_port", arity: 2)
  end

  @doc """
  `f` ends the task process `p` at `kill`: Task.shutdown, with a timeout or
  :brutal_kill, or an exit signal sent to its pid. A task does not trap
  exits, so a signal whose reason is :normal leaves it running.
  """
  relation kills_task(f: func_id, kill: instr_id, p: symbol, how: symbol)

  rule kills_task(f: f, kill: id, p: p, how: "Task.shutdown") do
    task_handled(func: f, site: id, operation: "shutdown", process: p)
  end

  rule kills_task(f: f, kill: id, p: p, how: "Process.exit") do
    signal_target(id: id, func: f, signal: "exit", process: p)
    task_started(p)
    stopping_exit(id: id, func: f)
  end

  @doc "A process a Task start allocates (task_handled holds only those)."
  relation task_started(p: symbol)

  rule task_started(p) do
    process_start(id: id, func: f, process: p, kind: "spawn")
    remote_call(id: id, caller: f, mod: m, func: a)
    task_start_api(mod: m, func: a)
  end

  # What a killed task's body runs, within four calls.
  instance task_program_reach = BoundedFromFunction, edge: call_edge

  rule task_program_reach.root(body, body) do
    kills_task(p: p)
    process_start(process: p, kind: "spawn", runs: {:runs_function, body})
    function_def(func: body)
  end

  fact task_program_reach.limit(4)

  @doc """
  `owner` kills, at `kill`, the task started at `start`, whose body reaches the
  program call `program` (`api`) in `via`.
  """
  relation orphaned_os_process(
             owner: func_id,
             kill: instr_id,
             how: symbol,
             start: instr_id,
             program: instr_id,
             api: symbol,
             via: func_id
           )

  output orphaned_os_process

  rule orphaned_os_process(
         owner: owner,
         kill: kill,
         how: how,
         start: start,
         program: program,
         api: api,
         via: via
       ) do
    kills_task(f: owner, kill: kill, p: p, how: how)
    process_start(id: start, process: p, kind: "spawn", runs: {:runs_function, body})
    task_program_reach.reaches(body, via)
    port_program_call(program, via, api)
  end
end
