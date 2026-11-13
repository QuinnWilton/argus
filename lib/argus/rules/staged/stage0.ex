defmodule Argus.Rules.Staged.Stage0 do
  @moduledoc """
  The relations stage 0 publishes (`Argus.Rules.Stage0`), each declared
  once: for the stage, whose rules derive them, and for every program
  that runs after it and reads them as facts.

  A relation here is `shared: true`, so no module says which of the two
  a program is. The stage's program derives each and writes it to a
  `.facts` file; in any other program nothing derives them, and the
  linker makes each an input read from that file (`Herbrand.Link`).
  FlowLog prunes the ones a program does not read.

  Only what the stage writes for other programs belongs here: a relation
  added here is one the stage must derive and output, which the build
  checks (`Argus.Lints.Closure`).
  """

  use Herbrand.Rules

  @doc """
  The call graph, derived once by stage 0 and read by every analysis.

  Only call_edge is staged, never its transitive closure: the closure is
  quadratic in the worst case, and materializing it would trade a cheap
  fixpoint for an expensive write-then-read on every solve. No
  shipped analysis takes the closure either: each walks call_edge from
  the functions it cares about, bounded (clientlib/reach.dl), and
  `call_reachable` in clientlib/imports.dl is left to clients, which
  FlowLog prunes from any program that does not read it.
  """
  relation call_edge(caller: func_id, callee: symbol), shared: true

  @doc """
  The instruction-level sites a supervision analysis can anchor a
  coupling at: calls into functions defined in the project (remote and
  local), the GenServer.call/cast a function performs itself, and the
  few library calls a finding anchors at (anchor_api). Derived once in
  stage 0 for the same reason as call_edge — it keeps `remote_call` and
  `local_call` out of the input set of analyses that only reason about
  supervision structure, while their findings still point at the
  instruction.
  """
  relation call_site(
             id: instr_id,
             caller: func_id,
             callee_mod: symbol,
             callee_func: symbol,
             arity: number
           ),
           shared: true

  @doc """
  The call-graph edges that run on every path through the caller: at
  least one site for the pair is not control-dependent on a branch.
  `conditional_call` and the per-site relations are positional and churn
  on body edits; this pair set is as stable as call_edge, which is why
  the "is the path from init conditional?" question is answered in
  stage 0.
  """
  relation unconditional_call_edge(caller: func_id, callee: symbol), shared: true

  @doc """
  The message tag a GenServer.call/cast site sends: the first element of
  a tuple, or a bare atom. Derived in stage 0, once, over def_use —
  reaching definitions, so it is the write that feeds the call rather
  than the one textually nearest it — and staged as a small, stable
  relation, so that the analyses attributing dynamic-target calls by tag
  never read the positional value-flow relations themselves.
  """
  relation call_tag(id: instr_id, caller: func_id, kind: symbol, tag: symbol), shared: true

  @doc """
  The shape of the message a call_tag site sends: 0 for the bare atom,
  N for an N-tuple whose first element is the tag. A handler clause that
  takes messages by shape alone (callback_open) takes the request in one
  shape only: `cmd when is_atom(cmd)` takes `:version`, not
  `{:version, n}`.
  """
  relation call_tag_arity(id: instr_id, arity: number), shared: true

  @doc """
  Which function each call a fun is handed to calls (fun_handed names
  the call by its instruction): the caller, the fun, and the callee
  (`mod:func/arity`: `Enum:each/2`, `:telemetry:attach/4`, a local
  helper). runs_elsewhere asks it whether that call runs the fun on the
  caller's stack, starts a process on it or keeps it for later. Staged,
  so the analyses read neither remote_call nor local_call for it.
  """
  relation fun_handed_to(caller: func_id, fun: func_id, callee: symbol), shared: true

  @doc """
  The funs a function builds with make_fun3: a closure, or a local
  capture (`&helper/1`), which names the function itself rather than a
  `-fun-N-` lambda. Their call-graph edges are call_edge's; staged apart
  so runs_elsewhere can tell a fun func builds from a call it makes
  without reading closure_def, and as stable as call_edge.
  """
  relation fun_built(caller: func_id, fun: func_id), shared: true

  # The calls argus knows by name (`Argus.Rules.Clientlib.ApiCalls`,
  # `Argus.Rules.Clientlib.SocketCalls`): what each is, read off the
  # tables of calls and the argument facts.

  @doc "GenServer.call target detected in code."
  relation sync_call(caller_func: func_id, callee_mod: symbol), shared: true

  @doc "GenServer.call timeout value at call site."
  relation sync_call_timeout(caller_func: func_id, callee_mod: symbol, timeout_ms: int64),
    shared: true

  @doc """
  A synchronous call's target and timeout at one site. Unlike function-level `sync_call_timeout`, preserves which dependency has that timeout.

  """
  relation sync_call_site(
             id: instr_id,
             caller_func: func_id,
             callee_mod: symbol,
             timeout_ms: int64
           ),
           shared: true

  @doc "GenServer.cast target detected in code."
  relation async_cast(caller_func: func_id, callee_mod: symbol), shared: true

  @doc """
  A cast's target at one site. Joins `call_tag` to associate the target and message of the same cast.

  """
  relation async_cast_site(id: instr_id, caller_func: func_id, callee_mod: symbol), shared: true

  @doc """
  A synchronous supervisor management call, with the target resolved from its first argument. These calls wait on the supervisor; starting a child waits for init, and terminating one waits for shutdown.

  """
  relation supervisor_call(
             id: instr_id,
             func: func_id,
             api: symbol,
             operation: symbol,
             target: symbol
           ),
           shared: true

  @doc "Unsafe atom creation from dynamic input."
  relation unsafe_atom_creation(id: instr_id, func: func_id, api: symbol), shared: true

  @doc "Binary-to-term deserialization call with safety classification."
  relation unsafe_deserialization(id: instr_id, func: func_id, api: symbol, safety: symbol),
    shared: true

  @doc """
  A decompression call returning its entire output without a size bound: `:zlib.gunzip/1`, `unzip/1`, `uncompress/1`, or `inflate/2,3`. Excludes bounded-chunk APIs `safeInflate/2` and `inflateChunk/1,2`.

  """
  relation unsafe_decompression(id: instr_id, func: func_id, api: symbol, data_pos: number),
    shared: true

  @doc "Dynamic code execution or OS command call."
  relation code_execution(id: instr_id, func: func_id, api: symbol), shared: true

  @doc """
  A remote call that waits for an answer, with its timeout. Includes multicalls and collection of earlier asynchronous requests via yield or receive-response APIs.

  """
  relation rpc_call(id: instr_id, func: func_id, variant: symbol, timeout: int64), shared: true

  @doc """
  The remote module and function of an `rpc_call`. Response-collection sites such as yield or receive-response use `dynamic` because another site initiated the request.

  """
  relation rpc_target(id: instr_id, target: symbol), shared: true

  @doc """
  An `rpc_call` whose timeout is a function parameter on every path. Its timeout column is 0 (unknown); `infinity_arg` identifies callers passing `:infinity`.

  """
  relation rpc_timeout_param(id: instr_id, param: number), shared: true

  @doc """
  The RPC argument-list length when the complete list is known on every path. Distinguishes remote function arities, which may have different timeout behavior.

  """
  relation rpc_arity(id: instr_id, arity: number), shared: true

  @doc """
  An RPC target in `function_def` MFA format, when module and function are literal and argument-list length is known on every path. List element values need not be known.

  """
  relation rpc_callee(id: instr_id, func: func_id, mod: symbol, callee: func_id), shared: true

  @doc """
  An RPC wrapper whose module, function, and argument list come from three consecutive parameters on every path. Captured variables are traced to the enclosing function's parameters; closures constructed at multiple sites are excluded.

  """
  relation rpc_mfa_param(id: instr_id, func: func_id, pos: number), shared: true

  @doc """
  A `:global.register_name` call. Arity 2 uses default conflict resolution; arity 3 supplies a resolver.

  """
  relation global_register(id: instr_id, func: func_id, name: symbol, arity: symbol), shared: true

  @doc """
  A `:global` synchronization operation. Retries are `0` for try-once, a positive count, or `infinity`; omitted retries default to `infinity`. Node scope is `local` for `[node()]`, `cluster` for connected-node lists or the default, and `unknown` when unresolved (`Argus.Extractor.Resolve.node_list/3`).

  """
  relation global_operation(
             id: instr_id,
             func: func_id,
             operation: symbol,
             retries: symbol,
             nodes: symbol
           ),
           shared: true

  @doc "Node or :net_kernel operation."
  relation node_operation(id: instr_id, func: func_id, operation: symbol), shared: true

  @doc "Mnesia distributed store operation. DETS is not one: a DETS table is a file on its own node."
  relation distributed_store_operation(
             id: instr_id,
             func: func_id,
             store: symbol,
             operation: symbol
           ),
           shared: true

  @doc """
  A socket open or options call and its literal `:active` mode. Active sockets deliver data and close messages to their controlling process. Runtime-built options use `dynamic`.

  """
  relation socket_active(
             id: instr_id,
             func: func_id,
             transport: symbol,
             mode: symbol,
             param: number
           ),
           shared: true

  @doc """
  A literal options argument containing `:active`, used to resolve a wrapper's `socket_active` mode `param`.

  """
  relation socket_options_arg(
             id: instr_id,
             caller: func_id,
             callee: func_id,
             pos: number,
             mode: symbol
           ),
           shared: true

  @doc """
  A blocking socket receive, connect, or TLS handshake and its timeout. `:gen_tcp.connect/3` relies on the operating system's connect timeout.

  """
  relation socket_wait(id: instr_id, func: func_id, api: symbol, timeout: symbol, param: number),
    shared: true

  @doc """
  A call whose argument a table of calls reads, where the argument could
  not be read and the row says `dynamic` or leaves a value unknown:
  `imprecision`'s rows for the relations stage 0 derives, with its
  columns. The coverage analysis reads both.
  """
  relation call_imprecision(category: symbol, func: func_id, relation: symbol, reason: symbol),
    shared: true

  # What each call hands its callee, by caller and callee
  # (`Argus.Rules.Clientlib.CallArguments`): read off the argument facts.
  # Keyed by the pair and not by the call's instruction, which any edit
  # to the caller renumbers: a consumer asks which function passes which
  # argument.

  @doc """
  A resolved call argument: a literal atom, binary or integer as key
  identities spell it, or `dynamic`. The values stage
  (`Argus.Rules.Values`) propagates these literals through wrappers;
  forwarded parameters use `call_arg_forward` instead. The first four
  positions of a call only.
  """
  relation call_arg(caller: func_id, callee: func_id, arg_pos: number, value: symbol),
    shared: true

  @doc """
  A caller parameter passed unchanged to a callee argument. Used for
  interprocedural constant propagation. The first four positions of a
  call only.
  """
  relation call_arg_forward(
             caller: func_id,
             callee: func_id,
             arg_pos: number,
             forward_pos: number
           ),
           shared: true

  @doc """
  A call argument read from a literal map key in the caller, such as
  `state.ref`: the inspected key. Only where `call_arg` reports
  `dynamic`.
  """
  relation call_arg_field(caller: func_id, callee: func_id, arg_pos: number, key: symbol),
    shared: true

  @doc """
  A call argument taken from element `index` of the caller's parameter
  `param_pos`. Covers tuple extraction instructions and `element/2`.
  Only where `call_arg` reports `dynamic`.
  """
  relation call_arg_element(
             caller: func_id,
             callee: func_id,
             arg_pos: number,
             param_pos: number,
             index: number
           ),
           shared: true

  @doc """
  Element `index` (0 or 1) of a tuple argument constructed by the
  caller, as `(source, value)` in the vocabulary of key identities:
  `literal`, `param`, `field` or `element N`. Identifies record tables
  and keys or ETS object keys. Unresolved elements are omitted.
  """
  relation call_arg_tuple(
             caller: func_id,
             callee: func_id,
             arg_pos: number,
             index: number,
             source: symbol,
             value: symbol
           ),
           shared: true

  @doc """
  A literal module and function plus a list of known length, passed at
  consecutive positions starting at `pos` to a function that is not the
  runtime's. Identifies an MFA (`target`, `Mod:fun/arity`) for
  RPC-wrapper resolution, anchored to the call site.
  """
  relation mfa_arg(
             id: instr_id,
             caller: func_id,
             callee: func_id,
             pos: number,
             mod: symbol,
             target: func_id
           ),
           shared: true

  @doc """
  A literal `:infinity` argument at any position. Complements
  `call_arg`, which records only the first four positions and can miss
  timeout arguments.
  """
  relation infinity_arg(caller: func_id, callee: func_id, arg_pos: number), shared: true

  # What each call does to the world outside its function, by the effect
  # model (`Argus.Rules.Clientlib.EffectCalls`).

  @doc """
  A known observable call effect. `api` is the call as `Mod.fun/arity`;
  `category` is `io`, `logging`, `process`, `process_dict`, `ets`,
  `port`, `node`, `time`, `random`, `network` or `code_loading`; `mode`
  is `read` (observes state) or `write` (changes it). Transaction checks
  report only writes, since a read leaves a rollback nothing to undo. A
  guard BIF's instruction is a site too (`self/0`, `node/0`).
  """
  relation impure_call(
             id: instr_id,
             caller: func_id,
             api: symbol,
             category: symbol,
             mode: symbol
           ),
           shared: true

  @doc """
  A protocol-dispatched call whose target depends on the argument type.
  Unlike a missing effect-model entry, this has no single target:
  implementations may contain arbitrary effects.
  """
  relation protocol_dispatch(id: instr_id, caller: func_id, api: symbol), shared: true

  @doc """
  A call classified as neither pure nor impure by the effect model, with
  the callee as a function ID to join `function_def`. Each rule decides
  what an unknown effect means for it.
  """
  relation unknown_call(id: instr_id, caller: func_id, api: symbol, callee: func_id),
    shared: true

  @doc """
  A call that runs the function it is handed (`:timer.tc/2`), or the
  one a dot without parentheses may turn out to name (`x.field`, which
  calls `x.field()` when `x` is a module): what happens there is not the
  callee's doing. `dynamic_call` holds the calls through a fun value or
  a computed module and function; a reader that means any call whose
  target the site does not name reads both.
  """
  relation dispatch_call(id: instr_id, caller: func_id, api: symbol), shared: true

  # The calls that act on a process (`Argus.Rules.Clientlib.ProcessCalls`).

  @doc """
  A literal `trap_exit: true` process-flag call, in a function of module
  `mod`. Later sites can be ordered with `site_block` and
  `clientlib/trapping.dl`. Computed flag values have no row.
  """
  relation trap_exit(id: instr_id, func: func_id, mod: symbol), shared: true

  @doc """
  A literal `trap_exit: false` process-flag call. Computed values,
  including restoration of an earlier flag value, use `trap_flag_unread`
  instead.
  """
  relation untrap_exit(id: instr_id, func: func_id, mod: symbol), shared: true

  @doc """
  A process-flag call with unresolved `trap_exit` value. Establishes
  `may_trap` but does not prove trapping is enabled, so unknown values
  cannot be treated as defaults.
  """
  relation trap_flag_unread(id: instr_id, func: func_id, mod: symbol), shared: true

  @doc """
  Explicit Process.exit/2 or :erlang.exit/1,2 call: the process the
  signal is sent to as an inspected atom, `self` for the calling
  process, or `dynamic`.
  """
  relation exit_call(id: instr_id, func: func_id, target: symbol), shared: true

  @doc """
  The reason a Process.exit/2 or :erlang.exit/2 call sends, an inspected
  atom (`:normal`, `:kill`) or `dynamic`: `:normal` stops no process
  that does not trap exits.
  """
  relation exit_reason(id: instr_id, reason: symbol), shared: true

  @doc "Process link between modules: the linking module, and the linked one or `dynamic`."
  relation process_link(from_mod: symbol, to_mod: symbol), shared: true

  @doc """
  A literal callback module named by a behaviour start or `enter_loop`
  (`start_api`). Identifies behaviour implementations even without an
  explicit declaration. `proc_lib` starts name functions and are
  excluded.
  """
  relation started_as(mod: symbol, behaviour: symbol), shared: true

  @doc """
  A `Process.monitor/1` or `:erlang.monitor/2` call, with the monitored
  name when it is a literal, or `dynamic`. Unless cancelled, a process
  monitor delivers `{:DOWN, ref, :process, object, reason}` when its
  target exits.
  """
  relation monitor_call(id: instr_id, func: func_id, target: symbol), shared: true

  @doc """
  The monitor's target type and resulting message: `process` or `port`
  monitors send `:DOWN`; `time_offset` sends `:CHANGE`. Unresolved type
  arguments use `dynamic`.
  """
  relation monitor_type(id: instr_id, type: symbol), shared: true
end
