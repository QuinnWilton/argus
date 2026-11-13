defmodule Argus.Rules.Clientlib.EffectTables do
  @moduledoc """
  The effect model as facts: which calls are observable effects, which
  are known to be free of them, and which run code the call does not
  name.

  Each relation is a table a row can be added to: a package that knows
  another library's effects states them as facts of these relations, and
  the rules that read the tables (`Argus.Rules.Clientlib.EffectCalls`)
  classify its calls as they classify these. Nothing else lists them.
  The host code that asks what a call does (`Argus.EffectModel`, where
  the model is described) is generated from the facts here when argus is
  compiled.

  A module is spelled as `inspect/1` spells it (`"GenServer"`,
  `":gen_server"`) and a function by its name, as `remote_call` spells
  both. Which statement about a call wins when several apply is the
  order of `Argus.Rules.Clientlib.EffectCalls`' `effect_verdict`.
  """

  use Herbrand.Rules, library: true

  # ── Impure: observable effects, by category ──────────────────────
  #
  # Module-level entries cover the whole module; {module, function} entries
  # pick out the impure part of an otherwise-pure one.

  @doc """
  Every function of the module has an observable effect of the category.
  """
  relation impure_module(mod: symbol, category: symbol)

  facts impure_module: [
          {"IO", "io"},
          {":io", "io"},
          {"File", "io"},
          {":file", "io"},
          {":filelib", "io"},
          # Logging is an effect, but a benign one for most contracts — it does
          # not need undoing, does not hold a resource, and is expected inside
          # transactions and callbacks alike. Separating it from :io means a
          # contract can forbid file writes without forbidding Logger.debug.
          {"Logger", "logging"},
          # The pre-OTP-21 logging module, still what most Erlang libraries call.
          # Fourth two-spelling gap found in this sweep; without it a library
          # logging "shutting down" reads as unclassified cleanup.
          {":error_logger", "logging"},
          {":logger", "logging"},
          {"Port", "port"},
          {":os", "port"},
          {"System", "port"},
          {":ets", "ets"},
          {":dets", "ets"},
          {":mnesia", "ets"},
          {":persistent_term", "ets"},
          {"Agent", "process"},
          {"GenServer", "process"},
          {"Task", "process"},
          {"Task.Supervisor", "process"},
          {"Supervisor", "process"},
          {"DynamicSupervisor", "process"},
          # The Erlang spelling of both: hackney's stop_pool/1 terminates and
          # deletes a child through it, and read as no effect at all.
          {":supervisor", "process"},
          {"Process", "process"},
          {"Registry", "process"},
          {":gen_server", "process"},
          {":gen_statem", "process"},
          {":proc_lib", "process"},
          {":timer", "process"},
          # System.stop/0 and System.argv/0 in Erlang: the node's boot and its
          # arguments.
          {":init", "port"},
          {":global", "node"},
          {":rpc", "node"},
          {":net_kernel", "node"},
          {":net_adm", "node"},
          {":erpc", "node"},
          {":rand", "random"},
          {":random", "random"},
          {":crypto", "random"},
          {":httpc", "network"},
          {":gen_tcp", "network"},
          {":gen_udp", "network"},
          {":ssl", "network"},
          {":inet", "network"},
          {":code", "code_loading"},
          {"Code", "code_loading"},
          {":application", "process"},
          {"Application", "process"},
          # A broadcast is a message every subscriber has already received:
          # nerves_hub_web's deployment updates and ambry's search indexer read
          # the row before the transaction that wrote it committed. An endpoint's
          # `broadcast/3` (the app's module, `use Phoenix.Endpoint`) reaches it
          # through Phoenix.Channel.Server.
          {"Phoenix.PubSub", "process"},
          {"Phoenix.Channel.Server", "process"},
          # The HTTP clients and mailers Phoenix apps call inside transactions.
          {":hackney", "network"},
          {"Swoosh.Mailer", "network"},
          {"Bamboo.Mailer", "network"},
          {":ct", "logging"},
          {":dbg", "logging"}
        ]

  # Individually impure functions in modules that are otherwise fine.
  @doc """
  The function has an observable effect of the category, at any arity, whatever its
  module's rows say.
  """
  relation impure_function(mod: symbol, name: symbol, category: symbol)

  facts impure_function: [
          # Message passing and process control are BIFs on :erlang.
          {":erlang", "send", "process"},
          {":erlang", "send_after", "process"},
          {":erlang", "spawn", "process"},
          {":erlang", "spawn_link", "process"},
          {":erlang", "spawn_monitor", "process"},
          {":erlang", "spawn_opt", "process"},
          {":erlang", "link", "process"},
          {":erlang", "unlink", "process"},
          {":erlang", "monitor", "process"},
          {":erlang", "demonitor", "process"},
          {":erlang", "exit", "process"},
          {":erlang", "register", "process"},
          {":erlang", "unregister", "process"},
          {":erlang", "whereis", "process"},
          {":erlang", "process_flag", "process"},
          # The calling process's identity: a guard BIF, compiled to a `bif`
          # instruction rather than a call, so it is read there too.
          {":erlang", "self", "process"},
          {":erlang", "group_leader", "process"},
          {":erlang", "halt", "process"},
          {":erlang", "garbage_collect", "process"},
          {":erlang", "suspend_process", "process"},
          {":erlang", "resume_process", "process"},

          # The process dictionary is mutable per-process state. Elixir's
          # Process module is a process module otherwise, but its dictionary
          # functions are these: they leave the process no more than a rollback
          # or a skipped terminate/2 would care about.
          {":erlang", "put", "process_dict"},
          {":erlang", "get", "process_dict"},
          {":erlang", "erase", "process_dict"},
          {":erlang", "get_keys", "process_dict"},
          {"Process", "put", "process_dict"},
          {"Process", "get", "process_dict"},
          {"Process", "delete", "process_dict"},
          {"Process", "get_keys", "process_dict"},

          # Reading a clock or a counter makes the result depend on when it ran.
          {":erlang", "now", "time"},
          {":erlang", "time", "time"},
          {":erlang", "date", "time"},
          {":erlang", "localtime", "time"},
          {":erlang", "universaltime", "time"},
          {":erlang", "monotonic_time", "time"},
          {":erlang", "system_time", "time"},
          # System is a port module by default (cmd, halt, ...); its clocks are
          # not — a terminate/2 that timestamps its own shutdown is not closing
          # an external resource.
          {"System", "monotonic_time", "time"},
          {"System", "system_time", "time"},
          {"System", "os_time", "time"},
          {"System", "time_offset", "time"},
          {"System", "unique_integer", "time"},
          {"System", "convert_time_unit", "time"},
          {":erlang", "timestamp", "time"},
          {":erlang", "unique_integer", "time"},
          {":erlang", "make_ref", "time"},
          {"DateTime", "utc_now", "time"},
          {"NaiveDateTime", "utc_now", "time"},
          {"Date", "utc_today", "time"},
          {"Time", "utc_now", "time"},
          # The same clocks in :calendar, whose other functions are date
          # arithmetic and stay unclassified (a local-time conversion reads the
          # time zone).
          {":calendar", "universal_time", "time"},
          {":calendar", "local_time", "time"},

          # :filename is Path's twin, string work but for the few that consult
          # the current directory, the environment or the code path.
          {":filename", "absname", "io"},
          {":filename", "basedir", "port"},
          {":filename", "find_src", "io"},

          # HTTP requests, from the clients whose other functions build
          # requests and parse URLs.
          {"Req", "request", "network"},
          {"Req", "request!", "network"},
          {"Req", "run", "network"},
          {"Req", "run!", "network"},
          {"Req", "get", "network"},
          {"Req", "get!", "network"},
          {"Req", "post", "network"},
          {"Req", "post!", "network"},
          {"Req", "put", "network"},
          {"Req", "put!", "network"},
          {"Req", "patch", "network"},
          {"Req", "patch!", "network"},
          {"Req", "delete", "network"},
          {"Req", "delete!", "network"},
          {"Req", "head", "network"},
          {"Req", "head!", "network"},
          {"Finch", "request", "network"},
          {"Finch", "request!", "network"},
          {"Finch", "stream", "network"},
          {"Finch", "stream_while", "network"},
          {"Finch", "async_request", "network"},
          {"HTTPoison", "request", "network"},
          {"HTTPoison", "request!", "network"},
          {"HTTPoison", "get", "network"},
          {"HTTPoison", "get!", "network"},
          {"HTTPoison", "post", "network"},
          {"HTTPoison", "post!", "network"},
          {"HTTPoison", "put", "network"},
          {"HTTPoison", "put!", "network"},
          {"HTTPoison", "patch", "network"},
          {"HTTPoison", "patch!", "network"},
          {"HTTPoison", "delete", "network"},
          {"HTTPoison", "delete!", "network"},
          {"Tesla", "request", "network"},
          {"Tesla", "request!", "network"},
          {"Tesla", "get", "network"},
          {"Tesla", "get!", "network"},
          {"Tesla", "post", "network"},
          {"Tesla", "post!", "network"},
          {"Tesla", "put", "network"},
          {"Tesla", "put!", "network"},
          {"Tesla", "patch", "network"},
          {"Tesla", "patch!", "network"},
          {"Tesla", "delete", "network"},
          {"Tesla", "delete!", "network"},

          # Ports and the outside world: Port's functions, in their Erlang
          # spelling.
          {":erlang", "open_port", "port"},
          {":erlang", "port_command", "port"},
          {":erlang", "port_close", "port"},
          {":erlang", "port_connect", "port"},
          {":erlang", "port_control", "port"},
          {":erlang", "port_call", "port"},
          {":erlang", "port_info", "port"},

          # Node-visible state.
          {":erlang", "nodes", "node"},
          {":erlang", "node", "node"},
          {":erlang", "disconnect_node", "node"},
          {":erlang", "spawn_request", "process"},

          # Path is overwhelmingly string manipulation — join, dirname, extname,
          # basename, split, type — and listing the whole module as I/O flagged
          # Path.join/2 as a filesystem effect, which it is not. Only the handful
          # that consult the actual filesystem or the current directory belong
          # here.
          {"Path", "wildcard", "io"},
          {"Path", "expand", "io"},
          {"Path", "absname", "io"},
          {"Path", "safe_relative_to", "io"},
          {"Path", "relative_to_cwd", "io"},

          # Kernel's process and dispatch surface. These survive compilation as
          # real remote calls when captured or called dynamically.
          {"Kernel", "send", "process"},
          {"Kernel", "spawn", "process"},
          {"Kernel", "spawn_link", "process"},
          {"Kernel", "spawn_monitor", "process"},
          {"Kernel", "exit", "process"},
          {"Kernel", "self", "process"},
          {"Kernel", "make_ref", "time"},
          {"Kernel", "node", "node"}
        ]

  # Functions of an otherwise impure module that compute a value and
  # nothing else. `:inet` is sockets and name resolution, but its address
  # parsing and printing are string work: Firezone formatting an IP inside
  # a transaction was "network I/O inside a Repo transaction". `:timer`'s
  # unit conversions are arithmetic.
  @doc """
  A function of an otherwise impure module that computes a value and nothing else.
  """
  relation pure_function(mod: symbol, name: symbol)

  facts pure_function: [
          # :crypto is random only where it draws randomness
          # (strong_rand_bytes, rand_*): a hash, a MAC, a key
          # derivation or a cipher with a given key and IV is a
          # function of its arguments. hackney's SSL options key,
          # a sha256 of the options, read as a minted value.
          {":crypto", "hash"},
          {":crypto", "hash_init"},
          {":crypto", "hash_update"},
          {":crypto", "hash_final"},
          {":crypto", "mac"},
          {":crypto", "mac_init"},
          {":crypto", "mac_update"},
          {":crypto", "mac_final"},
          {":crypto", "macN"},
          {":crypto", "pbkdf2_hmac"},
          {":crypto", "crypto_one_time"},
          {":crypto", "crypto_one_time_aead"},
          {":crypto", "exor"},
          # :timer arms and cancels timers, and converts units:
          # `:timer.seconds(30)` is arithmetic (akkoma's
          # expiry check read as a process write inside a
          # transaction).
          {":timer", "seconds"},
          {":timer", "minutes"},
          {":timer", "hours"},
          {":timer", "hms"},
          {":inet", "ntoa"},
          {":inet", "parse_address"},
          {":inet", "parse_strict_address"},
          {":inet", "parse_ipv4_address"},
          {":inet", "parse_ipv4strict_address"},
          {":inet", "parse_ipv6_address"},
          {":inet", "parse_ipv6strict_address"},
          {":inet", "is_ip_address"},
          {":inet", "is_ipv4_address"},
          {":inet", "is_ipv6_address"},
          {":inet", "ipv4_mapped_ipv6_address"}
        ]

  # ── Open dispatch: the target is not knowable ────────────────────
  #
  # A protocol call resolves to whichever implementation the argument's type
  # provides, and any module can add one. `to_string/1` on a struct runs
  # that struct's String.Chars implementation, which is ordinary user code
  # and can do anything.
  #
  # This is not a hole in the table — no table could close it. It is a
  # different verdict from "unknown": there IS no single answer to look up,
  # so the report should say the dispatch is open rather than implying
  # somebody forgot an entry.

  # Elixir compiles `x.field` — dot access without parentheses — to this
  # helper whenever it cannot prove `x` is a map. At runtime it either reads
  # a map field or, if `x` turns out to be an atom, calls `x.field()` as a
  # remote function. That second branch is a dynamic dispatch hiding behind
  # ordinary-looking syntax, so a function using `x.field` on an untyped
  # value is not statically pure. Using `Map.fetch!/2` instead is both
  # provable and, on a plain map, clearer about intent.
  @doc """
  A function that runs what it is handed: its effect is its argument's, not its own.
  """
  relation dispatch_function(mod: symbol, name: symbol)

  facts dispatch_function: [
          {":elixir_erl_pass", "no_parens_remote"},

          # These take a function (or an MFA) and run it, so whatever effect
          # occurs is the argument's, not theirs. Classifying them by their own
          # behaviour attributes a timing wrapper's clock read to code that is
          # really making a network call.
          {":timer", "tc"},
          {":timer", "apply_after"},
          {":timer", "apply_interval"}
        ]

  # `Kernel` is NOT listed pure, and the reason is worth recording because
  # listing it was a real soundness hole, found when argus checked purity
  # contracts over itself. Most of Kernel inlines to BIFs and never appears as a
  # remote call, so the entries that DO survive compilation are exactly the
  # ones that dispatch: inspect/1 and to_string/1 go through a protocol,
  # which is user-extensible code. Kernel also exports send/2, spawn/1,
  # exit/1, apply/3 and self/0.
  #
  # Treating the module as pure meant a function calling inspect/1 read as
  # effect-free while transitively running arbitrary user code. Anything in
  # Kernel not named below is unknown, and left to each rule to weigh,
  # rather than assumed harmless.
  #
  # `Exception.message/1` dispatches the same way, to the exception
  # module's own `message/1` callback, and `Exception.format_banner/2,3`
  # is that message (or an `inspect`) behind a fixed prefix.
  # `Exception.format/2,3` is not here: it also formats the stacktrace,
  # which looks each frame's application up.
  @doc """
  A function that dispatches through a protocol, or to a callback of its argument's
  module.
  """
  relation protocol_function(mod: symbol, name: symbol)

  facts protocol_function: [
          {"Kernel", "inspect"},
          {"Kernel", "to_string"},
          {"Exception", "message"},
          {"Exception", "format_banner"}
        ]

  @doc """
  A protocol: every call into it runs an implementation from an open set.
  """
  relation protocol_module(mod: symbol)

  facts protocol_module: [
          {"String.Chars"},
          {"List.Chars"},
          {"Inspect"},
          {"Enumerable"},
          {"Collectable"},
          {"Jason.Encoder"},
          {"Phoenix.HTML.Safe"},
          {"Ecto.Type"}
        ]

  # ── Reads: impure, but with nothing to undo ──────────────────────
  #
  # These observe state without changing it. They disqualify a function
  # from being pure — the answer depends on when and where you ask — but
  # they are not what a rollback would need to reverse, and treating them
  # as such buries the calls that matter.

  @doc """
  An impure function that observes state and changes none. Every other impure function
  is taken to write.
  """
  relation read_function(mod: symbol, name: symbol)

  facts read_function: [
          # Configuration and environment.
          {"Application", "get_env"},
          {"Application", "fetch_env"},
          {"Application", "fetch_env!"},
          {"Application", "get_all_env"},
          {"Application", "spec"},
          {"Application", "app_dir"},
          {"Application", "loaded_applications"},
          {"System", "get_env"},
          {"System", "fetch_env"},
          {"System", "fetch_env!"},
          {"System", "version"},
          {"System", "otp_release"},
          {"System", "schedulers"},
          {"System", "schedulers_online"},

          # Process and node introspection.
          {"Process", "get"},
          {"Process", "get_keys"},
          {"Process", "info"},
          {"Process", "alive?"},
          {"Process", "whereis"},
          {"Process", "list"},
          {"Task.Supervisor", "children"},
          {"GenServer", "whereis"},
          {"Registry", "lookup"},
          {"Registry", "keys"},
          {"Registry", "count"},
          {":erlang", "nodes"},
          {":erlang", "node"},
          {":erlang", "self"},
          {"Kernel", "self"},
          {"Kernel", "node"},
          {":erlang", "whereis"},
          {":erlang", "process_info"},
          {":erlang", "is_process_alive"},
          {":global", "whereis_name"},
          {"Phoenix.PubSub", "node_name"},
          {":global", "registered_names"},

          # The Erlang spellings of the same reads. Third time in
          # one sweep that a two-spelling API was covered on the
          # Elixir side only — the behaviour names were the first
          # and the terminate-callback lists the second. The
          # symptom is always the same and always quiet: the
          # analysis reports fewer, or in this case MORE, findings
          # rather than erroring, so a config read shows up as
          # durable cleanup and nobody notices until the finding
          # is read against source.
          {":application", "get_env"},
          {":application", "get_all_env"},
          {":application", "get_application"},
          {":application", "get_key"},
          {":application", "loaded_applications"},
          {":application", "which_applications"},
          {":os", "timestamp"},
          {":os", "system_time"},
          {":os", "perf_counter"},
          {":os", "getenv"},
          {":os", "getpid"},
          {":os", "type"},
          {":os", "version"},
          {":erlang", "monotonic_time"},
          {":erlang", "system_time"},
          {"System", "monotonic_time"},
          {"System", "system_time"},
          {"System", "os_time"},
          {"System", "time_offset"},
          {"System", "unique_integer"},
          {"System", "convert_time_unit"},
          {":erlang", "timestamp"},
          {":erlang", "unique_integer"},
          {":erlang", "get"},
          {":erlang", "get_keys"},
          {":erlang", "processes"},
          {":erlang", "registered"},
          {":erlang", "system_info"},
          {":erlang", "memory"},
          {":erlang", "statistics"},
          {":code", "which"},
          {":code", "is_loaded"},
          {":code", "priv_dir"},
          {":code", "lib_dir"},
          {":code", "get_path"},
          {":filelib", "is_file"},
          {":filelib", "is_dir"},
          {":filelib", "is_regular"},
          {":filelib", "file_size"},
          {":filelib", "wildcard"},
          {":file", "read_file"},
          {":file", "read_file_info"},
          {":file", "list_dir"},
          {":file", "get_cwd"},
          {":filename", "absname"},
          {":filename", "basedir"},
          {":filename", "find_src"},
          {":erlang", "port_info"},
          {":init", "get_argument"},
          {":init", "get_arguments"},
          {":init", "get_plain_arguments"},
          {":init", "get_status"},
          {":init", "script_id"},

          # Table and file reads.
          {":ets", "lookup"},
          {":ets", "lookup_element"},
          {":ets", "member"},
          {":ets", "info"},
          {":ets", "tab2list"},
          {":ets", "match"},
          {":ets", "match_object"},
          {":ets", "select"},
          {":ets", "first"},
          {":ets", "next"},
          {":ets", "last"},
          {":ets", "prev"},
          {":ets", "whereis"},
          {":persistent_term", "get"},
          {":persistent_term", "info"},
          {"Path", "expand"},
          {"Path", "relative_to"},
          {"Path", "relative_to_cwd"},
          {"Path", "absname"},
          {"Path", "safe_relative_to"},
          {"System", "tmp_dir"},
          {"System", "tmp_dir!"},
          {"System", "cwd"},
          {"System", "cwd!"},
          {"System", "user_home"},
          {"System", "user_home!"},
          {"File", "cwd"},
          {"File", "cwd!"},
          {"File", "read"},
          {"File", "read!"},
          {"File", "exists?"},
          {"File", "stat"},
          {"File", "stat!"},
          {"File", "ls"},
          {"File", "ls!"},
          {"File", "dir?"},
          {"File", "regular?"},
          {":file", "read_file"},
          {":file", "read_file_info"},
          {":file", "list_dir"}
        ]

  # ── Pure: known to compute a value and nothing else ──────────────
  #
  # Deliberately conservative. A module is only listed when every exported
  # function is free of observable effects; anything with a `*_!` file
  # variant, a clock read, or a process interaction is left off, and
  # therefore unknown rather than quietly assumed harmless.

  # `:io_lib` builds the characters `:io` would write — format, fwrite,
  # write, print — and writes nothing itself.
  @doc """
  A module whose functions compute a value and nothing else, but for the ones
  `impure_function` names.
  """
  relation pure_module(mod: symbol)

  facts pure_module: [
          {"Enum"},
          {"Map"},
          {"MapSet"},
          {"List"},
          {"Keyword"},
          {"Tuple"},
          {"Range"},
          {"Stream"},
          {"String"},
          {"Integer"},
          {"Float"},
          {"Atom"},
          {"Bitwise"},
          {"Base"},
          {"Regex"},
          {"URI"},
          {"Version"},
          {"Path"},
          {"Exception"},
          {"ArgumentError"},
          {"RuntimeError"},
          {"Jason.Encoder"},
          {":lists"},
          {":maps"},
          {":sets"},
          {":ordsets"},
          {":orddict"},
          {":dict"},
          {":gb_trees"},
          {":gb_sets"},
          {":string"},
          {":binary"},
          {":unicode"},
          {":re"},
          {":array"},
          {":queue"},
          {":proplists"},
          {":math"},
          {":erl_anno"},
          {":beam_lib"},
          {":io_lib"},
          {":filename"},
          {":uri_string"},
          {":base64"}
        ]

  # A function whose arities differ in kind: `node/0` reads the local
  # node's name, `node/1` computes the node a pid, port or reference lives
  # on from its argument alone.
  @doc """
  An arity of a function that is pure where its other arities are not.
  """
  relation pure_arity(mod: symbol, name: symbol, arity: number)

  facts pure_arity: [
          {":erlang", "node", 1},
          {"Kernel", "node", 1}
        ]

  # `:erlang` is mostly arithmetic, comparison, and type tests — all pure —
  # with a well-defined impure minority listed above. Treating the module as
  # pure-by-default and subtracting the effects is far more accurate than
  # the reverse, which would make every arithmetic BIF unknown.
  facts pure_module: [{":erlang"}]
end
