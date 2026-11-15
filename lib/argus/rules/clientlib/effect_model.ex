defmodule Argus.Rules.Clientlib.EffectModel do
  @moduledoc """
  Shared effect categories for cleanup and transaction checks. `impure_call` supplies
  category and read/write mode; durable effects leave the process and cannot be rolled
  back. Requires imports.dl.
  """

  use Herbrand.Rules

  relation durable_effect(category: symbol)

  facts durable_effect: [
          # a file write survives; Logger is :logging, not :io
          {"io"},
          # another system already heard it
          {"network"},
          # a message sent, a process spawned, a name released
          {"process"},
          # shared tables are not transactional
          {"ets"},
          # the outside world
          {"port"},
          # another node already saw it
          {"node"}
        ]

  @doc """
  Effects with no bound of their own: what can overrun a shutdown
  timeout or hold a pooled connection.
  """
  relation slow_effect(category: symbol)

  facts slow_effect: [{"network"}, {"port"}]

  @doc """
  Struct and message construction are not effects. Handle them explicitly because
  Kernel as a whole is not classified pure.
  """
  relation structural_call(api: symbol)

  rule structural_call(api) do
    unknown_call(api: api)
    match("Kernel\\..*", api)
  end

  rule structural_call(api) do
    unknown_call(api: api)
    match("Access\\..*", api)
  end

  rule structural_call(api) do
    unknown_call(api: api)
    match("Enum\\..*", api)
  end

  rule structural_call(api) do
    unknown_call(api: api)
    match("Map\\..*", api)
  end

  rule structural_call(api) do
    unknown_call(api: api)
    match("Keyword\\..*", api)
  end

  rule structural_call(api) do
    unknown_call(api: api)
    match(":lists\\..*", api)
  end

  rule structural_call(api) do
    unknown_call(api: api)
    match(":maps\\..*", api)
  end

  @doc """
  Writes to configuration other processes read: persistent_term, ETS,
  application env. As the function that performs one, and as the
  callee string a post_start_call carries.
  """
  relation config_writer(func: func_id), inline: true

  rule config_writer(f) do
    remote_call(caller: f, mod: ":persistent_term", func: "put", arity: 2)
  end

  rule config_writer(f), do: remote_call(caller: f, mod: ":ets", func: "insert", arity: 2)
  rule config_writer(f), do: remote_call(caller: f, mod: ":ets", func: "insert_new", arity: 2)
  rule config_writer(f), do: remote_call(caller: f, mod: "Application", func: "put_env")
  rule config_writer(f), do: remote_call(caller: f, mod: "Application", func: "put_all_env")

  relation config_write_api(callee: func_id)

  facts config_write_api: [
          {{:mfa, ":persistent_term", "put", 2}},
          {{:mfa, ":ets", "insert", 2}},
          {{:mfa, ":ets", "insert_new", 2}}
        ]

  rule config_write_api(c) do
    post_start_call(callee: c)
    c = {:mfa, "Application", "put_env", _}
  end

  rule config_write_api(c) do
    post_start_call(callee: c)
    c = {:mfa, "Application", "put_all_env", _}
  end

  @doc """
  ETS row removals by key, object, pattern, or whole table. `ets_removes_every_key`
  identifies operations without a specific key. ETS delete/1 and delete/2 both use op
  `delete`; mode distinguishes table deletion. Shared by race, growth, missing-row, and
  bookkeeping checks.
  """
  relation ets_removal_operation(operation: symbol)

  facts ets_removal_operation: [
          {"delete"},
          {"delete_object"},
          {"delete_all_objects"},
          {"select_delete"},
          {"match_delete"},
          {"take"}
        ]

  relation ets_removes_every_key(operation: symbol)

  facts ets_removes_every_key: [{"delete_all_objects"}, {"select_delete"}, {"match_delete"}]

  @doc """
  `ets_answers_missing_table` identifies info/whereis operations returning undefined
  for absent tables. `ets_raises_without_row` identifies lookup_element/3 and
  update_counter/3; /4 forms supply defaults and update_element returns false.
  failure.dl separately checks operations failing only on table absence.
  """
  relation ets_answers_missing_table(operation: symbol)

  facts ets_answers_missing_table: [{"info"}, {"whereis"}]

  relation ets_raises_without_row(mod: module_name, func: symbol, arity: number)

  facts ets_raises_without_row: [{":ets", "lookup_element", 3}, {":ets", "update_counter", 3}]

  @doc """
  Entry-removal operations used in monitor bookkeeping: maps, sets, keyword lists and
  ETS. Include Elixir APIs and compiler-generated :maps calls.
  """
  relation removal_api(mod: module_name, func: symbol)

  facts removal_api: [
          {"Map", "delete"},
          {"Map", "pop"},
          {"Map", "pop!"},
          {"Map", "drop"},
          {":maps", "remove"},
          {":maps", "take"},
          {"MapSet", "delete"},
          {"Keyword", "delete"},
          {"List", "delete"}
        ]

  rule removal_api(":ets", op), do: ets_removal_operation(op)

  @doc """
  Resource releases treated as automatic on owner exit: monitors, links, owned timers,
  ports, sockets, and files. Excludes timer.cancel for surviving apply_after work, ETS
  tables with other owners or heirs, ssl.close/2 handoff, and shared DETS handles.
  """
  relation released_at_exit(api: symbol)

  facts released_at_exit: [
          {":erlang.demonitor/1"},
          {":erlang.demonitor/2"},
          {"Process.demonitor/1"},
          {"Process.demonitor/2"},
          {":erlang.unlink/1"},
          {"Process.unlink/1"},
          {":erlang.cancel_timer/1"},
          {":erlang.cancel_timer/2"},
          {"Process.cancel_timer/1"},
          {"Process.cancel_timer/2"},
          {":erlang.port_close/1"},
          {"Port.close/1"},
          {":gen_tcp.close/1"},
          {":gen_udp.close/1"},
          {":gen_sctp.close/1"},
          {":ssl.close/1"},
          {":socket.close/1"},
          {":file.close/1"},
          {"File.close/1"}
        ]

  @doc """
  Message sends from a BEAM send instruction or :erlang.send/2,3 and Process.send/3
  calls.
  """
  relation sends_message(site: instr_id, func: func_id), inline: true

  rule sends_message(id, f), do: send_message(id, f)
  rule sends_message(id, f), do: remote_call(id: id, caller: f, mod: ":erlang", func: "send")
  rule sends_message(id, f), do: remote_call(id: id, caller: f, mod: "Process", func: "send")

  @doc """
  Library calls that do not raise for arguments of the types their specs
  name. The resolver reports every failure in its result, {:error, posix}
  for a name it cannot resolve, a family it does not support or an
  address that is no address; Exception.normalize/3, which every `rescue`
  calls on the error it takes, builds an exception for any reason.
  Callees as raise_source spells them (Mod:fun/arity).
  """
  relation raises_nothing(callee: func_id)

  facts raises_nothing: [
          {{:mfa, ":inet", "gethostbyname", 1}},
          {{:mfa, ":inet", "gethostbyname", 2}},
          {{:mfa, ":inet", "getaddr", 2}},
          {{:mfa, ":inet", "getaddrs", 2}},
          {{:mfa, ":inet", "gethostbyaddr", 1}},
          {{:mfa, "Exception", "normalize", 3}}
        ]
end
