# The forms of a call that argus does not see as their table's
# (test/clientlib/api_forms_test.exs, `Argus.Test.ApiForms`), by reason.
# A form listed here must still disagree: the test fails when it stops,
# and the line is then removed. A form is spelled as the test's failure
# spells it: its table's relation, then the call.
[
  %{
    reason:
      "By design: this arity of the start takes no name or options argument for the " <>
        "table to read.",
    forms: [
      "name_site_api: :gen_event.start/0",
      "name_site_api: :gen_event.start_link/0",
      "name_site_api: :gen_server.start/3",
      "name_site_api: :gen_server.start_link/3",
      "name_site_api: :gen_statem.start/3",
      "name_site_api: :gen_statem.start_link/3",
      "name_site_api: :supervisor.start_link/2",
      "name_site_api: Agent.start/1",
      "name_site_api: DynamicSupervisor.start_link/2",
      "name_site_api: Agent.start/3",
      "name_site_api: Agent.start_link/1",
      "name_site_api: Agent.start_link/3",
      "name_site_api: GenServer.start/2",
      "name_site_api: GenServer.start_link/2",
      "start_name_api: :gen_server.start/3",
      "start_name_api: :gen_server.start_link/3",
      "start_name_api: :gen_server.start_monitor/3",
      "start_name_api: :gen_statem.start/3",
      "start_name_api: :gen_statem.start_link/3",
      "start_name_api: :gen_statem.start_monitor/3",
      "start_name_api: :supervisor.start_link/2",
      "start_name_api: Agent.start/1",
      "start_name_api: Agent.start/3",
      "start_name_api: Agent.start_link/1",
      "start_name_api: Agent.start_link/3",
      "start_name_api: GenServer.start/2",
      "start_name_api: GenServer.start_link/2",
      "start_name_api: GenStage.start/2",
      "start_name_api: GenStage.start_link/2"
    ]
  },
  %{
    reason:
      "By design: this arity takes no device or socket, and writes to or reads from " <>
        "the group leader.",
    forms: [
      "handle_use_api: :io.format/1",
      "handle_use_api: :io.format/2",
      "handle_use_api: :io.fwrite/1",
      "handle_use_api: :io.fwrite/2",
      "handle_use_api: :io.get_line/1",
      "handle_use_api: :io.put_chars/1",
      "handle_use_api: IO.binread/1",
      "handle_use_api: IO.binwrite/1",
      "handle_use_api: IO.gets/1",
      "handle_use_api: IO.inspect/3",
      "handle_use_api: IO.puts/1",
      "handle_use_api: IO.read/1",
      "handle_use_api: IO.write/1"
    ]
  },
  %{
    reason:
      "By design: this arity says how the socket is closed, and may hand it to another " <>
        "process, which the owner's exit does not release.",
    forms: ["released_at_exit: :ssl.close/2"]
  },
  %{
    reason: "By design: this arity names no key, and reads every entry.",
    forms: [
      "config_read_api: :erlang.get/0",
      "config_read_api: :os.getenv/0",
      "config_read_api: :persistent_term.get/0",
      "config_read_api: Process.get/0",
      "config_read_api: System.get_env/0",
      "dictionary_api: :erlang.get/0",
      "dictionary_api: Process.get/0"
    ]
  },
  %{
    reason:
      "By design: this arity takes the whole configuration as one list, in which a fun " <>
        "is no argument of the call for the table to read.",
    forms: [
      "fun_sink: :application.set_env/1",
      "fun_sink: :application.set_env/2"
    ]
  },
  %{
    reason: "By design: this arity names no node.",
    forms: [
      "node_operation_api: :erlang.spawn/1",
      "node_operation_api: :erlang.spawn/3",
      "node_operation_api: :erlang.spawn_link/1",
      "node_operation_api: :erlang.spawn_link/3",
      "node_operation_api: :erlang.spawn_monitor/1",
      "node_operation_api: :erlang.spawn_monitor/3",
      "node_operation_api: :erlang.spawn_opt/2",
      "node_operation_api: :erlang.spawn_opt/4"
    ]
  },
  %{
    reason:
      "By design: this arity takes a fun, not the module and function the table " <>
        "reads.",
    forms: [
      "rpc_forward_api: :erpc.call/2",
      "rpc_forward_api: :erpc.call/3",
      "rpc_forward_api: :erpc.multicall/2",
      "rpc_forward_api: :erpc.multicall/3"
    ]
  },
  %{
    reason:
      "By design: `:rpc.nb_yield/1` does not wait, and answers at once whether the " <>
        "reply has come.",
    forms: ["rpc_api: :rpc.nb_yield/1"]
  },
  %{
    reason:
      "By design: this arity holds the module first or after a list of nodes, by what " <>
        "its first argument is, and the table names one position.",
    forms: ["rpc_forward_api: :rpc.multicall/4"]
  },
  %{
    reason:
      "By design: where this arity's first argument is a callback module, the one " <>
        "form the table's reader follows, its second is the init argument and holds " <>
        "no name.",
    forms: ["start_name_api: Supervisor.start_link/2"]
  },
  %{
    reason: "By design: this arity takes no fun.",
    forms: [
      "element_call_api: Enum.into/2",
      "element_call_api: Map.new/0",
      "element_call_api: Map.new/1",
      "fun_result_api: Enum.into/2",
      "fun_result_api: Map.new/0",
      "fun_result_api: Map.new/1",
      "selection_api: :lists.sort/1",
      "selection_api: Enum.sort/1"
    ]
  },
  %{
    reason:
      "By design: this arity sets a flag of the process its first argument names, not " <>
        "of the caller, and the flag is its second argument.",
    forms: [
      "process_flag_api: :erlang.process_flag/3",
      "process_flag_api: Process.flag/3"
    ]
  },
  %{
    reason: "By design: this arity takes options alone, and no callback module.",
    forms: ["start_api: DynamicSupervisor.start_link/1"]
  },
  %{
    reason:
      "By design: this arity takes one list of lists, not the two collections the " <>
        "table names.",
    forms: [
      "list_append_api: :lists.append/1",
      "option_merge_api: :lists.append/1",
      "option_merge_api: Enum.concat/1"
    ]
  },
  %{
    reason:
      "By design: `node/0` reads the local node's name, and is the arity that is not " <>
        "pure.",
    forms: [
      "pure_arity: :erlang.node/0",
      "pure_arity: Kernel.node/0"
    ]
  },
  %{
    reason:
      "By design: this arity hands the device to a fun, closes it, and answers the " <>
        "fun's result, not a handle.",
    forms: [
      "handle_open_api: File.open/3",
      "handle_open_api: File.open!/3"
    ]
  },
  %{
    reason:
      "By design: `:socket.connect/3` and `:socket.listen/2` act on a socket already " <>
        "open and answer `:ok`, where the `:gen_tcp` calls of those names open one.",
    forms: [
      "handle_open_api: :socket.connect/3",
      "handle_open_api: :socket.listen/2"
    ]
  },
  %{
    reason: "By design: this arity's first argument is a file name, not a handle.",
    forms: ["handle_use_api: :file.sendfile/2"]
  },
  %{
    reason: "By design: `:ets.delete/2` deletes a key's rows and leaves the table.",
    forms: ["release_api: :ets.delete/2"]
  },
  %{
    reason: "By design: this arity takes no resolver.",
    forms: [
      "resolver_registration_api: :global.re_register_name/2",
      "resolver_registration_api: :global.register_name/2"
    ]
  },
  %{
    reason: "By design: this arity names no process, and collects the caller's own heap.",
    forms: ["process_probe_api: :erlang.garbage_collect/0"]
  },
  %{
    reason:
      "By design: this arity sets a group leader and answers `true`, not a pid, a " <>
        "port, a reference or a node.",
    forms: [
      "never_nil_call_api: :erlang.group_leader/2",
      "never_nil_call_api: Process.group_leader/2"
    ]
  },
  %{
    reason:
      "By design: `:erlang.exit/1` raises in the caller, and its failure is the state " <>
        "of nothing else.",
    forms: ["boundary_call_api: :erlang.exit/1"]
  },
  %{
    reason:
      "By design: Elixir's `Supervisor.start_child/2` builds the child spec in the " <>
        "caller, so its failure may be the caller's own.",
    forms: ["boundary_call_api: Supervisor.start_child/2"]
  },
  %{
    reason:
      "By design: the result of this arity is made of what its fun returns, which " <>
        "`fun_result_api` says, and carries no argument's data.",
    forms: [
      "propagator_api: Enum.map_join/2",
      "propagator_api: Map.new/2"
    ]
  },
  %{
    reason: "By design: this arity takes no argument.",
    forms: [
      "propagator_api: Map.new/0"
    ]
  },
  %{
    reason: "By design: this arity takes no offset or step.",
    forms: [
      "counted_call_literal: :lists.enumerate/1",
      "counted_call_literal: Enum.with_index/1",
      "counted_call_literal: Stream.with_index/1"
    ]
  },
  %{
    reason:
      "By design: this arity takes a fun that maps each escape, so its result is no " <>
        "function of data alone.",
    forms: ["bounded_call_api: Macro.unescape_string/2"]
  },
  %{
    reason: "By design: this arity sends an exit signal to another process and returns.",
    forms: [
      "raising_call: :erlang.exit/2",
      "raising_call: :erlang.exit/3"
    ]
  },
  %{
    reason: "By design: this arity takes no options.",
    forms: ["tls_api: :ssl.handshake/1"]
  },
  %{
    reason:
      "By design: this arity is the protocol's own `inspect/2` of the term, not where " <>
        "a derived implementation hands over the fields it keeps.",
    forms: [
      "inspect_renderer_api: Inspect.Any.inspect/2",
      "inspect_renderer_api: Inspect.Map.inspect/2"
    ]
  },
  %{
    reason:
      "By design: `:file.read/2` and `:file.write/2` act on an open device, where " <>
        "`File.read/2` and `File.write/2` name a path.",
    forms: [
      "checked_result_api: :file.read/2",
      "checked_result_api: :file.write/2"
    ]
  },
  %{
    reason: "By design: a stop answers `:ok` or exits, and has no `{:error, _}` to drop.",
    forms: [
      "checked_result_api: :gen_server.stop/1",
      "checked_result_api: :gen_server.stop/3",
      "checked_result_api: Agent.stop/1",
      "checked_result_api: Agent.stop/2",
      "checked_result_api: Agent.stop/3",
      "checked_result_api: Supervisor.stop/1",
      "checked_result_api: Supervisor.stop/2",
      "checked_result_api: Supervisor.stop/3"
    ]
  },
  %{
    reason:
      "An arity the module exports that the table does not list, and that does what " <>
        "the table says at other argument positions (a node first, a closure in place " <>
        "of a module and function, options or a timeout last). Read as an omission; " <>
        "not a row yet, because each row changes what an analysis follows and is " <>
        "added with a fixture that shows it.",
    forms: [
      "rpc_forward_api: :rpc.multicall/3",
      "start_result_api: Supervisor.start_link/2",
      "node_operation_api: Node.monitor/3",
      "element_call_api: Enum.find/3",
      "element_call_api: Enum.group_by/3",
      "element_call_api: Enum.sort_by/3",
      "exit_api: :erlang.exit/3",
      "link_api: :erlang.link/2",
      "file_read_api: :file.read_file/2",
      "file_read_api: File.read/2",
      "file_read_api: File.read!/2",
      "path_argument_api: File.read/2",
      "path_argument_api: File.read!/2",
      "handle_open_api: :gen_tcp.connect/2",
      "handle_open_api: :socket.open/1",
      "handle_use_api: :socket.getopt/3",
      "handle_use_api: :socket.setopt/4",
      "release_api: :file.delete/2",
      "never_nil_call_api: :erlang.node/1",
      "boundary_call_api: :erlang.exit/3",
      "boundary_call_api: :erlang.link/2",
      "propagator_api: :lists.zip/3",
      "propagator_api: Kernel.struct/1",
      "propagator_api: Kernel.struct!/1",
      "propagator_api: Keyword.merge/3",
      "fun_result_api: Enum.group_by/3",
      "bounded_call_api: :erlang.binary_to_list/3",
      "digest_encoding_api: :base64.decode/2",
      "digest_encoding_api: :base64.encode/2",
      "socket_option_api: :gen_tcp.connect/2",
      "socket_wait_api: :gen_tcp.connect/2",
      "spawn_api: :erlang.spawn_opt/3",
      "spawn_api: :erlang.spawn_opt/5",
      "spawn_api: :proc_lib.spawn/2",
      "spawn_api: :proc_lib.spawn/4",
      "spawn_api: :proc_lib.spawn_link/2",
      "spawn_api: :proc_lib.spawn_link/4",
      "spawn_api: :proc_lib.spawn_opt/2",
      "spawn_api: :proc_lib.spawn_opt/3",
      "spawn_api: :proc_lib.spawn_opt/5",
      "spawn_api: :timer.apply_after/2",
      "spawn_api: :timer.apply_after/3",
      "spawn_api: :timer.apply_interval/2",
      "spawn_api: :timer.apply_interval/3",
      "spawn_api: :timer.apply_repeatedly/2",
      "spawn_api: :timer.apply_repeatedly/3",
      "option_merge_api: Keyword.merge/3",
      "option_merge_api: Map.merge/3"
    ]
  },
  %{
    reason:
      "A call the table lists under one module, exported by another module the " <>
        "table lists a like call under, where the two do the same. Read as an " <>
        "omission; not a row yet, for the reason above.",
    forms: [
      "supervisor_call_api: PartitionSupervisor.stop/1",
      "supervisor_call_api: PartitionSupervisor.stop/2",
      "supervisor_call_api: PartitionSupervisor.stop/3",
      "handle_use_api: :inet.send/2",
      "name_site_api: :supervisor.start_child/2",
      "name_site_api: DynamicSupervisor.start_link/3",
      "never_nil_call_api: Process.spawn/2",
      "never_nil_call_api: Process.spawn/4",
      "boundary_call_api: :gen.stop/1",
      "boundary_call_api: :gen.stop/3",
      "propagator_api: Keyword.new/1",
      "propagator_api: Keyword.put_new/3",
      "propagator_api: Keyword.update/4",
      "propagator_api: Stream.into/2",
      "propagator_api: Stream.into/3",
      "spawn_api: :erlang.spawn/1",
      "spawn_api: :erlang.spawn/3",
      "spawn_api: :erlang.spawn_link/1",
      "spawn_api: :erlang.spawn_link/3"
    ]
  },
  %{
    reason:
      "By design: the table holds the one form that does what it says. " <>
        "`:ets.update_counter/3` takes no default and writes no row where the key has " <>
        "none, and `:ets.delete/2` deletes a key's rows and leaves the table.",
    forms: [
      "ets_upsert_api: :ets.update_counter/3",
      "table_drop_api: :ets.delete/2"
    ]
  }
]
