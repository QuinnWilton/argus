defmodule Argus.Rules.Clientlib.ApiCalls do
  @moduledoc """
  Calls to known APIs: every call joined with the tables of calls
  (`Argus.Rules.Clientlib.ApiTables`), and what the table says of an
  argument read off the argument facts (`Argus.Schema.Arguments`).

  The tables say which call is what and which of its arguments holds
  the server, the timeout, the remote function. The facts say what each
  argument of each call is: a term, the caller's parameter, an earlier
  call's result. The rules here are the meaning in between: that a
  server argument holding a module atom names that module, that a
  timeout of `:infinity` waits for ever, that an argument list of three known
  terms is an arity of three. They derive the relations the arguments
  stage publishes for the analyses (`Argus.Rules.Staged.Arguments`).

  A table row that reads no argument is also asked of a function handed
  by name to a higher-order call that runs it on each element
  (`element_site`): `Enum.map(names, &String.to_atom/1)` creates an atom
  for each name, at the `Enum.map`.

  What host code decides is read as facts: `command_static` and
  `node_list_arg` (`Argus.Extractors.CallVerdicts`).
  """

  use Herbrand.Rules, library: true

  include Argus.Rules.Base
  include Argus.Rules.Layer2
  include Argus.Rules.Clientlib.ApiTables
  include Argus.Rules.Clientlib.Functions
  include Argus.Rules.Staged.Arguments

  # ── Sites ──────────────────────────────────────────────────────────

  @doc """
  A function of one argument handed by name to a higher-order call that
  runs it on each element of a collection: called at that call, once for
  each element. The arguments at `id` are the higher-order call's.
  """
  relation element_site(id: instr_id, func: func_id, mod: module_name, name: symbol)

  rule element_site(id: i, func: f, mod: m, name: n) do
    remote_call(id: i, caller: f, mod: hm, func: hn, arity: ha)
    element_call_api(mod: hm, name: hn, arity: ha, fun: p)
    arg_term(id: i, pos: p, kind: "fun", value: t)
    term_fun(term: t, mod: m, name: n, arity: 1)
  end

  # ── The process a call is addressed to ─────────────────────────────

  @doc "An argument a table says names the process a call is addressed to."
  relation target_arg(id: instr_id, pos: number)

  rule target_arg(i, p) do
    remote_call(id: i, mod: m, func: n, arity: a)
    sync_call_api(mod: m, name: n, arity: a, target: p)
  end

  rule target_arg(i, 0) do
    remote_call(id: i, mod: m, func: n, arity: a)
    async_cast_api(m, n, a)
  end

  rule target_arg(i, 0) do
    remote_call(id: i, mod: m, func: n, arity: a)
    supervisor_call_api(m, n, a)
  end

  @doc """
  The process such an argument names: a module atom, or `via:Registry`
  for a via tuple naming a registry.
  """
  relation named_target_arg(id: instr_id, pos: number, target: module)

  rule named_target_arg(i, p, {:mod, name}) do
    target_arg(i, p)
    arg_term(id: i, pos: p, kind: "atom", value: t)
    module_named(t, name)
  end

  rule named_target_arg(i, p, {:via_registry, registry}) do
    target_arg(i, p)
    arg_term(id: i, pos: p, kind: "tuple", value: via)
    term_size(via, 3)
    term_element(term: via, index: 0, kind: "atom", value: ":via")
    term_element(term: via, index: 2, kind: "tuple", value: key)
    term_size(key, 2)
    term_element(term: key, index: 0, kind: "atom", value: spelled)
    module_named(spelled, registry)
  end

  @doc "The process such an argument names, `dynamic` when it names none."
  relation target(id: instr_id, pos: number, target: module)

  rule target(i, p, t), do: named_target_arg(i, p, t)

  rule target(i, p, {:dynamic}) do
    target_arg(i, p)
    not named_target_arg(i, p, _)
  end

  # ── Timeouts ───────────────────────────────────────────────────────

  @doc "An argument a table says holds a timeout."
  relation timeout_arg(id: instr_id, pos: number)

  rule timeout_arg(i, p) do
    remote_call(id: i, mod: m, func: n, arity: a)
    sync_call_api(mod: m, name: n, arity: a, timeout: {:arg, p})
  end

  rule timeout_arg(i, p), do: rpc_site(id: i, timeout: {:arg, p})

  # `rpc:multicall(M, F, A, Timeout)`, when that is the form.
  rule timeout_arg(i, p), do: rpc_site(id: i, timeout: {:unless_nodes, p})

  @doc """
  What a timeout argument spells: its milliseconds, or `:infinity`. The
  term itself, or the `t` of `:gen_statem.call/3`'s `{:dirty_timeout,
  t}` and `{:clean_timeout, t}`. A timeout past 64 bits is none Erlang
  accepts, and neither is one below zero: neither is read.
  """
  relation read_timeout(id: instr_id, pos: number, timeout: timeout)

  rule read_timeout(i, p, {:ms, ms}) do
    timeout_arg(i, p)
    arg_term(id: i, pos: p, kind: "int", value: digits)
    integer_text(digits, ms)
    ms >= 0
  end

  rule read_timeout(i, p, {:forever}) do
    timeout_arg(i, p)
    arg_term(id: i, pos: p, kind: "atom", value: ":infinity")
  end

  rule read_timeout(i, p, {:ms, ms}) do
    tagged_timeout(i, p, tagged)
    term_element(term: tagged, index: 1, kind: "int", value: digits)
    integer_text(digits, ms)
    ms >= 0
  end

  rule read_timeout(i, p, {:forever}) do
    tagged_timeout(i, p, tagged)
    term_element(term: tagged, index: 1, kind: "atom", value: ":infinity")
  end

  @doc "A timeout argument that is a `{:dirty_timeout, t}` or a `{:clean_timeout, t}`."
  relation tagged_timeout(id: instr_id, pos: number, term: symbol)

  rule tagged_timeout(i, p, tagged) do
    timeout_arg(i, p)
    arg_term(id: i, pos: p, kind: "tuple", value: tagged)
    term_size(tagged, 2)
    term_element(term: tagged, index: 0, kind: "atom", value: tag)
    (tag = ":dirty_timeout") or (tag = ":clean_timeout")
  end

  @doc """
  The timeout an argument holds: what it spells, the function's own
  parameter where it is one on every path, and `unread` otherwise.
  """
  relation arg_timeout(id: instr_id, pos: number, timeout: timeout)

  rule arg_timeout(i, p, t), do: read_timeout(i, p, t)

  rule arg_timeout(i, p, {:param, k}) do
    timeout_arg(i, p)
    not read_timeout(i, p, _)
    arg_param(i, p, k)
  end

  rule arg_timeout(i, p, {:unread}) do
    timeout_arg(i, p)
    not read_timeout(i, p, _)
    not arg_param(i, p, _)
  end

  # ── Process calls ──────────────────────────────────────────────────

  rule sync_call_site(id: i, caller_func: f, callee_mod: t, timeout: {:ms, ms}) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    sync_call_api(mod: m, name: n, arity: a, target: tp, timeout: {:ms, ms})
    target(i, tp, t)
  end

  rule sync_call_site(id: i, caller_func: f, callee_mod: t, timeout: {:forever}) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    sync_call_api(mod: m, name: n, arity: a, target: tp, timeout: {:forever})
    target(i, tp, t)
  end

  rule sync_call_site(id: i, caller_func: f, callee_mod: t, timeout: w) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    sync_call_api(mod: m, name: n, arity: a, target: tp, timeout: {:arg, p})
    target(i, tp, t)
    arg_timeout(i, p, w)
  end

  rule sync_call(f, t), do: sync_call_site(caller_func: f, callee_mod: t)

  rule sync_call_timeout(f, t, w),
    do: sync_call_site(caller_func: f, callee_mod: t, timeout: w)

  rule async_cast_site(i, f, t) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    async_cast_api(m, n, a)
    target(i, 0, t)
  end

  rule async_cast(f, t), do: async_cast_site(_, f, t)

  # ── The request a call or a cast sends ─────────────────────────────

  @doc """
  A GenServer call or cast, by which it is: its request is argument 1.
  """
  relation server_request(id: instr_id, caller: func_id, kind: symbol)

  rule server_request(id, caller, "call") do
    remote_call(id: id, caller: caller, mod: gs, func: "call")
    (gs = "GenServer") or (gs = ":gen_server")
  end

  rule server_request(id, caller, "cast") do
    remote_call(id: id, caller: caller, mod: gs, func: "cast", arity: 2)
    (gs = "GenServer") or (gs = ":gen_server")
  end

  @doc """
  The request's leading atom and its shape (0 for a bare atom, N for an
  N-tuple), each way a site's request is read.

  The argument facts say what the request is where it is one term on
  every path, wherever the function built it: the compiler builds a
  request in `x0` and swaps it into place when the server is a later
  parameter (`def fetch(key, server)`, a closure over the server), and
  a read of the register the call takes it from sees the swap and no
  tuple. Where the paths disagree there is no one term, and each
  path's literal written straight into `x1` is read by its reaching
  definition (def_use), so it is the write that feeds the call rather
  than the one textually nearest it.
  """
  relation request_shape(id: instr_id, tag: symbol, arity: number)

  rule request_shape(id, tag, n) do
    server_request(id: id)
    arg_term(id: id, pos: 1, kind: "tuple", value: term)
    term_element(term: term, index: 0, kind: "atom", value: tag)
    term_size(term, n)
  end

  rule request_shape(id, tag, 0) do
    server_request(id: id)
    arg_term(id: id, pos: 1, kind: "atom", value: tag)
    erlang_atom(tag)
  end

  rule request_shape(id, tag, n) do
    server_request(id: id)
    def_use(write_id, id)
    tuple_literal(id: write_id, reg: "x1", tag: tag, size: n)
  end

  rule request_shape(id, tag, 0) do
    server_request(id: id)
    def_use(write_id, id)
    literal_value(write_id, "x1", tag)
    erlang_atom(tag)
  end

  rule call_tag(id: id, caller: caller, kind: kind, tag: tag) do
    server_request(id, caller, kind)
    request_shape(id: id, tag: tag)
  end

  rule call_tag_arity(id, n), do: request_shape(id: id, arity: n)

  @doc """
  A gen_event call with the event manager it names: any atom its first
  argument holds, `dynamic` when it holds none.
  """
  relation event_call(func: func_id, relation: symbol, manager: module)

  rule event_call(f, r, {:mod, manager}) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    event_call_api(mod: m, name: n, arity: a, relation: r)
    arg_term(id: i, pos: 0, kind: "atom", value: spelled)
    module_named(spelled, manager)
  end

  rule event_call(f, r, {:dynamic}) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    event_call_api(mod: m, name: n, arity: a, relation: r)
    not arg_term(id: i, pos: 0, kind: "atom")
  end

  rule sync_call(f, t), do: event_call(f, "sync_call", t)
  rule async_cast(f, t), do: event_call(f, "async_cast", t)

  rule supervisor_call(id: i, func: f, api: m, operation: n, target: t) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    supervisor_call_api(m, n, a)
    target(i, 0, t)
  end

  # ── Sinks ──────────────────────────────────────────────────────────

  rule unsafe_atom_creation(i, f, {:mfa, m, n, a}) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    atom_creation_api(m, n, a)
  end

  rule unsafe_atom_creation(i, f, {:mfa, m, n, 1}) do
    element_site(id: i, func: f, mod: m, name: n)
    atom_creation_api(m, n, 1)
  end

  @doc """
  A decoding call whose safety the table says, with the function called:
  at the arity of the call where the table's row is of every arity.
  """
  relation decoder_site(id: instr_id, func: func_id, api: func_id, safety: symbol)

  rule decoder_site(id: i, func: f, api: {:mfa, m, n, a}, safety: s) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    deserialization_api(mod: m, name: n, arity: {:arity, a}, safety: s)
  end

  rule decoder_site(id: i, func: f, api: {:mfa, m, n, a}, safety: s) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    deserialization_api(mod: m, name: n, arity: {:any_arity}, safety: s)
  end

  rule unsafe_deserialization(id: i, func: f, api: api, safety: s) do
    decoder_site(id: i, func: f, api: api, safety: s)
    s != "options"
  end

  rule unsafe_deserialization(id: i, func: f, api: {:mfa, m, n, 1}, safety: s) do
    element_site(id: i, func: f, mod: m, name: n)
    deserialization_api(mod: m, name: n, arity: {:arity, 1}, safety: s)
    s != "options"
  end

  rule unsafe_deserialization(id: i, func: f, api: {:mfa, m, n, 1}, safety: s) do
    element_site(id: i, func: f, mod: m, name: n)
    deserialization_api(mod: m, name: n, arity: {:any_arity}, safety: s)
  end

  # `binary_to_term(bin, opts)`: `:safe` among literal options refuses
  # new atoms and funs.
  rule unsafe_deserialization(id: i, func: f, api: api, safety: "atoms_only") do
    decoder_site(id: i, func: f, api: api, safety: "options")
    arg_term(id: i, pos: 1, kind: "list", value: options)
    term_element(term: options, kind: "atom", value: ":safe")
  end

  rule unsafe_deserialization(id: i, func: f, api: api, safety: "unsafe") do
    decoder_site(id: i, func: f, api: api, safety: "options")
    arg_term(id: i, pos: 1, kind: "list", value: options)
    not term_element(term: options, kind: "atom", value: ":safe")
  end

  rule unsafe_deserialization(id: i, func: f, api: api, safety: "dynamic") do
    decoder_site(id: i, func: f, api: api, safety: "options")
    not arg_term(id: i, pos: 1, kind: "list")
  end

  rule unsafe_decompression(id: i, func: f, api: {:mfa, m, n, a}, data_pos: d) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    decompression_api(mod: m, name: n, arity: a, data: d)
  end

  rule unsafe_decompression(id: i, func: f, api: {:mfa, m, n, 1}, data_pos: d) do
    element_site(id: i, func: f, mod: m, name: n)
    decompression_api(mod: m, name: n, arity: 1, data: d)
  end

  # ── Code execution ─────────────────────────────────────────────────

  @doc "A call that runs its first argument as code, with what makes one harmless."
  relation code_site(id: instr_id, func: func_id, api: func_id, unless: symbol)

  rule code_site(id: i, func: f, api: {:mfa, m, n, a}, unless: u) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    code_execution_api(mod: m, name: n, arity: a, unless: u)
  end

  rule code_execution(i, f, api), do: code_site(id: i, func: f, api: api, unless: "always")

  rule code_execution(i, f, {:mfa, m, n, 1}) do
    element_site(id: i, func: f, mod: m, name: n)
    code_execution_api(mod: m, name: n, arity: 1, unless: "always")
  end

  # Code run on each element of a collection is no literal.
  rule code_execution(i, f, {:mfa, m, n, 1}) do
    element_site(id: i, func: f, mod: m, name: n)
    code_execution_api(mod: m, name: n, arity: 1, unless: "literal_code")
  end

  # A literal template is trusted even when its bindings hold caller
  # data; an unknown source remains a sink.
  rule code_execution(i, f, api) do
    code_site(id: i, func: f, api: api, unless: "literal_source")
    not arg_term(id: i, pos: 0, kind: "binary")
  end

  # Literal code holds no caller's text.
  rule code_execution(i, f, api) do
    code_site(id: i, func: f, api: api, unless: "literal_code")
    not arg_term(id: i, pos: 0, kind: "binary")
  end

  rule code_execution(i, f, api) do
    code_site(id: i, func: f, api: api, unless: "literal_command")
    not literal_command(i)
  end

  rule code_execution(i, f, api) do
    code_site(id: i, func: f, api: api, unless: "static_command")
    not command_static(i, _)
  end

  @doc """
  A term that is a shell command's argument or a part of one: the
  command, then the elements and the tail of every list in it.
  """
  relation command_part(kind: symbol, value: symbol)

  rule command_part(k, v) do
    code_site(id: i, unless: "literal_command")
    arg_term(id: i, pos: 0, kind: k, value: v)
  end

  rule command_part(k, v) do
    command_part(list, t)
    (list = "list") or (list = "improper")
    term_element(term: t, kind: k, value: v)
  end

  rule command_part(k, v) do
    command_part("improper", t)
    term_tail(t, k, v)
  end

  @doc """
  A part of a command that is not literal text: anything but a binary
  and a list of characters, binaries and such lists. A partial list and
  a join with an unknown part are not: a shell would parse whatever the
  unknown part holds.
  """
  relation not_text(kind: symbol, value: symbol)

  rule not_text(k, v) do
    command_part(k, v)
    k != "binary"
    k != "list"
    k != "improper"
  end

  rule not_text(list, t) do
    command_part(list, t)
    (list = "list") or (list = "improper")
    term_element(term: t, kind: k, value: v)
    k != "int"
    k != "bigint"
    not_text(k, v)
  end

  rule not_text("improper", t) do
    command_part("improper", t)
    term_tail(t, k, v)
    not_text(k, v)
  end

  @doc "A shell call whose command is literal text all through: it holds no caller's text."
  relation literal_command(id: instr_id)

  rule literal_command(i) do
    code_site(id: i, unless: "literal_command")
    arg_term(id: i, pos: 0, kind: k, value: v)
    not not_text(k, v)
  end

  # ── Distribution ───────────────────────────────────────────────────

  rule global_register(id: i, func: f, name: name, arity: a) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    global_register_api(m, n, a)
    arg_term(id: i, pos: 0, kind: "atom", value: name)
  end

  rule global_register(id: i, func: f, name: "dynamic", arity: a) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    global_register_api(m, n, a)
    not arg_term(id: i, pos: 0, kind: "atom")
  end

  @doc "A `:global` operation, with what its table row says of its retries and its node list."
  relation global_site(
             id: instr_id,
             func: func_id,
             operation: symbol,
             retries: arg_or_fixed,
             nodes: arg_or_fixed
           )

  rule global_site(id: i, func: f, operation: o, retries: r, nodes: ns) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    global_operation_api(mod: m, name: n, arity: a, operation: o, retries: r, nodes: ns)
  end

  # A function a higher-order call runs has one argument, and no row of
  # arity one reads it.
  rule global_site(id: i, func: f, operation: o, retries: r, nodes: ns) do
    element_site(id: i, func: f, mod: m, name: n)
    global_operation_api(mod: m, name: n, arity: 1, operation: o, retries: r, nodes: ns)
    r != {:arg, _}
    ns != {:arg, _}
  end

  @doc "How often a `:global` operation tries for its lock."
  relation retries(id: instr_id, retries: lock_retries)

  # What a call of this arity fixes: no retry, or every retry.
  rule retries(i, {:once}), do: global_site(id: i, retries: {:fixed, "0"})
  rule retries(i, {:until_granted}), do: global_site(id: i, retries: {:fixed, "infinity"})
  rule retries(i, r), do: read_retries(i, r)

  rule retries(i, {:unread}) do
    global_site(id: i, retries: {:arg, _})
    not read_retries(i, _)
  end

  @doc "A retries argument that is a count or `:infinity`."
  relation read_retries(id: instr_id, retries: lock_retries)

  rule read_retries(i, {:once}) do
    global_site(id: i, retries: {:arg, p})
    arg_term(id: i, pos: p, kind: "int", value: "0")
  end

  rule read_retries(i, {:times, digits}) do
    global_site(id: i, retries: {:arg, p})
    arg_term(id: i, pos: p, kind: k, value: digits)
    (k = "int") or (k = "bigint")
    matches?(digits, "[1-9][0-9]*")
  end

  rule read_retries(i, {:until_granted}) do
    global_site(id: i, retries: {:arg, p})
    arg_term(id: i, pos: p, kind: "atom", value: ":infinity")
  end

  @doc """
  The nodes a `:global` operation takes its lock on. A call that leaves
  its node list out takes the lock on every known node, and one that
  takes no node list says nothing of one.
  """
  relation lock_nodes(id: instr_id, nodes: lock_nodes)

  rule lock_nodes(i, {:cluster}), do: global_site(id: i, nodes: {:fixed, "cluster"})
  rule lock_nodes(i, {:none}), do: global_site(id: i, nodes: {:absent})

  rule lock_nodes(i, nodes) do
    global_site(id: i, nodes: {:arg, p})
    node_list_arg(i, p, listed)
    listed_nodes(listed, nodes)
  end

  @doc "What a node list names, as the nodes a lock is taken on."
  relation listed_nodes(listed: node_list, nodes: lock_nodes)

  facts listed_nodes: [{"local", {:local}}, {"cluster", {:cluster}}, {"unknown", {:unknown}}]

  rule global_operation(id: i, func: f, operation: o, retries: r, nodes: nodes) do
    global_site(id: i, func: f, operation: o)
    retries(i, r)
    lock_nodes(i, nodes)
  end

  rule node_operation(i, f, n) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    node_operation_api(m, n, a)
  end

  rule node_operation(i, f, n) do
    element_site(id: i, func: f, mod: m, name: n)
    node_operation_api(m, n, 1)
  end

  rule distributed_store_operation(id: i, func: f, store: s, operation: n) do
    remote_call(id: i, caller: f, mod: m, func: n)
    store_operation_api(s, m, n)
  end

  rule distributed_store_operation(id: i, func: f, store: s, operation: n) do
    element_site(id: i, func: f, mod: m, name: n)
    store_operation_api(s, m, n)
  end

  # ── Remote calls ───────────────────────────────────────────────────

  @doc "A remote call that waits for an answer, with what its table row says."
  relation rpc_site(
             id: instr_id,
             func: func_id,
             variant: symbol,
             timeout: timeout_form,
             target: rpc_names
           )

  rule rpc_site(id: i, func: f, variant: v, timeout: t, target: k) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    rpc_api(mod: m, name: n, arity: a, variant: v, timeout: t, target: k)
  end

  @doc """
  An `rpc:multicall/4` that is `multicall(Nodes, M, F, A)`: its third
  argument is a function name, its first a list of nodes or its fourth
  an argument list.
  """
  relation multicall_nodes(id: instr_id)

  rule multicall_nodes(i) do
    rpc_site(id: i, target: {:either_form})

    arg_term(id: i, pos: 2, kind: "atom") or arg_term(id: i, pos: 0, kind: "list") or
      arg_term(id: i, pos: 3, kind: "list")
  end

  @doc """
  An `rpc:multicall/4` that is `multicall(M, F, A, Timeout)`: not the
  other form, and its first argument is a module or its fourth a
  timeout. Arguments that say neither (parameters handed on, say) leave
  the form unknown.
  """
  relation multicall_timeout(id: instr_id)

  rule multicall_timeout(i) do
    rpc_site(id: i, target: {:either_form})
    not multicall_nodes(i)

    arg_term(id: i, pos: 0, kind: "atom") or arg_term(id: i, pos: 3, kind: "int") or
      arg_term(id: i, pos: 3, kind: "bigint") or
      arg_term(id: i, pos: 3, kind: "atom", value: ":infinity")
  end

  rule rpc_call(id: i, func: f, variant: v, timeout: {:forever}),
    do: rpc_site(id: i, func: f, variant: v, timeout: {:forever})

  rule rpc_call(id: i, func: f, variant: v, timeout: w) do
    rpc_site(id: i, func: f, variant: v, timeout: {:arg, p})
    arg_timeout(i, p, w)
  end

  rule rpc_call(id: i, func: f, variant: v, timeout: {:forever}) do
    rpc_site(id: i, func: f, variant: v, timeout: {:unless_nodes, _})
    multicall_nodes(i)
  end

  # A form the arguments do not tell waits as long as the last argument
  # says, if it is the timeout: a parameter there is the timeout only in
  # a call known to be that form.
  rule rpc_call(id: i, func: f, variant: v, timeout: w) do
    rpc_site(id: i, func: f, variant: v, timeout: {:unless_nodes, p})
    not multicall_nodes(i)
    arg_timeout(i, p, w)
    w != {:param, _}
  end

  rule rpc_call(id: i, func: f, variant: v, timeout: {:param, k}) do
    rpc_site(id: i, func: f, variant: v, timeout: {:unless_nodes, p})
    multicall_timeout(i)
    arg_timeout(i, p, {:param, k})
  end

  rule rpc_call(id: i, func: f, variant: v, timeout: {:unread}) do
    rpc_site(id: i, func: f, variant: v, timeout: {:unless_nodes, p})
    not multicall_nodes(i)
    not multicall_timeout(i)
    arg_timeout(i, p, {:param, _})
  end

  rule rpc_call(id: i, func: f, variant: v, timeout: {:forever}) do
    element_site(id: i, func: f, mod: m, name: n)
    rpc_api(mod: m, name: n, arity: 1, variant: v, timeout: {:forever})
  end

  @doc "The argument holding a remote call's module, where the call or its form says."
  relation rpc_mod_arg(id: instr_id, pos: number)

  rule rpc_mod_arg(i, p), do: rpc_site(id: i, target: {:mfa_at, p})

  rule rpc_mod_arg(i, 1) do
    rpc_site(id: i, target: {:either_form})
    multicall_nodes(i)
  end

  rule rpc_mod_arg(i, 0) do
    rpc_site(id: i, target: {:either_form})
    multicall_timeout(i)
  end

  @doc "The remote function a call names, as its module and function arguments spell it."
  relation named_rpc_target(id: instr_id, target: remote_target)

  rule named_rpc_target(i, {:named, mod, name}) do
    rpc_mod_arg(i, p)
    arg_term(id: i, pos: p, kind: "atom", value: mod)
    arg_term(id: i, pos: q, kind: "atom", value: fun)
    q = p + 1
    fun != "nil"
    atom_name(fun, name)
  end

  # A function argument of `nil` spells nothing.
  rule named_rpc_target(i, {:named, mod, ""}) do
    rpc_mod_arg(i, p)
    arg_term(id: i, pos: p, kind: "atom", value: mod)
    arg_term(id: i, pos: q, kind: "atom", value: "nil")
    q = p + 1
  end

  rule rpc_target(i, t), do: named_rpc_target(i, t)

  rule rpc_target(i, {:dynamic}) do
    rpc_site(id: i, target: k)
    (k = {:mfa_at, _}) or (k = {:either_form})
    not named_rpc_target(i, _)
  end

  rule rpc_target(i, {:dynamic}), do: rpc_site(id: i, target: {:dynamic})
  rule rpc_target(i, {:fun}), do: rpc_site(id: i, target: {:fun})

  rule rpc_target(i, {:dynamic}) do
    element_site(id: i, mod: m, name: n)
    rpc_api(mod: m, name: n, arity: 1, target: {:dynamic})
  end

  rule rpc_target(i, {:fun}) do
    element_site(id: i, mod: m, name: n)
    rpc_api(mod: m, name: n, arity: 1, target: {:fun})
  end

  # How many arguments the remote function gets: the length of the list
  # after its name, when every element is known. An unknown element may
  # be an unknown tail, so a list holding one has no length here. An
  # argument list of `nil` is read as none.
  rule rpc_arity(i, 0) do
    rpc_mod_arg(i, p)
    arg_term(id: i, pos: q, kind: "atom", value: "nil")
    q = p + 2
  end

  rule rpc_arity(i, cells) do
    rpc_mod_arg(i, p)
    arg_term(id: i, pos: q, kind: "list", value: arguments)
    q = p + 2
    term_size(arguments, cells)
    not term_element(term: arguments, kind: "unknown")
  end

  # The function an rpc runs, as a function ID: its module and name
  # literal atoms, its argument list's cells counted whatever they hold.
  # The module is where the call or its form says (`rpc_mod_arg`), so an
  # `rpc:multicall/4` of either form names its function too.
  rule rpc_callee(
         id: i,
         func: f,
         mod: mod,
         callee: {:mfa, mod, name, cells}
       ) do
    rpc_site(id: i, func: f)
    rpc_mod_arg(i, p)
    arg_term(id: i, pos: p, kind: "atom", value: spelled)
    spelled != "nil"
    module_named(spelled, mod)
    arg_term(id: i, pos: q, kind: "atom", value: fun)
    q = p + 1
    fun != "nil"
    atom_name(fun, name)
    arg_cells(i, r, cells)
    r = p + 2
  end

  @doc "An rpc whose module, function and argument list are three arguments in a row from `pos`."
  relation rpc_forward(id: instr_id, func: func_id, pos: number)

  rule rpc_forward(i, f, p) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    rpc_forward_api(mod: m, name: n, arity: a, mod_arg: p)
  end

  @doc """
  Whose parameter one of those three arguments is: the function's own,
  or, the function being a closure and the parameter a captured
  variable, the parameter of the function that built it.
  """
  relation held_param(id: instr_id, pos: number, holder: func_id, param: number)

  rule held_param(id: i, pos: q, holder: f, param: k) do
    rpc_forward(i, f, p)
    arg_param(i, q, k)
    q >= p
    q <= p + 2
    not closure_param(f, k)
  end

  rule held_param(id: i, pos: q, holder: h, param: hk) do
    rpc_forward(i, f, p)
    arg_param(i, q, k)
    q >= p
    q <= p + 2
    closure_param_origin(closure: f, param: k, holder: h, holder_param: hk)
  end

  rule rpc_mfa_param(i, h, k) do
    rpc_forward(i, _, p)
    held_param(id: i, pos: p, holder: h, param: k)
    held_param(id: i, pos: p1, holder: h, param: k1)
    p1 = p + 1
    k1 = k + 1
    held_param(id: i, pos: p2, holder: h, param: k2)
    p2 = p + 2
    k2 = k + 2
  end

  # ── Where a value could not be read ────────────────────────────────

  @doc """
  A function with a call of `relation` whose timeout no literal spells:
  one the bytecode does not show, or the function's own parameter.
  """
  relation timeout_unshown(func: func_id, relation: symbol)

  rule timeout_unshown(f, "sync_call") do
    sync_call_site(caller_func: f, timeout: w)
    (w = {:unread}) or (w = {:param, _})
  end

  rule timeout_unshown(f, "rpc_call") do
    rpc_call(func: f, timeout: w)
    (w = {:unread}) or (w = {:param, _})
  end

  rule call_imprecision(category: "genserver_callee", func: f, relation: r, reason: "dynamic") do
    sync_call_site(caller_func: f, callee_mod: {:dynamic})
    (r = "sync_call") or (r = "sync_call_timeout")
  end

  rule call_imprecision(
         category: "sync_call_timeout",
         func: f,
         relation: "sync_call_timeout",
         reason: "dynamic"
       ),
       do: timeout_unshown(f, "sync_call")

  rule call_imprecision(
         category: "genserver_callee",
         func: f,
         relation: "async_cast",
         reason: "dynamic"
       ),
       do: async_cast_site(_, f, {:dynamic})

  rule call_imprecision(category: "genserver_callee", func: f, relation: r, reason: "dynamic"),
    do: event_call(f, r, {:dynamic})

  rule call_imprecision(
         category: "supervisor_target",
         func: f,
         relation: "supervisor_call",
         reason: "dynamic"
       ),
       do: supervisor_call(func: f, target: {:dynamic})

  rule call_imprecision(
         category: "global_register_name",
         func: f,
         relation: "global_register",
         reason: "dynamic"
       ),
       do: global_register(func: f, name: "dynamic")

  rule call_imprecision(
         category: "global_op_retries",
         func: f,
         relation: "global_operation",
         reason: "dynamic"
       ),
       do: global_operation(func: f, retries: {:unread})

  rule call_imprecision(
         category: "global_op_nodes",
         func: f,
         relation: "global_operation",
         reason: "dynamic"
       ),
       do: global_operation(func: f, nodes: {:unknown})

  rule call_imprecision(
         category: "rpc_timeout",
         func: f,
         relation: "rpc_call",
         reason: "dynamic"
       ),
       do: timeout_unshown(f, "rpc_call")

  rule call_imprecision(
         category: "unsafe_deserialization_safety",
         func: f,
         relation: "unsafe_deserialization",
         reason: "dynamic"
       ),
       do: unsafe_deserialization(func: f, safety: "dynamic")
end
