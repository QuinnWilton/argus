defmodule Argus.Rules.Clientlib.ApiTables do
  @moduledoc """
  The calls into OTP and Elixir that argus knows by name, as facts: which
  call is a synchronous call and where its server and timeout sit, which
  creates atoms, which asks another node.

  Each relation is a table a row can be added to: a package that knows
  another library's calls states them as facts of these relations, and
  the rules that read the tables (`Argus.Rules.Clientlib.ApiCalls`)
  derive its rows as they derive these. Nothing else lists these calls.
  The host code that asks whether a call is a sink (`Argus.Apis`) is
  generated from the facts here when argus is compiled.

  A module is spelled as `inspect/1` spells it (`"GenServer"`,
  `":gen_server"`) and a function by its name, as `remote_call` spells
  both. A position is 0-based, and a column that may hold none says so
  with a union (`optional_arg`: `arg(pos)` or `absent()`).
  """

  use Herbrand.Rules, library: true

  @doc """
  A synchronous call to a process: the argument naming the server
  (`multi_call(nodes, name, request, timeout)` names it second), and
  where its timeout is: an argument, or none, the call of this arity
  waiting a default or for ever (a gen_statem client that leaves the
  timeout out waits for ever).
  """
  relation sync_call_api(
             mod: symbol,
             name: symbol,
             arity: number,
             target: number,
             timeout: timeout_form
           )

  facts sync_call_api: [
          {"GenServer", "call", 2, 0, {:ms, 5000}},
          {":gen_server", "call", 2, 0, {:ms, 5000}},
          {"GenStage", "call", 2, 0, {:ms, 5000}},
          {"Agent", "get", 2, 0, {:ms, 5000}},
          {"Agent", "update", 2, 0, {:ms, 5000}},
          {"Agent", "get_and_update", 2, 0, {:ms, 5000}},
          {"Agent", "get", 4, 0, {:ms, 5000}},
          {"Agent", "update", 4, 0, {:ms, 5000}},
          {"Agent", "get_and_update", 4, 0, {:ms, 5000}},
          {":gen_statem", "call", 2, 0, {:forever}},
          {"GenStateMachine", "call", 2, 0, {:forever}},
          {"GenServer", "multi_call", 2, 0, {:forever}},
          {"GenServer", "multi_call", 3, 1, {:forever}},
          {"GenServer", "multi_call", 4, 1, {:arg, 3}},
          {":gen_server", "multi_call", 2, 0, {:forever}},
          {":gen_server", "multi_call", 3, 1, {:forever}},
          {":gen_server", "multi_call", 4, 1, {:arg, 3}},
          {"GenServer", "call", 3, 0, {:arg, 2}},
          {":gen_server", "call", 3, 0, {:arg, 2}},
          {":gen_statem", "call", 3, 0, {:arg, 2}},
          {"GenStateMachine", "call", 3, 0, {:arg, 2}},
          {"GenStage", "call", 3, 0, {:arg, 2}},
          {"Agent", "get", 3, 0, {:arg, 2}},
          {"Agent", "update", 3, 0, {:arg, 2}},
          {"Agent", "get_and_update", 3, 0, {:arg, 2}},
          {"Agent", "get", 5, 0, {:arg, 4}},
          {"Agent", "update", 5, 0, {:arg, 4}},
          {"Agent", "get_and_update", 5, 0, {:arg, 4}}
        ]

  @doc """
  A synchronous call that returns what the server's `handle_call/3`
  replies: the host follows a value from the reply to the call's result
  (`Argus.Extractors.TermFlow`).

  Each is a row of `sync_call_api`. The rows of that table that are not
  here answer something else: a `gen_statem` call, whose reply is a
  state function's action; an Agent call, which returns what its fun
  does; and a `multi_call`, which answers a list of each node's reply
  beside the nodes that did not answer, and not a reply.
  """
  relation reply_call_api(mod: symbol, name: symbol, arity: number)

  facts reply_call_api: [
          {"GenServer", "call", 2},
          {"GenServer", "call", 3},
          {":gen_server", "call", 2},
          {":gen_server", "call", 3},
          {"GenStage", "call", 2},
          {"GenStage", "call", 3}
        ]

  @doc "A cast to the process its first argument names."
  relation async_cast_api(mod: symbol, name: symbol, arity: number)

  facts async_cast_api: [
          {"GenServer", "cast", 2},
          {":gen_server", "cast", 2},
          {":gen_statem", "cast", 2},
          {"GenStateMachine", "cast", 2},
          {"GenStage", "cast", 2}
        ]

  @doc """
  A request to a `gen_server` sent by a call whose message and target
  the model of requests does not follow: a request sent ahead of its
  answer (`send_request`), a call to the server of that name on several
  nodes (`multi_call`), a cast to them (`abcast`). `kind` is the
  callback it enters: `call` for `handle_call/3`, `cast` for
  `handle_cast/2`.

  `target` is the argument naming the server. One that spells a
  module's name asks that module's server for any clause of the kind;
  any other may be asking any server (`Argus.Rules.Clientlib.Concurrency`,
  `requested`).
  """
  relation opaque_request_api(
             mod: symbol,
             name: symbol,
             arity: number,
             kind: symbol,
             target: number
           )

  facts opaque_request_api: [
          {":gen_server", "send_request", 2, "call", 0},
          {":gen_server", "send_request", 4, "call", 0},
          {":gen_server", "multi_call", 2, "call", 0},
          {":gen_server", "multi_call", 3, "call", 1},
          {":gen_server", "multi_call", 4, "call", 1},
          {"GenServer", "multi_call", 2, "call", 0},
          {"GenServer", "multi_call", 3, "call", 1},
          {"GenServer", "multi_call", 4, "call", 1},
          {":gen_server", "abcast", 2, "cast", 0},
          {":gen_server", "abcast", 3, "cast", 1},
          {"GenServer", "abcast", 2, "cast", 0},
          {"GenServer", "abcast", 3, "cast", 1}
        ]

  @doc """
  A gen_event call to the event manager its first argument names, a
  module atom or not at all: `relation` is `sync_call` for one that
  waits for the handlers and `async_cast` for one that does not.
  """
  relation event_call_api(mod: symbol, name: symbol, arity: number, relation: symbol)

  facts event_call_api: [
          {":gen_event", "sync_notify", 2, "sync_call"},
          {":gen_event", "call", 3, "sync_call"},
          {":gen_event", "call", 4, "sync_call"},
          {":gen_event", "notify", 2, "async_cast"}
        ]

  @doc """
  A call that waits on the supervisor (or the server, for a stop) its
  first argument names: each is a `GenServer.call` into it that names no
  GenServer module. `start_child` waits for the child's `init/1`,
  `terminate_child` for its whole shutdown.
  """
  relation supervisor_call_api(mod: symbol, name: symbol, arity: number)

  facts supervisor_call_api: [
          {"Supervisor", "start_child", 2},
          {"Supervisor", "terminate_child", 2},
          {"Supervisor", "restart_child", 2},
          {"Supervisor", "delete_child", 2},
          {"Supervisor", "which_children", 1},
          {"Supervisor", "count_children", 1},
          {"Supervisor", "stop", 1},
          {"Supervisor", "stop", 2},
          {"Supervisor", "stop", 3},
          {"GenServer", "stop", 1},
          {"GenServer", "stop", 2},
          {"GenServer", "stop", 3},
          {":gen_server", "stop", 1},
          {":gen_server", "stop", 2},
          {":gen_server", "stop", 3},
          {"DynamicSupervisor", "start_child", 2},
          {"DynamicSupervisor", "terminate_child", 2},
          {"DynamicSupervisor", "which_children", 1},
          {"DynamicSupervisor", "count_children", 1},
          {"DynamicSupervisor", "stop", 1},
          {"DynamicSupervisor", "stop", 2},
          {"DynamicSupervisor", "stop", 3},
          {"Task.Supervisor", "start_child", 2},
          {"Task.Supervisor", "start_child", 3},
          {"Task.Supervisor", "start_child", 4},
          {"Task.Supervisor", "start_child", 5},
          {"Task.Supervisor", "async", 2},
          {"Task.Supervisor", "async", 3},
          {"Task.Supervisor", "async", 4},
          {"Task.Supervisor", "async", 5},
          {"Task.Supervisor", "async_nolink", 2},
          {"Task.Supervisor", "async_nolink", 3},
          {"Task.Supervisor", "async_nolink", 4},
          {"Task.Supervisor", "async_nolink", 5},
          {"Task.Supervisor", "terminate_child", 2},
          {"Task.Supervisor", "children", 1},
          {"PartitionSupervisor", "which_children", 1},
          {"PartitionSupervisor", "count_children", 1},
          {"PartitionSupervisor", "stop", 1},
          {"PartitionSupervisor", "stop", 2},
          {"PartitionSupervisor", "stop", 3}
        ]

  @doc "A call that makes an atom of text: its risk is how many texts may reach it."
  relation atom_creation_api(mod: symbol, name: symbol, arity: number)

  facts atom_creation_api: [
          {"String", "to_atom", 1},
          {":erlang", "binary_to_atom", 1},
          {":erlang", "binary_to_atom", 2},
          {":erlang", "list_to_atom", 1}
        ]

  @doc """
  A call that decodes the external term format its first argument
  holds. `safety` is `unsafe`, `validated` for a decoder that refuses
  what would run, or `options` when the options at argument 1 say
  (`:safe`). A call of a row of every arity is spelled without one.
  """
  relation deserialization_api(mod: symbol, name: symbol, arity: arities, safety: symbol)

  facts deserialization_api: [
          {":erlang", "binary_to_term", {:arity, 1}, "unsafe"},
          {":erlang", "binary_to_term", {:arity, 2}, "options"},
          {"Plug.Crypto", "non_executable_binary_to_term", {:any_arity}, "validated"},
          {"Plug.Crypto", "safe_binary_to_term", {:any_arity}, "validated"},
          {"Ash.Helpers", "non_executable_binary_to_term", {:any_arity}, "validated"}
        ]

  @doc """
  A decoder whose allocation the host bounds before it decodes
  (`Argus.Extractors.EtfAllocation`), at each arity the function has.

  Every call here is a row of `deserialization_api`. That table names
  a validated decoder at every arity, and this one at the two arities
  the function has: the bound is read from an argument, so the arity
  is part of what is asked.
  """
  relation allocation_decoder_api(mod: symbol, name: symbol, arity: number)

  facts allocation_decoder_api: [
          {":erlang", "binary_to_term", 1},
          {":erlang", "binary_to_term", 2},
          {"Plug.Crypto", "non_executable_binary_to_term", 1},
          {"Plug.Crypto", "non_executable_binary_to_term", 2},
          {"Plug.Crypto", "safe_binary_to_term", 1},
          {"Plug.Crypto", "safe_binary_to_term", 2},
          {"Ash.Helpers", "non_executable_binary_to_term", 1},
          {"Ash.Helpers", "non_executable_binary_to_term", 2}
        ]

  @doc """
  One-shot decompression: the whole output of an input with no bound on
  its size, with the compressed data's position (`inflate(Z, Data)`
  takes it second). The streaming forms that hand back a bounded chunk
  (`safeInflate/2`, `inflateChunk/1,2`) are the fix and no sink.
  """
  relation decompression_api(mod: symbol, name: symbol, arity: number, data: number)

  facts decompression_api: [
          {":zlib", "gunzip", 1, 0},
          {":zlib", "unzip", 1, 0},
          {":zlib", "uncompress", 1, 0},
          {":zlib", "inflate", 2, 1},
          {":zlib", "inflate", 3, 1}
        ]

  @doc """
  A call that runs its first argument as code. `unless` names what
  makes one harmless: nothing (`always`); a literal template
  (`literal_source`: template bindings do not become source code);
  literal code (`literal_code`: text the program spells holds no
  caller's, and is no template either); a
  command that is literal text all through (`literal_command`: a shell
  parses it as code, but a literal one holds no caller's text); or a
  program its arguments cannot turn into code (`static_command`, which
  host code decides: `Argus.Extractor.Commands`).

  Evaluating a quoted AST runs it as `eval_string` runs a string, and
  compiling one loads the modules it defines, running their module-level
  expressions. `erl_eval` is Erlang's own evaluator.
  """
  relation code_execution_api(mod: symbol, name: symbol, arity: number, unless: symbol)

  facts code_execution_api: [
          {"Code", "eval_string", 1, "literal_code"},
          {"Code", "eval_string", 2, "literal_code"},
          {"Code", "eval_string", 3, "literal_code"},
          {"Code", "compile_string", 1, "literal_code"},
          {"Code", "compile_string", 2, "literal_code"},
          {"Code", "eval_quoted", 1, "always"},
          {"Code", "eval_quoted", 2, "always"},
          {"Code", "eval_quoted", 3, "always"},
          {"Code", "eval_quoted_with_env", 3, "always"},
          {"Code", "eval_quoted_with_env", 4, "always"},
          {"Code", "compile_quoted", 1, "always"},
          {"Code", "compile_quoted", 2, "always"},
          {":erl_eval", "exprs", 2, "always"},
          {":erl_eval", "exprs", 3, "always"},
          {":erl_eval", "exprs", 4, "always"},
          {":erl_eval", "expr", 2, "always"},
          {":erl_eval", "expr", 3, "always"},
          {":erl_eval", "expr", 4, "always"},
          {":erl_eval", "expr", 5, "always"},
          {"EEx", "eval_string", 1, "literal_source"},
          {"EEx", "eval_string", 2, "literal_source"},
          {"EEx", "eval_string", 3, "literal_source"},
          {"EEx", "compile_string", 1, "literal_source"},
          {"EEx", "compile_string", 2, "literal_source"},
          {":os", "cmd", 1, "literal_command"},
          {":os", "cmd", 2, "literal_command"},
          {"System", "shell", 1, "literal_command"},
          {"System", "shell", 2, "literal_command"},
          {"System", "cmd", 2, "static_command"},
          {"System", "cmd", 3, "static_command"}
        ]

  @doc "A registration of the name its first argument holds with `:global`."
  relation global_register_api(mod: symbol, name: symbol, arity: number)

  facts global_register_api: [
          {":global", "register_name", 2},
          {":global", "register_name", 3}
        ]

  @doc """
  A `:global` operation: its retries and its node list, each the
  argument holding it or what the call of this arity fixes it to. A lock
  call that leaves out its node list takes the lock on every known node,
  so it fixes `cluster`; a name lookup and a send take no node list.
  """
  relation global_operation_api(
             mod: symbol,
             name: symbol,
             arity: number,
             operation: symbol,
             retries: arg_or_fixed,
             nodes: arg_or_fixed
           )

  facts global_operation_api: [
          {":global", "set_lock", 1, "set_lock", {:fixed, "infinity"}, {:fixed, "cluster"}},
          {":global", "set_lock", 2, "set_lock", {:fixed, "infinity"}, {:arg, 1}},
          {":global", "set_lock", 3, "set_lock", {:arg, 2}, {:arg, 1}},
          {":global", "del_lock", 1, "del_lock", {:fixed, "0"}, {:fixed, "cluster"}},
          {":global", "del_lock", 2, "del_lock", {:fixed, "0"}, {:arg, 1}},
          {":global", "trans", 2, "trans", {:fixed, "infinity"}, {:fixed, "cluster"}},
          {":global", "trans", 3, "trans", {:fixed, "infinity"}, {:arg, 2}},
          {":global", "trans", 4, "trans", {:arg, 3}, {:arg, 2}},
          {":global", "whereis_name", 1, "whereis_name", {:fixed, "0"}, {:absent}},
          {":global", "send", 2, "send", {:fixed, "0"}, {:absent}}
        ]

  @doc """
  A remote call that waits for an answer. `timeout` is where its timeout
  is: an argument; none, where the arity leaves it out and the call
  waits for ever; or an argument in one of the call's two forms
  (`rpc:multicall/4`).
  `target` says how the remote function is named: by a module at an
  argument and a function after it (`mfa_at`); by a fun; by nothing the
  site holds (`dynamic`: a yield or receive_response collects what an
  earlier request asked); or by which of its two forms the call is
  (`either_form`).

  `rpc:multicall(M, F, A)` and `multicall(Nodes, M, F, A)` wait for
  ever; `multicall(M, F, A, Timeout)` is the other arity 4, told apart
  by what its arguments hold. erpc's default timeout is infinity too.
  `nb_yield(Key)` and `wait_response(ReqId)` do not wait, and are not
  here.

  The host follows the result of each to how the caller treats it
  (`rpc_result`: compared with `:badrpc`, tested as a boolean, matched,
  kept), and takes it for no answer of the callee to test
  (`result_tested`).
  """
  relation rpc_api(
             mod: symbol,
             name: symbol,
             arity: number,
             variant: symbol,
             timeout: timeout_form,
             target: rpc_names
           )

  facts rpc_api: [
          {":rpc", "call", 4, "rpc", {:forever}, {:mfa_at, 1}},
          {":rpc", "call", 5, "rpc", {:arg, 4}, {:mfa_at, 1}},
          {":rpc", "block_call", 4, "block_call", {:forever}, {:mfa_at, 1}},
          {":rpc", "block_call", 5, "block_call", {:arg, 4}, {:mfa_at, 1}},
          {":rpc", "multicall", 3, "multicall", {:forever}, {:mfa_at, 0}},
          {":rpc", "multicall", 4, "multicall", {:unless_nodes, 3}, {:either_form}},
          {":rpc", "multicall", 5, "multicall", {:arg, 4}, {:mfa_at, 1}},
          {":rpc", "yield", 1, "yield", {:forever}, {:dynamic}},
          {":rpc", "nb_yield", 2, "nb_yield", {:arg, 1}, {:dynamic}},
          {":erpc", "call", 2, "erpc", {:forever}, {:fun}},
          {":erpc", "call", 3, "erpc", {:arg, 2}, {:fun}},
          {":erpc", "call", 4, "erpc", {:forever}, {:mfa_at, 1}},
          {":erpc", "call", 5, "erpc", {:arg, 4}, {:mfa_at, 1}},
          {":erpc", "multicall", 2, "erpc_multicall", {:forever}, {:fun}},
          {":erpc", "multicall", 3, "erpc_multicall", {:arg, 2}, {:fun}},
          {":erpc", "multicall", 4, "erpc_multicall", {:forever}, {:mfa_at, 1}},
          {":erpc", "multicall", 5, "erpc_multicall", {:arg, 4}, {:mfa_at, 1}},
          {":erpc", "receive_response", 1, "erpc_receive", {:forever}, {:dynamic}},
          {":erpc", "receive_response", 2, "erpc_receive", {:arg, 1}, {:dynamic}},
          {":erpc", "receive_response", 3, "erpc_receive", {:arg, 1}, {:dynamic}}
        ]

  @doc """
  An rpc whose module, function and argument list are three arguments in
  a row from `mod_arg`: the forms a wrapper hands its own parameters on
  to (`rpc_mfa_param`).
  """
  relation rpc_forward_api(mod: symbol, name: symbol, arity: number, mod_arg: number)

  facts rpc_forward_api: [
          {":rpc", "call", 4, 1},
          {":rpc", "call", 5, 1},
          {":rpc", "block_call", 4, 1},
          {":rpc", "block_call", 5, 1},
          {":rpc", "multicall", 3, 0},
          {":rpc", "multicall", 5, 1},
          {":erpc", "call", 4, 1},
          {":erpc", "call", 5, 1},
          {":erpc", "multicall", 4, 1},
          {":erpc", "multicall", 5, 1}
        ]

  @doc """
  A call that asks another node. Elixir compiles `Node.spawn/2..5` and
  `Node.spawn_link/2,4` to the `:erlang` spawns that take a node, and
  `Node.list/0,1` to `:erlang.nodes`, which asks no other node. A spawn
  on another node waits for that node's reply, with no timeout.
  """
  relation node_operation_api(mod: symbol, name: symbol, arity: number)

  facts node_operation_api: [
          {"Node", "connect", 1},
          {"Node", "disconnect", 1},
          {":erlang", "spawn", 2},
          {":erlang", "spawn", 4},
          {":erlang", "spawn_link", 2},
          {":erlang", "spawn_link", 4},
          {":erlang", "spawn_monitor", 2},
          {":erlang", "spawn_monitor", 4},
          {":erlang", "spawn_opt", 3},
          {":erlang", "spawn_opt", 5},
          {"Node", "ping", 1},
          {"Node", "monitor", 2},
          {"Node", "monitor", 3},
          {":net_kernel", "connect_node", 1},
          {":net_kernel", "monitor_nodes", 1},
          {":net_kernel", "monitor_nodes", 2}
        ]

  @doc """
  An operation of a distributed store, at every arity. The store is
  Mnesia alone: a DETS table is a file on the node that opened it, so
  nothing a DETS call waits on is a peer.
  """
  relation store_operation_api(store: symbol, mod: symbol, name: symbol)

  facts store_operation_api: [
          {"mnesia", ":mnesia", "read"},
          {"mnesia", ":mnesia", "write"},
          {"mnesia", ":mnesia", "delete"},
          {"mnesia", ":mnesia", "delete_object"},
          {"mnesia", ":mnesia", "first"},
          {"mnesia", ":mnesia", "next"},
          {"mnesia", ":mnesia", "last"},
          {"mnesia", ":mnesia", "prev"},
          {"mnesia", ":mnesia", "match_object"},
          {"mnesia", ":mnesia", "select"},
          {"mnesia", ":mnesia", "index_read"},
          {"mnesia", ":mnesia", "dirty_read"},
          {"mnesia", ":mnesia", "dirty_write"},
          {"mnesia", ":mnesia", "dirty_delete"},
          {"mnesia", ":mnesia", "dirty_first"},
          {"mnesia", ":mnesia", "dirty_next"},
          {"mnesia", ":mnesia", "dirty_last"},
          {"mnesia", ":mnesia", "dirty_match_object"},
          {"mnesia", ":mnesia", "dirty_index_read"},
          {"mnesia", ":mnesia", "transaction"},
          {"mnesia", ":mnesia", "activity"},
          {"mnesia", ":mnesia", "sync_transaction"},
          {"mnesia", ":mnesia", "async_dirty"},
          {"mnesia", ":mnesia", "sync_dirty"},
          {"mnesia", ":mnesia", "create_table"},
          {"mnesia", ":mnesia", "delete_table"},
          {"mnesia", ":mnesia", "add_table_index"},
          {"mnesia", ":mnesia", "add_table_copy"},
          {"mnesia", ":mnesia", "change_table_copy_type"}
        ]

  @doc """
  A higher-order call that runs the fun at argument `fun` on each
  element of the collection at argument `collection`, the element as the
  fun's first parameter: a function it is handed by name
  (`Enum.each(urls, &:httpc.request/1)`) is called there, once for each
  element.
  """
  relation element_call_api(
             mod: symbol,
             name: symbol,
             arity: number,
             collection: number,
             fun: number
           )

  facts element_call_api: [
          {"Enum", "map", 2, 0, 1},
          {"Enum", "flat_map", 2, 0, 1},
          {"Enum", "each", 2, 0, 1},
          {"Enum", "filter", 2, 0, 1},
          {"Enum", "reject", 2, 0, 1},
          {"Enum", "find", 2, 0, 1},
          {"Enum", "find", 3, 0, 2},
          {"Enum", "group_by", 2, 0, 1},
          {"Enum", "group_by", 3, 0, 1},
          {"Enum", "sort_by", 2, 0, 1},
          {"Enum", "sort_by", 3, 0, 1},
          {"Enum", "uniq_by", 2, 0, 1},
          {"Enum", "reduce", 3, 0, 2},
          {"Enum", "into", 3, 0, 2},
          {"Enum", "map_join", 3, 0, 2},
          {"Enum", "map_join", 2, 0, 1},
          {"Enum", "reduce", 2, 0, 1},
          {"Map", "new", 2, 0, 1},
          {":lists", "map", 2, 1, 0},
          {":lists", "foreach", 2, 1, 0},
          {":lists", "filter", 2, 1, 0},
          {":lists", "flatmap", 2, 1, 0},
          {":lists", "foldl", 3, 2, 0},
          {":lists", "foldr", 3, 2, 0}
        ]

  # ── Calls that act on a process ───────────────────────────────────

  @doc """
  A call that sets a flag of the calling process: the flag is its first
  argument and the value its second.
  """
  relation process_flag_api(mod: symbol, name: symbol, arity: number)

  facts process_flag_api: [{"Process", "flag", 2}, {":erlang", "process_flag", 2}]

  @doc """
  A call that sends an exit signal: the argument naming the process it
  is sent to, and the one holding the reason. A call with no target
  argument exits the calling process itself, and its reason is the
  exit's own and is not read.
  """
  relation exit_api(
             mod: symbol,
             name: symbol,
             arity: number,
             target: process_arg,
             reason: optional_arg
           )

  facts exit_api: [
          {"Process", "exit", 2, {:arg, 0}, {:arg, 1}},
          {":erlang", "exit", 2, {:arg, 0}, {:arg, 1}},
          {":erlang", "exit", 3, {:arg, 0}, {:arg, 1}},
          {":erlang", "exit", 1, {:self}, {:absent}}
        ]

  @doc """
  A call that takes a monitor: the argument naming what is monitored,
  and the one saying what kind of thing that is (`:process`, `:port`,
  `:time_offset`), absent where the call monitors a process and nothing
  else; and the argument holding its options, absent where the call
  takes none.

  The options change what the monitor is, so a walk that follows a
  monitor reads them (`Argus.Extractors.Monitor`, `monitor_option`):
  `{:tag, t}` names the message its end arrives as, `{t, ref, type,
  object, reason}` in place of `{:DOWN, …}`, and `{:alias, :reply_demonitor}`
  ends the monitor when a reply sent to the alias is received.
  """
  relation monitor_api(
             mod: symbol,
             name: symbol,
             arity: number,
             target: number,
             type: optional_arg,
             options: optional_arg
           )

  facts monitor_api: [
          {"Process", "monitor", 1, 0, {:absent}, {:absent}},
          {"Process", "monitor", 2, 0, {:absent}, {:arg, 1}},
          {":erlang", "monitor", 2, 1, {:arg, 0}, {:absent}},
          {":erlang", "monitor", 3, 1, {:arg, 0}, {:arg, 2}}
        ]

  @doc "A call that links the calling process to the one its first argument names."
  relation link_api(mod: symbol, name: symbol, arity: number)

  facts link_api: [{"Process", "link", 1}, {":erlang", "link", 1}, {":erlang", "link", 2}]

  @doc """
  A start of a behaviour, or an `enter_loop` that turns the running
  process into one: the behaviour, as a module that declares it would
  name it, and the argument holding the callback module. The
  behaviour's machinery calls that module's callbacks whether or not it
  declares the behaviour. `Supervisor.start_link/2` and
  `DynamicSupervisor.start_link/2` count only when the argument is a
  module, not a child list or options.
  """
  relation start_api(
             mod: symbol,
             name: symbol,
             arity: number,
             behaviour: symbol,
             callback: number
           )

  facts start_api: [
          {":gen_server", "start", 3, ":gen_server", 0},
          {":gen_server", "start", 4, ":gen_server", 1},
          {":gen_server", "start_link", 3, ":gen_server", 0},
          {":gen_server", "start_link", 4, ":gen_server", 1},
          {":gen_server", "start_monitor", 3, ":gen_server", 0},
          {":gen_server", "start_monitor", 4, ":gen_server", 1},
          {":gen_server", "enter_loop", 3, ":gen_server", 0},
          {":gen_server", "enter_loop", 4, ":gen_server", 0},
          {":gen_server", "enter_loop", 5, ":gen_server", 0},
          {":gen_statem", "start", 3, ":gen_statem", 0},
          {":gen_statem", "start", 4, ":gen_statem", 1},
          {":gen_statem", "start_link", 3, ":gen_statem", 0},
          {":gen_statem", "start_link", 4, ":gen_statem", 1},
          {":gen_statem", "start_monitor", 3, ":gen_statem", 0},
          {":gen_statem", "start_monitor", 4, ":gen_statem", 1},
          {":gen_statem", "enter_loop", 4, ":gen_statem", 0},
          {":gen_statem", "enter_loop", 5, ":gen_statem", 0},
          {":gen_statem", "enter_loop", 6, ":gen_statem", 0},
          {":supervisor", "start_link", 2, ":supervisor", 0},
          {":supervisor", "start_link", 3, ":supervisor", 1},
          {":supervisor_bridge", "start_link", 2, ":supervisor_bridge", 0},
          {":supervisor_bridge", "start_link", 3, ":supervisor_bridge", 1},
          {"GenServer", "start", 2, "GenServer", 0},
          {"GenServer", "start", 3, "GenServer", 0},
          {"GenServer", "start_link", 2, "GenServer", 0},
          {"GenServer", "start_link", 3, "GenServer", 0},
          {"GenStateMachine", "start", 2, "GenStateMachine", 0},
          {"GenStateMachine", "start", 3, "GenStateMachine", 0},
          {"GenStateMachine", "start_link", 2, "GenStateMachine", 0},
          {"GenStateMachine", "start_link", 3, "GenStateMachine", 0},
          {"GenStage", "start", 2, "GenStage", 0},
          {"GenStage", "start", 3, "GenStage", 0},
          {"GenStage", "start_link", 2, "GenStage", 0},
          {"GenStage", "start_link", 3, "GenStage", 0},
          {"Supervisor", "start_link", 2, "Supervisor", 0},
          {"Supervisor", "start_link", 3, "Supervisor", 0},
          {"DynamicSupervisor", "start_link", 2, "DynamicSupervisor", 0},
          {"DynamicSupervisor", "start_link", 3, "DynamicSupervisor", 0}
        ]

  @doc """
  `gen:start/5,6`, the start under a behaviour's own: the behaviour is
  its first argument, where that is one of `gen_start_behaviour`, and
  the callback module the argument named here. A `proc_lib` start names
  a function to run, not a behaviour, and is none.
  """
  relation gen_start_api(mod: symbol, name: symbol, arity: number, callback: number)

  facts gen_start_api: [{":gen", "start", 5, 2}, {":gen", "start", 6, 3}]

  @doc "The behaviours whose start `gen:start/5,6` is."
  relation gen_start_behaviour(behaviour: symbol)

  facts gen_start_behaviour: [{":gen_server"}, {":gen_statem"}]
end
