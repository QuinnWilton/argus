defmodule Argus.Rules.Clientlib.StartTables do
  @moduledoc """
  What the host's walks know of the calls that start a process, as
  facts: what a start answers and where its name sits, what a spawn
  runs, which results are to be checked, which modules are process
  APIs.

  Which call starts which behaviour, and the argument holding its
  callback module, is `start_api` (`Argus.Rules.Clientlib.ApiTables`),
  which the rules join. The relations here are what the host alone
  asks of a start, each keyed by the call as `start_api` is, and the
  views host code reads are generated from the facts when argus is
  compiled (`Argus.Starts`). A fact a package adds does not reach
  them.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both. A position is 0-based.
  """

  use Herbrand.Rules, library: true

  @doc """
  A start of a behaviour whose result the host follows to the process
  it starts (`Argus.Extractors.TermFlow`), and what it answers: `ok`
  for `{:ok, pid}`, `monitor_ok` for `{:ok, {pid, monitor_ref}}`.

  Each is a row of `start_api`, which says the argument holding the
  callback module. The rows of `start_api` that are not here are not
  followed: an `enter_loop`, which starts nothing and does not return;
  and `:supervisor_bridge.start_link/2,3` and
  `DynamicSupervisor.start_link/2,3`, with nothing to say why.
  """
  relation start_result_api(mod: symbol, name: symbol, arity: number, result: symbol)

  facts start_result_api: [
          {"GenServer", "start", 2, "ok"},
          {"GenServer", "start", 3, "ok"},
          {"GenServer", "start_link", 2, "ok"},
          {"GenServer", "start_link", 3, "ok"},
          {"GenStage", "start", 2, "ok"},
          {"GenStage", "start", 3, "ok"},
          {"GenStage", "start_link", 2, "ok"},
          {"GenStage", "start_link", 3, "ok"},
          {"GenStateMachine", "start", 2, "ok"},
          {"GenStateMachine", "start", 3, "ok"},
          {"GenStateMachine", "start_link", 2, "ok"},
          {"GenStateMachine", "start_link", 3, "ok"},
          {"Supervisor", "start_link", 2, "ok"},
          {"Supervisor", "start_link", 3, "ok"},
          {":gen_server", "start", 3, "ok"},
          {":gen_server", "start", 4, "ok"},
          {":gen_server", "start_link", 3, "ok"},
          {":gen_server", "start_link", 4, "ok"},
          {":gen_statem", "start", 3, "ok"},
          {":gen_statem", "start", 4, "ok"},
          {":gen_statem", "start_link", 3, "ok"},
          {":gen_statem", "start_link", 4, "ok"},
          {":supervisor", "start_link", 2, "ok"},
          {":supervisor", "start_link", 3, "ok"},
          {":gen_server", "start_monitor", 3, "monitor_ok"},
          {":gen_server", "start_monitor", 4, "monitor_ok"},
          {":gen_statem", "start_monitor", 3, "monitor_ok"},
          {":gen_statem", "start_monitor", 4, "monitor_ok"}
        ]

  @doc """
  Where a start takes the name it registers the process under: the
  argument `arg`, which holds a list of options with a `name:`
  (`opts`) or a `{:local, name}`, `{:global, name}` or
  `{:via, module, key}` tuple (`tuple`). A start with no row takes no
  name.
  """
  relation start_name_api(mod: symbol, name: symbol, arity: number, form: symbol, arg: number)

  facts start_name_api: [
          {"GenServer", "start", 3, "opts", 2},
          {"GenServer", "start_link", 3, "opts", 2},
          {"GenStage", "start", 3, "opts", 2},
          {"GenStage", "start_link", 3, "opts", 2},
          {"GenStateMachine", "start", 3, "opts", 2},
          {"GenStateMachine", "start_link", 3, "opts", 2},
          {"Supervisor", "start_link", 3, "opts", 2},
          {":gen_server", "start", 4, "tuple", 0},
          {":gen_server", "start_link", 4, "tuple", 0},
          {":gen_statem", "start", 4, "tuple", 0},
          {":gen_statem", "start_link", 4, "tuple", 0},
          {":supervisor", "start_link", 3, "tuple", 0},
          {":gen_server", "start_monitor", 4, "tuple", 0},
          {":gen_statem", "start_monitor", 4, "tuple", 0},
          {"Agent", "start", 2, "opts", 1},
          {"Agent", "start", 4, "opts", 3},
          {"Agent", "start_link", 2, "opts", 1},
          {"Agent", "start_link", 4, "opts", 3}
        ]

  @doc """
  A call that starts a process to run a function, beyond the BIFs the
  host resolves itself (`:erlang.spawn/1..4`, `:erlang.spawn_link/1..4`
  and `:erlang.spawn_monitor/1..4`, which are not listed): what runs,
  a closure in argument `arg` (`fun`) or a module, a function and a
  list of arguments from argument `arg` on (`mfa`); and what the call
  answers around the pid: the pid (`pid`), `{:ok, pid}` (`ok`), a
  `%Task{}` (`task`), or nothing the caller can reach the process by
  (`none`: a timer runs its MFA or its fun in a process of its own
  when it fires). `kind` is `agent` for an Agent, a server of
  `Agent.Server`'s callbacks whose state the closures it is handed run
  on, and `spawn` otherwise.

  A start that takes options after what it runs has a row for each
  arity: `Task.Supervisor`'s take them after a closure (one argument
  more) and after an MFA (five arguments).

  A spawn that takes a node first has what runs one argument on. A
  timer's fun handed a list of arguments (`:timer.apply_after/3`) is
  run with its parameters unbound: the table has no column for them.
  """
  relation spawn_api(
             mod: symbol,
             name: symbol,
             arity: number,
             kind: symbol,
             result: symbol,
             runs: symbol,
             arg: number
           )

  facts spawn_api: [
          {"Task", "async", 1, "spawn", "task", "fun", 0},
          {"Task", "async", 3, "spawn", "task", "mfa", 0},
          {"Task", "start", 1, "spawn", "ok", "fun", 0},
          {"Task", "start", 3, "spawn", "ok", "mfa", 0},
          {"Task", "start_link", 1, "spawn", "ok", "fun", 0},
          {"Task", "start_link", 3, "spawn", "ok", "mfa", 0},
          {"Task.Supervisor", "async", 2, "spawn", "task", "fun", 1},
          {"Task.Supervisor", "async", 3, "spawn", "task", "fun", 1},
          {"Task.Supervisor", "async", 4, "spawn", "task", "mfa", 1},
          {"Task.Supervisor", "async", 5, "spawn", "task", "mfa", 1},
          {"Task.Supervisor", "async_nolink", 2, "spawn", "task", "fun", 1},
          {"Task.Supervisor", "async_nolink", 3, "spawn", "task", "fun", 1},
          {"Task.Supervisor", "async_nolink", 4, "spawn", "task", "mfa", 1},
          {"Task.Supervisor", "async_nolink", 5, "spawn", "task", "mfa", 1},
          {"Task.Supervisor", "start_child", 2, "spawn", "ok", "fun", 1},
          {"Task.Supervisor", "start_child", 3, "spawn", "ok", "fun", 1},
          {"Task.Supervisor", "start_child", 4, "spawn", "ok", "mfa", 1},
          {"Task.Supervisor", "start_child", 5, "spawn", "ok", "mfa", 1},
          {":erlang", "spawn_opt", 2, "spawn", "pid", "fun", 0},
          {":erlang", "spawn_opt", 3, "spawn", "pid", "fun", 1},
          {":erlang", "spawn_opt", 4, "spawn", "pid", "mfa", 0},
          {":erlang", "spawn_opt", 5, "spawn", "pid", "mfa", 1},
          {":proc_lib", "spawn", 1, "spawn", "pid", "fun", 0},
          {":proc_lib", "spawn", 2, "spawn", "pid", "fun", 1},
          {":proc_lib", "spawn", 3, "spawn", "pid", "mfa", 0},
          {":proc_lib", "spawn", 4, "spawn", "pid", "mfa", 1},
          {":proc_lib", "spawn_link", 1, "spawn", "pid", "fun", 0},
          {":proc_lib", "spawn_link", 2, "spawn", "pid", "fun", 1},
          {":proc_lib", "spawn_link", 3, "spawn", "pid", "mfa", 0},
          {":proc_lib", "spawn_link", 4, "spawn", "pid", "mfa", 1},
          {":proc_lib", "spawn_opt", 2, "spawn", "pid", "fun", 0},
          {":proc_lib", "spawn_opt", 3, "spawn", "pid", "fun", 1},
          {":proc_lib", "spawn_opt", 4, "spawn", "pid", "mfa", 0},
          {":proc_lib", "spawn_opt", 5, "spawn", "pid", "mfa", 1},
          {":timer", "apply_after", 2, "spawn", "none", "fun", 1},
          {":timer", "apply_after", 3, "spawn", "none", "fun", 1},
          {":timer", "apply_after", 4, "spawn", "none", "mfa", 1},
          {":timer", "apply_interval", 2, "spawn", "none", "fun", 1},
          {":timer", "apply_interval", 3, "spawn", "none", "fun", 1},
          {":timer", "apply_interval", 4, "spawn", "none", "mfa", 1},
          {":timer", "apply_repeatedly", 2, "spawn", "none", "fun", 1},
          {":timer", "apply_repeatedly", 3, "spawn", "none", "fun", 1},
          {":timer", "apply_repeatedly", 4, "spawn", "none", "mfa", 1},
          {"Agent", "start", 1, "agent", "ok", "fun", 0},
          {"Agent", "start", 2, "agent", "ok", "fun", 0},
          {"Agent", "start", 3, "agent", "ok", "mfa", 0},
          {"Agent", "start", 4, "agent", "ok", "mfa", 0},
          {"Agent", "start_link", 1, "agent", "ok", "fun", 0},
          {"Agent", "start_link", 2, "agent", "ok", "fun", 0},
          {"Agent", "start_link", 3, "agent", "ok", "mfa", 0},
          {"Agent", "start_link", 4, "agent", "ok", "mfa", 0}
        ]

  @doc """
  A start through a supervisor that answers the child's pid in
  `{:ok, pid}`: the child spec in its second argument names the module.
  Each is a row of `supervisor_call_api`.
  """
  relation child_start_api(mod: symbol, name: symbol, arity: number)

  facts child_start_api: [
          {"DynamicSupervisor", "start_child", 2},
          {"Supervisor", "start_child", 2}
        ]

  @doc """
  A call that answers `{:ok, _}` or `{:error, _}` and whose answer is
  to be checked (`Argus.Extractors.ErrorHandling`): `ignored` where a
  result dropped in place is reported and so is one lost every way it
  goes on, `lost` where only the second is. Only widely used calls are
  listed: starts, stops, files and sockets, each at every arity it has
  (an Agent started from a module and function, a file read or written
  with options, a connect to a socket address).

  The starts here are a part of `start_api`'s: `start` and `start_link`
  of `GenServer`, `:gen_server`, `Supervisor` and `Agent`, and no
  `gen_statem`, `GenStage` or `DynamicSupervisor` start.
  """
  relation checked_result_api(mod: symbol, name: symbol, arity: number, fate: symbol)

  facts checked_result_api: [
          {"Agent", "start", 1, "ignored"},
          {"Agent", "start", 2, "ignored"},
          {"Agent", "start", 3, "ignored"},
          {"Agent", "start", 4, "ignored"},
          {"Agent", "start_link", 1, "ignored"},
          {"Agent", "start_link", 2, "ignored"},
          {"Agent", "start_link", 3, "ignored"},
          {"Agent", "start_link", 4, "ignored"},
          {"File", "open", 1, "ignored"},
          {"File", "open", 2, "ignored"},
          {"File", "open", 3, "ignored"},
          {"File", "read", 1, "ignored"},
          {"File", "read", 2, "ignored"},
          {"File", "write", 2, "ignored"},
          {"File", "write", 3, "ignored"},
          {"GenServer", "start", 2, "ignored"},
          {"GenServer", "start", 3, "ignored"},
          {"GenServer", "start_link", 2, "ignored"},
          {"GenServer", "start_link", 3, "ignored"},
          {"GenServer", "stop", 1, "ignored"},
          {"GenServer", "stop", 2, "ignored"},
          {"GenServer", "stop", 3, "ignored"},
          {"Supervisor", "start_link", 2, "ignored"},
          {"Supervisor", "start_link", 3, "ignored"},
          {":file", "open", 2, "ignored"},
          {":file", "read_file", 1, "ignored"},
          {":file", "read_file", 2, "ignored"},
          {":file", "write_file", 2, "ignored"},
          {":file", "write_file", 3, "ignored"},
          {":gen_server", "start", 3, "ignored"},
          {":gen_server", "start", 4, "ignored"},
          {":gen_server", "start_link", 3, "ignored"},
          {":gen_server", "start_link", 4, "ignored"},
          {":gen_tcp", "connect", 2, "ignored"},
          {":gen_tcp", "connect", 3, "ignored"},
          {":gen_tcp", "connect", 4, "ignored"},
          {":gen_tcp", "listen", 2, "ignored"},
          {":gen_udp", "open", 1, "ignored"},
          {":gen_udp", "open", 2, "ignored"},
          {"Task.Supervisor", "start_child", 2, "lost"},
          {"Task.Supervisor", "start_child", 3, "lost"},
          {"Task.Supervisor", "start_child", 4, "lost"},
          {"Task.Supervisor", "start_child", 5, "lost"}
        ]

  @doc """
  A module of process and OTP APIs, and the class a failing call into
  it raises, which a guard must take to guard it: a call into a
  process fails with an `exit` (noproc, a timeout, the server's own
  crash), a BIF or an ETS operation with an `error` (badarg). The
  results of calls into these modules are what a consistency rule
  compares across the program. `scope` is `all` where every function
  of the module counts, and `listed` for `:erlang`, which is every BIF
  there is: only its functions in `process_bif` count.
  """
  relation process_api_module(mod: symbol, scope: symbol, raises: symbol)

  facts process_api_module: [
          {"GenServer", "all", "exit"},
          {"Supervisor", "all", "exit"},
          {"DynamicSupervisor", "all", "exit"},
          {"PartitionSupervisor", "all", "exit"},
          {"Task", "all", "exit"},
          {"Task.Supervisor", "all", "exit"},
          {"Agent", "all", "exit"},
          {":gen_server", "all", "exit"},
          {":gen_statem", "all", "exit"},
          {":supervisor", "all", "exit"},
          {"Registry", "all", "error"},
          {"Process", "all", "error"},
          {":erlang", "listed", "error"},
          {":ets", "all", "error"}
        ]

  @doc "A BIF of `:erlang` that is a process API: the process half of the module."
  relation process_bif(name: symbol)

  facts process_bif: [
          {"spawn"},
          {"spawn_link"},
          {"spawn_monitor"},
          {"spawn_opt"},
          {"send"},
          {"send_after"},
          {"start_timer"},
          {"cancel_timer"},
          {"read_timer"},
          {"monitor"},
          {"demonitor"},
          {"link"},
          {"unlink"},
          {"register"},
          {"unregister"},
          {"whereis"},
          {"process_flag"},
          {"exit"}
        ]

  @doc """
  A function name that starts a process in any module: a start
  function of the program's own counts as a process API by its name.
  """
  relation start_function_name(name: symbol)

  facts start_function_name: [{"start_link"}, {"start"}, {"start_child"}]

  @doc """
  A behaviour module whose start function names the child's own module
  among its arguments, so that a child spec starting through it starts
  that module (`{GenServer, :start_link, [Mod, arg, opts]}` starts
  `Mod`): by the form of child spec the supervision walk reads it in,
  a `tuple` spec's start or a `map` spec's.

  `:supervisor` is read in a tuple spec and not in a map spec, with
  nothing to say why.
  """
  relation starting_behaviour(behaviour: symbol, form: symbol)

  facts starting_behaviour: [
          {"GenServer", "tuple"},
          {"Supervisor", "tuple"},
          {"Agent", "tuple"},
          {"Task", "tuple"},
          {":gen_server", "tuple"},
          {":gen_statem", "tuple"},
          {":supervisor", "tuple"},
          {"GenServer", "map"},
          {"Supervisor", "map"},
          {"Agent", "map"},
          {"Task", "map"},
          {":gen_server", "map"},
          {":gen_statem", "map"}
        ]
end
