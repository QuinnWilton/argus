defmodule Argus.Rules.Analyses.UnsafeInput do
  @moduledoc """
  Unsafe atom creation, deserialization, decompression, code execution and subprocesses
  reachable from requests. Evidence distinguishes direct/adjacent/transitive call paths from
  proven argument flow (`flow`). Reachability alone does not establish
  attacker-controlled data.
  Flow chains per-function argument summaries backward from sinks. Missing flow
  evidence may reflect unsupported returns, captures, or stored state; it does not
  prove safe input.
  Outside request paths, report live code-execution sinks, atom creation, decompression
  and subprocesses fed by external caller parameters, and deserialization without :safe.
  Export reach establishes liveness, not attacker access. Request entries use behaviour
  and callback signatures.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Behaviours
  include Argus.Rules.Clientlib.Callbacks
  include Argus.Rules.Clientlib.RequestEntry
  include Argus.Rules.Clientlib.SocketActivation
  include Argus.Rules.Clientlib.RequestSocket
  include Argus.Rules.Clientlib.RunsElsewhere
  include Argus.Rules.Clientlib.StagedProcesses
  include Argus.Rules.Clientlib.Supervision
  include Argus.Rules.Clientlib.Tooling
  include Argus.Rules.Clientlib.ToolingTables
  include Argus.Rules.Analyses.UnsafeInput.EtfAllocation
  include Argus.Rules.Analyses.UnsafeInput.Verification
  include Argus.Rules.Analyses.UnsafeInput.CodeInjection
  include Argus.Rules.Clientlib.SqlInjection
  include Argus.Rules.Analyses.UnsafeInput.HtmlInjection
  include Argus.Rules.Analyses.UnsafeInput.PathTraversal

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # ── A sink a request reaches ─────────────────────────────────────

  # How strongly a request is tied to what reaches a sink.
  type evidence :: one_of("adjacent", "direct", "flow", "rendered", "transitive")

  @doc """
  An unbounded sink reached through request-data flow, template assigns, or a
  request-handler call path.
  """
  relation request_reached_sink(
             id: instr_id,
             func: func_id,
             entry: func_id,
             kind: symbol,
             evidence: evidence
           )

  rule request_reached_sink(id: id, func: func, entry: entry, kind: kind, evidence: evidence) do
    sink(id: id, func: func)
    reached_by_request(id: id, func: func, entry: entry, kind: kind, evidence: evidence)
    not config_path(id, evidence)
    not fixed_command_path(id, evidence)
  end

  # ── Configuration, not the request ───────────────────────────────

  @doc """
  A path a request takes to an atom or deserialization sink whose argument is made of
  the application's configuration alone: what the host configured, its code. Only a
  path is dropped (adjacent or transitive); a request's own data at the sink is a flow
  and stays, and a sink in the callback itself operates on the request.
  """
  relation config_path(id: instr_id, evidence: evidence)

  rule config_path(id, evidence) do
    config_candidate(id, evidence)
    config_reaches(id)
    not other_source(id)
  end

  relation config_candidate(id: instr_id, evidence: evidence)

  rule config_candidate(id, evidence) do
    sink(id: id, func: func, kind: kind)
    (kind = {:makes_atom}) or (kind = {:decodes, _})
    reached_by_request(id: id, func: func, evidence: evidence)
    (evidence = "adjacent") or (evidence = "transitive")
  end

  @doc """
  The functions and parameters the sink's argument is made of, backward over
  call_arg_derived (closures' captures and handed elements included). Unlike
  sink_flow_reaches, no template is skipped: a wider chain asks more sources.
  """
  relation config_chain(func: func_id, pos: number, id: instr_id)

  rule config_chain(f, p, id) do
    config_candidate(id: id)
    sink_arg_derived(id: id, func: f, arg_pos: 0, param_pos: p)
  end

  rule config_chain(f, p, id) do
    call_arg_derived(caller: f, callee: g, arg_pos: k, param_pos: p)
    config_chain(g, k, id)
  end

  @doc "An application environment read reaches the argument (ParamFlow's config origin)."
  relation config_reaches(id: instr_id)

  rule config_reaches(id) do
    config_candidate(id: id)
    sink_arg_config(id: id, arg_pos: 0)
  end

  rule config_reaches(id) do
    config_chain(g, k, id)
    call_arg_config(callee: g, arg_pos: k)
  end

  @doc """
  Something other than configuration may reach the argument: a result of a call
  outside the runtime or of a shared-state operation (Dependence's sources, which see
  through the runtime's calls), a parameter ParamFlow does not follow, an unresolved
  fun's result, an atom an existing-atom lookup chose, or a parameter of an export,
  whose callers argus does not see. Known limits: a value a fun handed to a helper is
  called with is followed by neither extractor, and a runtime call's result carries only
  its arguments in Dependence, so a fresh value (`make_ref/0`) beside the config is not
  seen either.
  """
  relation other_source(id: instr_id)

  rule other_source(id) do
    config_candidate(id: id)
    sink_reads(site: id, arg_pos: 0, origin: origin)
    origin != {:param, _}
  end

  rule other_source(id) do
    config_candidate(id: id)
    sink_reads(site: id, func: f, arg_pos: 0, origin: {:param, p})
    not sink_param_followed(id, f, p)
  end

  rule other_source(id) do
    config_candidate(id: id)
    call_arg_runtime(id: id, pos: 0)
  end

  rule other_source(id) do
    config_candidate(id: id)
    sink_arg_chosen(id: id, arg_pos: 0)
  end

  rule other_source(id) do
    config_chain(g, k, id)
    call_arg_reads(callee: g, arg_pos: k, origin: origin)
    origin != {:param, _}
  end

  rule other_source(id) do
    config_chain(g, k, id)
    call_arg_reads(caller: c, callee: g, arg_pos: k, origin: {:param, q})
    not call_param_followed(caller: c, callee: g, pos: k, param: q)
  end

  rule other_source(id) do
    config_chain(g, k, id)
    local_call(id: site, caller: c, target: g)
    call_arg_runtime(id: site, func: c, pos: k)
  end

  rule other_source(id) do
    config_chain(g, k, id)
    call_arg_chosen(callee: g, arg_pos: k)
  end

  rule other_source(id) do
    config_chain(func: g, id: id)
    api_export(g)
  end

  @doc "ParamFlow's parameters, by position as Dependence names a parameter."
  relation sink_param_followed(id: instr_id, func: func_id, param: number)

  rule sink_param_followed(id, f, p) do
    config_candidate(id: id)
    sink_arg_derived(id: id, func: f, arg_pos: 0, param_pos: p)
  end

  relation call_param_followed(caller: func_id, callee: func_id, pos: number, param: number)

  rule call_param_followed(caller: c, callee: g, pos: k, param: q) do
    config_chain(func: g, pos: k)
    call_arg_derived(caller: c, callee: g, arg_pos: k, param_pos: q)
  end

  @doc """
  One unbounded sink per source call, and what it does with its input (`sink`). A
  deserialization says how safe its options are: unsafe, atoms_only ([:safe],
  preventing new atoms but not unsafe use of decoded terms), or dynamic. No other
  kind has a safety to ask for.
  """
  relation sink(id: instr_id, func: func_id, api: func_id, kind: sink)

  rule sink(id: id, func: func, api: api, kind: kind) do
    sink_call(id: id, func: func, api: api, kind: kind)
    not bounded_sink_input(id, func)
    not repeated_site(id)
  end

  @doc """
  Seed flow at all four sink kinds, including bounded candidates, because request reach
  can invalidate an existing-atom bound. Include only deserialization classes capable
  of creating atoms or funs.
  """
  relation sink_call(id: instr_id, func: func_id, api: func_id, kind: sink)

  rule sink_call(id: id, func: func, api: api, kind: {:makes_atom}) do
    unsafe_atom_creation(id, func, api)
  end

  rule sink_call(id: id, func: func, api: api, kind: {:runs_code}) do
    code_execution(id, func, api)
    not command_api(api)
  end

  rule sink_call(id: id, func: func, api: api, kind: {:runs_command}) do
    code_execution(id, func, api)
    command_api(api)
  end

  rule sink_call(id: id, func: func, api: api, kind: {:inflates}) do
    unsafe_decompression(id: id, func: func, api: api)
  end

  rule sink_call(id: id, func: func, api: api, kind: {:decodes, safety}) do
    unsafe_safety_class(safety)
    unsafe_deserialization(id: id, func: func, api: api, safety: safety)
    not inert_decoded_term(id, func)
    not server_authored_bytes(id, func)
  end

  @doc """
  A decode reached only when a cryptographic verification the function performs
  succeeds (Argus.Extractors.VerificationGate): reachable, but the bytes carried a
  signature or MAC checked against a server-held secret, so only a party with that
  secret can supply bytes that pass. Weaker than an authenticated-payload API, whose
  key and comparison the library guarantees; a hand-rolled gate leaves the secret's
  strength, the comparison, and whether the gate covers these exact bytes unproven.
  Re-ranked, never dropped: the decode stays a sink, through every filter an ungated one
  passes (bounded and constant input, compiler copies), and its finding is reported
  here in place of the one it would have had (sink_reachable, sink_without_request_path,
  fixed_file_decode). A decode of a beam's terms or the build's files keeps its own
  lower tier (artifact_decode). A gate the server's own key makes
  (server_authored_bytes) is already no sink.
  """
  relation secret_gated_decode(id: instr_id, func: func_id, api: func_id, safety: decode_safety)
  output secret_gated_decode

  rule secret_gated_decode(id: id, func: func, api: api, safety: safety) do
    unsafe_safety_class(safety)
    sink(id: id, func: func, api: api, kind: {:decodes, safety})
    verification_gated(id, func)
    not artifact_decode(id: id, func: func)
  end

  @doc """
  The bytes are an authenticated decryption's or MAC check's success payload
  (`Argus.Rules.Analyses.UnsafeInput.Verification`): only a holder of the server's key could have
  written them, so the term decoded is one the server encoded, wherever the ciphertext came from.
  The payload is decoded where it is checked, or handed to a private function whose every caller
  hands it one at that parameter (one hop; a capture or a fun reference is a caller that hands
  nothing known).
  """
  relation server_authored_bytes(id: instr_id, func: func_id)

  rule server_authored_bytes(id, func) do
    unsafe_deserialization(id: id, func: func)
    authenticated_arg(id, func, 0)
  end

  rule server_authored_bytes(id, func) do
    unsafe_deserialization(id: id, func: func)
    decoded_bytes_value(id: id, func: func, pos: 0, value: {:param, q})
    authenticated_param(func, q)
  end

  @doc """
  Argument `pos` of the call `id` is exactly an authenticated payload its own function
  received (decoded_bytes_value: a join with any other value has no row).
  """
  relation authenticated_arg(id: instr_id, func: func_id, pos: number)

  rule authenticated_arg(id, func, pos) do
    decoded_bytes_value(id: id, func: func, pos: pos, value: {:projected, api, path})

    authenticated_payload_api(api)
    authenticated_payload_path(path)
  end

  @doc "Parameter `pos` of a private function holds an authenticated payload on every call."
  relation authenticated_param(func: func_id, pos: number)

  rule authenticated_param(f, q) do
    decoded_param(f, q)
    function_def(func: f, exported: 0)
    local_call(target: f)
    not unauthenticated_caller(f, q)
  end

  @doc "A deserialization's bytes are exactly parameter `pos` of its function."
  relation decoded_param(func: func_id, pos: number)

  rule decoded_param(f, q) do
    unsafe_deserialization(id: id, func: f)
    decoded_bytes_value(id: id, func: f, pos: 0, value: {:param, q})
  end

  relation unauthenticated_caller(func: func_id, pos: number)

  rule unauthenticated_caller(f, q) do
    decoded_param(f, q)
    local_call(id: site, caller: c, target: f)
    not authenticated_arg(site, c, q)
  end

  # A capture, a fun reference or a resolved apply runs the function with arguments no
  # call site shows, even in a function that also calls it directly.
  rule unauthenticated_caller(f, q) do
    decoded_param(f, q)
    closure_def(closure_func: f) or fun_ref(callee: f) or resolved_apply(target: f)
  end

  @doc """
  Recursive validation protects the exact accepted decoded payload. Rejected error
  envelopes can be returned unchanged, but their payload cannot be reused unchecked.
  Validation does not undo atom creation, and compressed ETF is reported independently.
  """
  relation inert_decoded_term(id: instr_id, func: func_id)

  rule inert_decoded_term(id, func) do
    unsafe_deserialization(id: id, func: func, safety: "atoms_only")
    decoded_term_validated(id, func)
  end

  @doc """
  Apply allowlist suppression to atom and deserialization arguments only. A bounded
  code module does not bound its function, and a decompression's size safety requires
  streaming APIs, excluded from sinks; a decoder of the program's own literal bytes
  decodes no input at all (`constant_input`). A command is bounded when the module's
  helpers and callers hand its shell or interpreter literal arguments, or `mix` a
  task that runs no code (`command_fixed`).
  """
  relation bounded_sink_input(id: instr_id, func: func_id)

  rule bounded_sink_input(id, func) do
    sink_call(id: id, func: func, kind: {:runs_command})
    command_fixed(id, func)
  end

  rule bounded_sink_input(id, func) do
    sink_call(id: id, func: func, kind: {:makes_atom})
    bounded_input(id, func)
  end

  rule bounded_sink_input(id, func) do
    sink_call(id: id, func: func, kind: {:decodes, _})
    bounded_input(id, func)
  end

  rule bounded_sink_input(id, func) do
    sink_call(id: id, func: func, kind: kind)
    (kind = {:decodes, _}) or (kind = {:inflates})
    constant_input(id)
  end

  @doc """
  Constant input

  The bytes a deserialization or decompression decodes are made of parameters alone,
  each one the program fills with a literal at every call it makes: a module attribute
  built at compile time (`@payload`), a literal binary. An exported decoder is judged
  by the calls the program makes to it; one the program never calls has no such
  evidence and keeps its finding. What the argument is made of is Dependence's answer
  (`sink_reads`); a value it does not see beside the parameter, such as a received
  message, is a known limit, as it is for `other_source`.
  """
  relation constant_input(id: instr_id)

  rule constant_input(id) do
    decoded_input(id, func, pos)
    sink_reads(site: id, func: func, arg_pos: pos, origin: {:param, _})
    not varying_input(id)
  end

  @doc "The argument a decoding sink reads its bytes from."
  relation decoded_input(id: instr_id, func: func_id, pos: number), inline: true

  rule decoded_input(id, func, 0), do: unsafe_deserialization(id: id, func: func)
  rule decoded_input(id, func, pos), do: unsafe_decompression(id: id, func: func, data_pos: pos)

  @doc "Something other than a literal-fed parameter reaches the decoded argument."
  relation varying_input(id: instr_id)

  rule varying_input(id) do
    decoded_input(id, func, pos)
    sink_reads(site: id, func: func, arg_pos: pos, origin: origin)
    origin != {:param, _}
  end

  rule varying_input(id) do
    decoded_input(id, func, pos)
    sink_reads(site: id, func: func, arg_pos: pos, origin: {:param, p})
    not literal_fed(func, p)
  end

  rule varying_input(id) do
    decoded_input(id, func, pos)
    call_arg_runtime(id: id, func: func, pos: pos)
  end

  @doc """
  The parameters `literal_fed` is asked of: a decoding sink's, and an exported ETF
  decoder's that caller-derived bytes reach (`etf_has_external_input`).
  """
  relation literal_fed_candidate(func: func_id, param: number)

  rule literal_fed_candidate(f, p) do
    decoded_input(id, f, pos)
    sink_reads(site: id, func: f, arg_pos: pos, origin: {:param, p})
  end

  rule literal_fed_candidate(f, p), do: etf_outside_param(func: f, pos: p)

  @doc """
  Every call the program makes to `func` hands its parameter `param` a literal, and there
  is at least one. `call_arg` holds the first four arguments only.
  """
  relation literal_fed(func: func_id, param: number)

  rule literal_fed(f, q) do
    literal_fed_candidate(f, q)
    call_arg(callee: f, arg_pos: q, value: v)
    v != "dynamic"
    not unliteral_call(f, q)
  end

  @doc """
  A caller hands `func` something other than a literal at `param` on some call, or
  reaches it without a call site argus reads: a capture, a fun handed on, an apply.
  """
  relation unliteral_call(func: func_id, param: number)

  rule unliteral_call(f, p) do
    literal_fed_candidate(f, p)
    call_edge(c, f)
    not literal_call(c, f, p)
  end

  rule unliteral_call(f, p) do
    literal_fed_candidate(f, p)
    closure_def(closure_func: f) or fun_ref(callee: f) or resolved_apply(target: f)
  end

  @doc "Every call from `caller` to `callee` hands it a literal at `param`."
  relation literal_call(caller: func_id, callee: func_id, param: number)

  rule literal_call(c, f, q) do
    literal_fed_candidate(f, q)
    call_arg(caller: c, callee: f, arg_pos: q, value: v)
    v != "dynamic"
    not call_arg(caller: c, callee: f, arg_pos: q, value: "dynamic")
    not call_arg_forward(caller: c, callee: f, arg_pos: q)
  end

  @doc """
  The argument a decompression reads: the compressed data, not the
  zstream `inflate/2` takes first (which lives in the handler's state).
  """
  relation sink_data_arg(id: instr_id, func: func_id, pos: number), inline: true

  rule sink_data_arg(id, func, pos), do: unsafe_decompression(id: id, func: func, data_pos: pos)

  @doc """
  Bounded sink input

  Suppress arguments restricted on every path to program-defined values. A parameter
  allowlist qualifies only when every caller passes a literal list. Check argument 0,
  used by atom and deserialization sinks (`bounded_sink_input`).
  """
  relation bounded_input(id: instr_id, func: func_id)

  rule bounded_input(id, f),
    do: sink_arg_bounded(id: id, func: f, arg_pos: 0, bound: {:by_values})

  # Exactly an existing atom's name (`String.to_atom(Atom.to_string(a))`): the conversion
  # returns that atom and makes none, whoever chose it and however often it runs. Only an
  # atom sink has the row.
  rule bounded_input(id, f),
    do: sink_arg_bounded(id: id, func: f, arg_pos: 0, bound: {:atom_name})

  rule bounded_input(id, f) do
    sink_arg_bounded(id: id, func: f, arg_pos: 0, bound: {:of_atoms})
    not atoms_chosen(id)
  end

  rule bounded_input(id, f) do
    sink_arg_bounded(id: id, func: f, arg_pos: 0, bound: {:by_list_param, q})
    call_edge(callee: f)
    not unlisted_caller(f, q)
  end

  @doc """
  A caller of `func` hands its allowlist parameter `pos` something other
  than a literal list.
  """
  relation unlisted_caller(func: func_id, pos: number)

  rule unlisted_caller(f, q) do
    sink_arg_bounded(func: f, arg_pos: 0, bound: {:by_list_param, q})
    call_edge(c, f)
    not call_arg_allowlist(c, f, q)
  end

  @doc """
  Atoms derived from existing atoms

  Existing-atom input bounds creation only if callers cannot choose or recycle those
  atoms. Reject the bound for existing-atom lookups, request argument flow, call-graph
  feedback, or fold closures. Comprehension self-loops are excluded from feedback.
  Limits: a fold calling an atom-making helper can hide feedback. Mutable socket
  arguments remain possibly client-selected across callback invocations; their
  individual fields and prior writes are not reconstructed here.
  """
  relation atoms_chosen(id: instr_id)

  rule atoms_chosen(id) do
    sink_arg_bounded(id: id, func: f, arg_pos: 0, bound: {:of_atoms})
    sink_arg_chosen(id, f, 0)
  end

  rule atoms_chosen(id) do
    sink_arg_bounded(id: id, arg_pos: 0, bound: {:of_atoms})
    sink_flow_reaches(g, k, id)
    call_arg_chosen(callee: g, arg_pos: k)
  end

  rule atoms_chosen(id) do
    sink_arg_bounded(id: id, arg_pos: 0, bound: {:of_atoms})
    request_data_reaches(id: id)
  end

  # Stateful request callbacks may keep an existing-atom lookup from an earlier
  # request in their socket. Follow that exact socket argument too; Plug options
  # and unrelated configuration parameters do not become client-selected.
  rule atoms_chosen(id) do
    sink_arg_bounded(id: id, arg_pos: 0, bound: {:of_atoms})
    sink_flow_reaches(entry, 2, id)
    request_entry(entry, kind)
    (kind = "live_view") or (kind = "live_component") or (kind = "channel")
  end

  rule atoms_chosen(id) do
    sink_arg_bounded(id: id, func: f, arg_pos: 0, bound: {:of_atoms})
    atoms_fed_back(f)
  end

  instance atoms_reach = Backward[target: func_id], edge: call_edge

  rule atoms_reach.seed(f, f), do: sink_arg_bounded(func: f, arg_pos: 0, bound: {:of_atoms})

  @doc """
  The function's atoms come back to it: it is on a cycle of the call
  graph, or it is the fun a fold runs.
  """
  relation atoms_fed_back(func: func_id)

  rule atoms_fed_back(f) do
    atoms_reach.reaches(g, f)
    call_edge(f, g)
    not comprehension_loop(f, g)
  end

  rule atoms_fed_back(f) do
    fold_closure(f)
    sink_arg_bounded(func: f, arg_pos: 0, bound: {:of_atoms})
  end

  @doc """
  Exclude an Erlang comprehension's list-walking self-edge from atom feedback. A cycle
  through another atom-making function still counts.
  """
  relation comprehension_loop(func: func_id, callee: func_id)

  rule comprehension_loop(f, f) do
    call_edge(f, f)
    function_kind(func: f, kind: "comprehension")
  end

  @doc "A closure handed to a fold, which calls it with its own last answer."
  relation fold_closure(closure: func_id)

  rule fold_closure(c) do
    fun_handed(id: id, caller: caller, callee: c)
    remote_call(id: id, caller: caller, mod: m, func: n)
    fold_api(m, n)
  end

  relation fold_api(mod: module_name, func: symbol)

  facts fold_api: [
          {"Enum", "reduce"},
          {"Enum", "reduce_while"},
          {"Enum", "map_reduce"},
          {"Enum", "flat_map_reduce"},
          {"Enum", "scan"},
          {"List", "foldl"},
          {"List", "foldr"},
          {"Stream", "iterate"},
          {"Stream", "unfold"},
          {"Stream", "scan"},
          {"Stream", "transform"},
          {":lists", "foldl"},
          {":lists", "foldr"},
          {":lists", "mapfoldl"},
          {":lists", "mapfoldr"},
          {":maps", "fold"}
        ]

  @doc """
  Compiler-duplicated sinks from one source call are reported once, anchored at the
  first copy.
  """
  relation repeated_site(id: instr_id)

  rule repeated_site(id) do
    sink_copy(id, func, first)
    sink_call(id: first, func: func)
    not bounded_first(first)
  end

  @doc """
  A bounded or validated first copy cannot represent an unchecked sibling.
  Validated calls are absent from sink_call; bounded calls are excluded here.
  """
  relation bounded_first(id: instr_id)

  rule bounded_first(first) do
    sink_copy(func: f, first: first)
    bounded_input(first, f)
  end

  # ── Reachability from a request surface ──────────────────────────

  @doc """
  Choose the strongest evidence per sink: proven `flow`, then template `rendered` flow,
  then graded call-path reach. Weaker rows must be excluded before lexicographic
  deduplication, where adjacent would otherwise sort before flow.
  """
  relation reached_by_request(
             id: instr_id,
             func: func_id,
             entry: func_id,
             kind: symbol,
             evidence: evidence
           ),
           prefer: [by: [:id]]

  rule reached_by_request(id: id, func: func, entry: entry, kind: kind, evidence: "flow") do
    sink(id: id, func: func)
    request_data_reaches(id, entry, kind)
  end

  rule reached_by_request(id: id, func: func, entry: entry, kind: kind, evidence: "rendered"),
    tier: 1 do
    sink(id: id, func: func)
    request_reaches(entry: entry, kind: kind, func: func)
    rendered_from_assigns(id)
  end

  rule reached_by_request(id: id, func: func, entry: entry, kind: kind, evidence: proximity),
    tier: 2 do
    sink(id: id, func: func)
    request_reaches(entry: entry, kind: kind, func: func, proximity: proximity)
  end

  @doc """
  Reachability from a request entry: direct at the entry, adjacent one call away, or
  transitive further away. Transitive reachability does not prove data flow.
  """
  relation request_reaches(entry: func_id, kind: symbol, func: func_id, proximity: evidence),
    prefer: [by: [:entry, :kind, :func]]

  rule request_reaches(entry: entry, kind: kind, func: entry, proximity: "direct") do
    request_entry(entry, kind)
  end

  rule request_reaches(entry: entry, kind: kind, func: callee, proximity: "adjacent") do
    request_entry(entry, kind)
    call_edge(entry, callee)
  end

  # Walk backward from sink functions to request entries, avoiding unrelated code
  # reachable from those entries.
  instance sink_func_reach = Backward[target: func_id], edge: call_edge

  rule sink_func_reach.seed(func, func), do: sink(func: func)

  rule request_reaches(entry: entry, kind: kind, func: func, proximity: "transitive"), tier: 1 do
    request_entry(entry, kind)
    sink_func_reach.reaches(entry, func)
  end

  # ── Proven flow ──────────────────────────────────────────────────
  #
  # Backward from each sink's argument over call_arg_derived to a request
  # entry, then only the parameters that carry the request count.

  @doc """
  Parameter flow with template-sensitive dispatch. Cross a template dispatcher only
  toward a template named by the incoming literal, following wrappers that forward the
  name. Direct template calls propagate assigns normally. Other assigns-derived input
  is classified as `rendered`.
  """
  relation sink_flow_seed(func: func_id, pos: number, target: instr_id)
  relation sink_flow_reaches(func: func_id, pos: number, target: instr_id)

  rule sink_flow_reaches(f, p, t), do: sink_flow_seed(f, p, t)

  rule sink_flow_reaches(f, p, t) do
    call_arg_derived(caller: f, callee: g, arg_pos: k, param_pos: p)
    sink_flow_reaches(g, k, t)
    not template_function(g)
  end

  rule sink_flow_reaches(f, p, t) do
    call_arg_derived(caller: f, callee: g, arg_pos: k, param_pos: p)
    sink_flow_reaches(g, k, t)
    template_function(g)
    not template_dispatch(f)
  end

  @doc "A function that calls more than one template: a dispatch on the name."
  relation template_dispatch(func: func_id)

  rule template_dispatch(f) do
    call_edge(f, t1)
    template_function(t1)
    call_edge(f, t2)
    template_function(t2)
    t1 != t2
  end

  @doc """
  Template name and assigns travel together through parameters np and ap. Follow
  functions that forward both to the template dispatcher.
  """
  relation named_flow(func: func_id, ap: number, np: number, target: instr_id, name: symbol)

  rule named_flow(func: f, ap: ap, np: 1 - ap, target: t, name: name) do
    call_arg_derived(caller: f, callee: g, arg_pos: 0, param_pos: ap)
    sink_flow_reaches(g, 0, t)
    template_function(g)
    template_dispatch(f)
    function_def(func: f, arity: 2)
    function_def(func: g, name: name, arity: 1)
    ap <= 1
  end

  rule named_flow(func: c, ap: q, np: r, target: t, name: name) do
    named_flow(func: f, ap: ap, np: np, target: t, name: name)
    call_arg_derived(caller: c, callee: f, arg_pos: ap, param_pos: q)
    call_arg_forward(caller: c, callee: f, arg_pos: np, forward_pos: r)
  end

  rule sink_flow_reaches(c, q, t) do
    named_flow(func: f, ap: ap, np: np, target: t, name: name)
    call_arg_derived(caller: c, callee: f, arg_pos: ap, param_pos: q)
    call_arg(caller: c, callee: f, arg_pos: np, value: "\"" <> name <> "\"")
  end

  rule sink_flow_seed(func, pos, id) do
    sink_call(id: id, func: func, kind: k)
    k != {:inflates}
    k != {:runs_command}
    sink_arg_derived(id: id, func: func, param_pos: pos)
  end

  rule sink_flow_seed(func, pos, id) do
    sink_call(id: id, func: func, kind: {:runs_command})
    command_arg(id, arg)
    sink_arg_derived(id: id, func: func, arg_pos: arg, param_pos: pos)
  end

  rule sink_flow_seed(func, pos, id) do
    sink_data_arg(id, func, arg)
    sink_arg_derived(id: id, func: func, arg_pos: arg, param_pos: pos)
  end

  @doc """
  Request data reaches the sink's argument: the walk back from it ends
  at one of a request entry's request-carrying parameters.
  """
  relation request_data_reaches(id: instr_id, entry: func_id, kind: symbol)

  rule request_data_reaches(id, entry, kind) do
    sink_flow_reaches(entry, pos, id)
    request_param(entry, pos)
    request_entry(entry, kind)
  end

  @doc """
  Template assigns reaching sinks

  A compiled Phoenix template takes assigns containing request data or records selected
  by the request. Track assigns-derived sink arguments even when the call graph reaches
  only the view dispatcher. Direct request-parameter flow retains the stronger `flow`
  evidence.
  """
  relation template_function(func: func_id)

  rule template_function(f) do
    function_def(func: f, name: name, arity: 1)
    matches?(name, ".*[.](html|heex|eex|json|text|xml|js|txt)")
  end

  @doc "The sink's argument is made of a template's assigns."
  relation rendered_from_assigns(id: instr_id)

  rule rendered_from_assigns(id) do
    template_function(t)
    sink_flow_reaches(t, 0, id)
  end

  # Finding anchors
  #
  # Anchor at the sink and retain one reaching entry as evidence. Multiple entry paths
  # produce one finding per sink site.

  @doc """
  Each sink a request reaches, with what its function reads when the
  evidence is a path (graded_by_reads).
  """
  relation sink_reachable(
             id: instr_id,
             func: func_id,
             api: func_id,
             sink: sink,
             entry: func_id,
             kind: symbol,
             proximity: evidence,
             source: symbol,
             permille: number
           )

  output sink_reachable

  rule sink_reachable(
         id: id,
         func: func,
         api: api,
         sink: s,
         entry: entry,
         kind: kind,
         proximity: evidence,
         source: source,
         permille: p
       ) do
    request_reached_sink(id: id, func: func, entry: entry, kind: kind, evidence: evidence)
    sink(id: id, func: func, api: api, kind: s)
    not verification_gated(id, func)
    graded_by_reads(func: func, evidence: evidence, source: source, permille: p)
  end

  @doc """
  With priors enabled, lower severity of path-only findings when the sink function is
  classified as reading stored data at confidence at least 0.7. Proven flow and
  rendered-assigns evidence are not regraded.
  """
  relation graded_by_reads(func: func_id, evidence: evidence, source: symbol, permille: number),
    prefer: [by: [:func, :evidence]]

  rule graded_by_reads(func: func, evidence: evidence, source: "", permille: 0) do
    request_reached_sink(func: func, evidence: evidence)
    proven_reach(evidence)
  end

  rule graded_by_reads(func: func, evidence: evidence, source: source, permille: p), tier: 1 do
    request_reached_sink(func: func, evidence: evidence)
    sink_function_reads(func, source, p)
  end

  rule graded_by_reads(func: func, evidence: evidence, source: "", permille: 0), tier: 2 do
    request_reached_sink(func: func, evidence: evidence)
  end

  @doc "Evidence that the request's data, not only its path, reaches the sink."
  relation proven_reach(evidence: evidence)

  facts proven_reach: [{"flow"}, {"rendered"}]

  # The least confidence, in thousandths, at which the prior's word on
  # what a function reads grades its sink: the probability the question's
  # calibration measured its precision at (`Argus.Priors.Questions.Reads`).
  @reads_permille 700

  @doc """
  The stored sources a sink's function reads by the prior, at 0.7 or
  more, where the function holds one sink.
  """
  relation sink_function_reads(func: func_id, source: symbol, permille: number)

  rule sink_function_reads(func, source, p) do
    sink(func: func)
    prior_reads(func, source, p)
    p >= @reads_permille
    not several_sinks(func)
  end

  @doc """
  Function-level priors cannot distinguish multiple sink sites in one function. Do not
  re-tier those sites.
  """
  relation several_sinks(func: func_id)

  rule several_sinks(func) do
    sink(id: a, func: func)
    sink(id: b, func: func)
    a != b
  end

  # ── A sink its callers' input reaches ───────────────────────────

  @doc """
  Report caller-controlled sinks here only when no request reaches them, avoiding
  duplicates. Include external parameter flow and deserialization without :safe.
  """
  relation exposed_sink(id: instr_id, func: func_id, api: func_id, sink: sink)

  rule exposed_sink(id: id, func: func, api: api, sink: s) do
    sink(id: id, func: func, api: api, kind: s)
    exposed_to_callers(id, func)
    not request_reached_sink(id: id)
  end

  @doc """
  External reach establishes code-execution liveness. Atom, decompression and subprocess
  findings also require caller-derived arguments. Deserialization remains eligible
  independently.
  """
  relation exposed_to_callers(id: instr_id, func: func_id)

  rule exposed_to_callers(id, func) do
    sink_call(id: id, func: func, kind: {:runs_code})
    called_from_api(func)
  end

  rule exposed_to_callers(id, func) do
    sink_call(id: id, func: func)
    called_from_api(func)
    caller_input(id)
  end

  rule exposed_to_callers(id, func), do: sink_call(id: id, func: func, kind: {:decodes, _})

  @doc """
  An exported function reaches `func` on its calls: one an outside party may call, not
  a callback the build runs on what its own code's authors wrote (build_callback).
  """
  relation called_from_api(func: func_id), inline: true

  rule called_from_api(func), do: export_reach.reaches(func)

  instance export_reach = ForwardSet, edge: call_edge

  rule export_reach.root(func) do
    api_export(func)
    function_def(func: func, mod: m, name: n, arity: a)
    not build_callback(m, n, a)
  end

  relation sink_without_request_path(
             id: instr_id,
             func: func_id,
             api: func_id,
             sink: sink,
             source: symbol,
             permille: number
           ),
           prefer: [by: [:id, :func, :sink]]

  output sink_without_request_path

  rule sink_without_request_path(
         id: id,
         func: func,
         api: api,
         sink: s,
         source: source,
         permille: p
       ) do
    exposed_sink(id: id, func: func, api: api, sink: s)
    sink_value(func: func, sink: s, source: source, permille: p)
    not decoded_origin(id: id, func: func)
    not code_fed(id)
    not option_atom(id)
    not verification_gated(id, func)
  end

  rule sink_without_request_path(
         id: id,
         func: func,
         api: api,
         sink: s,
         source: "",
         permille: 0
       ),
       tier: 1 do
    exposed_sink(id: id, func: func, api: api, sink: s)
    not decoded_origin(id: id, func: func)
    not code_fed(id)
    not option_atom(id)
    not verification_gated(id, func)
  end

  # An atom made of an option's value (`option_value`): still a caller's, and reported,
  # with "option" as what the value is. A library takes an option as its user's
  # configuration more often than as data a request carries.
  rule sink_without_request_path(
         id: id,
         func: func,
         api: api,
         sink: {:makes_atom},
         source: "option",
         permille: 0
       ) do
    exposed_sink(id: id, func: func, api: api, sink: {:makes_atom})
    option_atom(id)
  end

  relation option_atom(id: instr_id)

  rule option_atom(id) do
    exposed_sink(id: id, func: func, sink: {:makes_atom})
    option_value(id, func)
  end

  @doc """
  A code sink no request reaches whose source argument a caller's data decides: the
  stronger tier, reported apart from the bare reachable-from-exports case, the way the
  subprocess and decompression sinks name "a caller's input". Export reach keeps the
  weaker finding for every other code sink.
  """
  relation code_fed(id: instr_id)

  rule code_fed(id) do
    exposed_sink(id: id, sink: {:runs_code})
    caller_input(id)
  end

  relation code_caller_fed(
             id: instr_id,
             func: func_id,
             api: func_id,
             sink: sink,
             source: symbol,
             permille: number
           ),
           prefer: [by: [:id, :func]]

  output code_caller_fed

  rule code_caller_fed(
         id: id,
         func: func,
         api: api,
         sink: {:runs_code},
         source: source,
         permille: p
       ) do
    exposed_sink(id: id, func: func, api: api, sink: {:runs_code})
    caller_input(id)
    sink_value(func: func, sink: {:runs_code}, source: source, permille: p)
  end

  rule code_caller_fed(
         id: id,
         func: func,
         api: api,
         sink: {:runs_code},
         source: "",
         permille: 0
       ),
       tier: 1 do
    exposed_sink(id: id, func: func, api: api, sink: {:runs_code})
    caller_input(id)
  end

  @doc """
  A deserialization no request reaches whose bytes are, on every path, a BEAM file's own
  terms (`artifact`) or a file under the project's build directories (`build`): the
  analyzed code's or the build's, not a caller's (`decoded_origin`). Reported apart, at a
  lower tier: :safe cannot decode a beam's terms, which name atoms and funs this node
  lacks, and the remedy is isolation, not an option. A request's path keeps its finding:
  a beam a request hands in is the request's.
  """
  relation artifact_decode(
             id: instr_id,
             func: func_id,
             api: func_id,
             origin: decoded_origin_kind,
             safety: decode_safety
           )

  output artifact_decode

  rule artifact_decode(id: id, func: func, api: api, origin: origin, safety: safety) do
    unsafe_safety_class(safety)
    exposed_sink(id: id, func: func, api: api, sink: {:decodes, safety})
    decoded_origin(id: id, func: func, origin: origin)
    origin != "file"
  end

  @doc """
  A deserialization no request reaches whose bytes are, on every path, a file at a path
  the program's literals spell. The program chooses the file, not what is in it: its
  bytes are whoever last wrote the path. Reported at the deserialization's own tier, as
  that risk rather than a caller's.
  """
  relation fixed_file_decode(
             id: instr_id,
             func: func_id,
             api: func_id,
             path: symbol,
             safety: decode_safety
           )

  output fixed_file_decode

  rule fixed_file_decode(id: id, func: func, api: api, path: path, safety: safety) do
    unsafe_safety_class(safety)
    exposed_sink(id: id, func: func, api: api, sink: {:decodes, safety})
    decoded_origin(id: id, func: func, origin: "file", path: path)
    not verification_gated(id, func)
  end

  # The least probability, in thousandths, that a sink's input is not
  # outside data at which the prior lowers the finding. The question's
  # calibration (`Argus.Priors.Questions.ValueSource`) found that mass to
  # move most of the sinks no outsider feeds and nearly none an outsider
  # does, and a stricter one to move far fewer.
  @inside_value_permille 900

  @doc """
  With priors enabled, lower severity when at least 0.9 probability places the sink's
  input outside externally supplied data. Preserve severity for request, URL, or
  peer-controlled input (`Questions.ValueSource`).
  """
  relation sink_value(func: func_id, sink: sink, source: symbol, permille: number)

  rule sink_value(func: func, sink: s, source: source, permille: p) do
    exposed_sink(func: func, sink: s)
    asked_as(s, word)
    prior_value_source(func: func, sink: word, source: source, permille: p)
    p >= @inside_value_permille
    not several_sinks(func)
  end

  @doc """
  The word the value prior knows a sink by (`prior_value_source`'s `sink`, a part of
  the subject it recorded). It asks one question of every code_execution call,
  subprocesses included, and none of a decompression.
  """
  relation asked_as(sink: sink, word: symbol)

  facts asked_as: [
          {{:makes_atom}, "atom"},
          {{:runs_code}, "code"},
          {{:runs_command}, "code"}
        ]

  rule asked_as({:decodes, safety}, "deserialization"), do: unsafe_safety_class(safety)

  # Atom creation from external caller data
  #
  # For sinks outside request reach, trace the argument back to exported API parameters
  # through `sink_arg_derived`, `sink_reads`, and `call_arg_reads`. Include client
  # messages forwarded into server parameters. Export reach alone proves only liveness.
  # Exclude runtime callbacks receiving the program's own state, start arguments, or
  # names.
  instance atom_input = ParamReadsReach

  rule atom_input.seed(func, pos, id) do
    sink(id: id, func: func, kind: {:makes_atom})
    sink_arg_derived(id: id, func: func, arg_pos: 0, param_pos: pos)
  end

  rule atom_input.seed(func, p, id) do
    sink(id: id, func: func, kind: {:makes_atom})
    sink_reads(site: id, func: func, arg_pos: 0, origin: {:param, p})
  end

  # Made of what a local helper returns of its own parameter.
  rule atom_input.seed(func, p, id) do
    sink(id: id, func: func, kind: {:makes_atom})
    sink_reads(site: id, func: func, arg_pos: 0, origin: {:call, g})
    returns_reads(g, {:param, n})
    call_arg_reads(caller: func, callee: g, arg_pos: n, origin: {:param, p})
  end

  rule atom_input.reaches(f, p, t) do
    message_param(f, p, h)
    atom_input.reaches(h, 0, t)
  end

  @doc """
  A client's call or cast at `id` carries a message derived from parameter pos to a
  server, whose handler receives the message as its first parameter. Matched by site:
  the message of one call goes to that call's server, not to every server the client
  calls.
  """
  relation message_param(client: func_id, pos: number, callback: func_id)

  rule message_param(f, p, h) do
    call_arg_param(id: id, func: f, arg_pos: 1, param_pos: p)
    site_server(id: id, func: f, kind: "call", mod: {:mod, m})
    callback_function(m, "handle_call", h)
  end

  rule message_param(f, p, h) do
    call_arg_param(id: id, func: f, arg_pos: 1, param_pos: p)
    site_server(id: id, func: f, kind: "cast", mod: {:mod, m})
    callback_function(m, "handle_cast", h)
  end

  # A message sent to a server's pid or name, which its handle_info/2 takes first: a
  # `send` instruction's (send_arg_param), or `Process.send/3`'s and `:erlang.send/2,3`'s
  # second argument.
  rule message_param(f, p, h) do
    sent_param(id, f, p)
    site_server(id: id, func: f, kind: "info", mod: {:mod, m})
    callback_function(m, "handle_info", h)
  end

  relation sent_param(id: instr_id, func: func_id, param: number)

  rule sent_param(id, f, p), do: send_arg_param(id, f, p)

  rule sent_param(id, f, p) do
    call_arg_param(id: id, func: f, arg_pos: 1, param_pos: p)
    call_site_target(id: id, func: f, api_kind: "info")
  end

  @doc """
  The server module a call or cast at `id` reaches: the one it names, or the
  callback module of a points-to resolves its target to (a pid the client
  was handed or started).
  """
  relation site_server(id: instr_id, func: func_id, kind: symbol, mod: module)

  rule site_server(id: id, func: f, kind: "call", mod: m) do
    sync_call_site(id: id, caller_func: f, callee_mod: m)
    m != {:dynamic}
  end

  rule site_server(id: id, func: f, kind: "cast", mod: m) do
    async_cast_site(id, f, m)
    m != {:dynamic}
  end

  rule site_server(id: id, func: f, kind: kind, mod: m) do
    call_site_target(id: id, func: f, api_kind: kind, process: p)
    (kind = "call") or (kind = "cast") or (kind = "info")
    server_process(p, m)
  end

  @doc """
  The sink's argument is made of a parameter of the program's API
  (outside_api): an atom's here, a decompression's compressed data below.
  """
  relation caller_input(id: symbol)

  rule caller_input(id) do
    atom_input.reaches(func: f, target: id)
    outside_api(f)
  end

  rule caller_input(id) do
    code_input.reaches(func: f, target: id)
    outside_api(f)
  end

  # Code execution whose source argument a caller's data reaches. Traced the way atom
  # creation is: argument 0 of every code sink is the eval or template source. This does
  # not gate the finding (export reach alone keeps it, since an evaluator receives its
  # code through state the trace cannot always follow); it marks the stronger case, where
  # a caller's data is shown to decide what runs.
  instance code_input = ParamReadsReach

  rule code_input.seed(func, pos, id) do
    sink(id: id, func: func, kind: {:runs_code})
    sink_arg_derived(id: id, func: func, arg_pos: 0, param_pos: pos)
  end

  rule code_input.seed(func, p, id) do
    sink(id: id, func: func, kind: {:runs_code})
    sink_reads(site: id, func: func, arg_pos: 0, origin: {:param, p})
  end

  rule code_input.seed(func, p, id) do
    sink(id: id, func: func, kind: {:runs_code})
    sink_reads(site: id, func: func, arg_pos: 0, origin: {:call, g})
    returns_reads(g, {:param, n})
    call_arg_reads(caller: func, callee: g, arg_pos: n, origin: {:param, p})
  end

  rule code_input.reaches(f, p, t) do
    message_param(f, p, h)
    code_input.reaches(h, 0, t)
  end

  @doc """
  Every exported function is a possible external entry, even if internal callers pass
  only literals. Macros are excluded because they run at compile time on the caller's
  code, and so are exports the library's users do not call (internal_export).
  """
  relation outside_api(func: func_id)

  rule outside_api(f) do
    api_export(f)
    function_def(func: f, mod: m, name: n, arity: a)
    not runtime_callback(m, n, a)
    not build_callback(m, n, a)
    not function_def(mod: m, name: "__impl__", arity: 1)
    not internal_export(f)
  end

  @doc """
  A callback the build runs on what a party already running code in it wrote, which is
  no outside party's way in: an EEx engine's, a LiveView tag engine's and a Phoenix
  template engine's, handed a template's source at compile time (a template is code);
  a Mix SCM's, handed a dependency's metadata (Mix loads and compiles each dependency it
  fetches, so whoever writes a package's metadata runs code beside it); a Mix task's
  and a Mix compiler's. Only the callbacks: a template engine's runtime helpers
  (`Phoenix.LiveView.TagEngine.component/3`) take what the rendered page hands them.
  """
  relation build_callback(mod: module_name, name: symbol, arity: number)

  rule build_callback(m, n, a) do
    behaves_as(m, b)
    build_behaviour_callback(b, n, a)
    function_def(mod: m, name: n, arity: a)
  end

  # A compiler hook, which the compiler calls on the module being compiled: an
  # `@on_definition` hook, handed each definition's body (a story module's own code, in
  # phoenix_storybook's validators), and an `@after_compile` or `@after_verify` one.
  # (`__before_compile__` is a macro, which no export reaches anyway.) The hooks are
  # the tooling table's (`compiler_hook`), which the Tooling walk reads too.
  rule build_callback(m, n, a) do
    compiler_hook(n, a)
    function_def(mod: m, name: n, arity: a)
  end

  relation build_behaviour_callback(behaviour: symbol, name: symbol, arity: number)

  facts build_behaviour_callback: [
          {"EEx.Engine", "init", 1},
          {"EEx.Engine", "handle_body", 1},
          {"EEx.Engine", "handle_begin", 1},
          {"EEx.Engine", "handle_end", 1},
          {"EEx.Engine", "handle_text", 2},
          {"EEx.Engine", "handle_text", 3},
          {"EEx.Engine", "handle_expr", 3},
          {"Phoenix.Template.Engine", "compile", 2},
          {"Phoenix.LiveView.TagEngine", "classify_type", 1},
          {"Phoenix.LiveView.TagEngine", "void?", 1},
          {"Phoenix.LiveView.TagEngine", "handle_attributes", 2},
          {"Phoenix.LiveView.TagEngine", "annotate_body", 1},
          {"Phoenix.LiveView.TagEngine", "annotate_slot", 4},
          {"Phoenix.LiveView.TagEngine", "annotate_caller", 2},
          {"Mix.SCM", "fetchable?", 0},
          {"Mix.SCM", "format", 1},
          {"Mix.SCM", "format_lock", 1},
          {"Mix.SCM", "accepts_options", 2},
          {"Mix.SCM", "checked_out?", 1},
          {"Mix.SCM", "lock_status", 1},
          {"Mix.SCM", "equal?", 2},
          {"Mix.SCM", "managers", 1},
          {"Mix.SCM", "checkout", 1},
          {"Mix.SCM", "update", 1},
          {"Mix.Task", "run", 1},
          {"Mix.Task.Compiler", "run", 1},
          {"Mix.Task.Compiler", "manifests", 0},
          {"Mix.Task.Compiler", "clean", 0}
        ]

  @doc """
  An export the docs hide from the library's users (`@doc false`, a `@moduledoc false`
  module) that the program itself calls: a helper its own modules share, or one its
  macros and module bodies call at compile time, as `SQL.BNF` parses a fixed grammar
  into atoms. Its parameters are what the program hands it, and a documented caller's
  input still reaches the sink through the flow walk above. A hidden export nothing in
  the program calls is called from outside after all, by code a macro generates or by
  a user past the docs, and stays a way in. So does a hidden export of a module with a
  behaviour: `@impl true` hides a callback, which the behaviour's runtime calls with
  outside data. And so does one a function a quote defines calls: that generated
  function runs in the user's module on what its callers hand it.
  """
  relation internal_export(func: func_id)

  rule internal_export(f) do
    doc_hidden(f)
    call_edge(c, f)
    c != f
    function_def(func: f, mod: m)
    not unlisted_behaviour(m)
    not quoted_call_to(f, "function")
  end

  @doc """
  A module with a behaviour whose callbacks this analysis does not list. A build
  behaviour's are listed (build_callback): a hidden export of its module that is none
  of them is a helper like any other.
  """
  relation unlisted_behaviour(mod: module_name)

  rule unlisted_behaviour(m) do
    behaves_as(m, b)
    not build_callback_behaviour(b)
  end

  @doc "A behaviour whose callbacks the Tooling walk lists (`build_behaviour_callback`)."
  relation build_callback_behaviour(behaviour: symbol)

  rule build_callback_behaviour(b), do: build_behaviour_callback(behaviour: b)

  # A `__name__` hook (the convention for what generated code calls, not a user) that
  # only the top of code a macro returns calls: it runs where the macro expands, as
  # phoenix_replay's `__live_sessions__/2` builds session names in a router's body while
  # the router compiles, on the options its source writes. A hook a function the quote
  # defines calls, or one the program's runtime calls, stays a way in.
  # Known limit: a macro expanded inside a function body runs such a hook at runtime, on
  # what that function holds.
  rule internal_export(f) do
    quoted_call_to(f, "expansion")
    function_kind(func: f, kind: "dunder")
    not quoted_call_to(f, "function")
    not runtime_caller(f)
  end

  @doc """
  A quote in the program calls `func`: in a function or nested quote it defines
  (`function`), or at the top of the code a macro returns (`expansion`). A call whose
  arity is unknown names every arity.
  """
  relation quoted_call_to(func: func_id, context: quote_context)

  rule quoted_call_to(f, context) do
    quoted_call(mod: m, name: n, arity: {:arity, a}, context: context)
    function_def(func: f, mod: m, name: n, arity: a)
  end

  rule quoted_call_to(f, context) do
    quoted_call(mod: m, name: n, arity: {:any_arity}, context: context)
    function_def(func: f, mod: m, name: n)
  end

  @doc "A function other than a macro calls `func`."
  relation runtime_caller(func: func_id)

  rule runtime_caller(f) do
    call_edge(c, f)
    function_def(func: c)
    not function_kind(func: c, kind: "macro")
  end

  # A protocol implementation is an external entry when the program defines and exposes
  # the corresponding protocol function. Implementations of external protocols are
  # treated as receiving the program's own values.
  rule outside_api(f) do
    function_def(func: f, mod: m, name: n, arity: a)
    implements_protocol(m, p)
    function_def(func: pf, mod: p, name: n, arity: a)
    outside_api(pf)
  end

  @doc """
  Identify implementations of program-defined protocols through __impl__, __protocol__,
  and the protocol-prefixed module name. Combine pattern matching with a literal prefix
  check; avoid partial substring functors.
  """
  relation implements_protocol(impl: module_name, protocol: module_name)

  rule implements_protocol(m, p) do
    function_def(mod: m, name: "__impl__", arity: 1)
    function_def(mod: p, name: "__protocol__", arity: 1)
    matches?(m, p <> "[.].*")
    contains?(m, p <> ".")
  end

  @doc """
  Callbacks normally receiving program-owned values, including process callbacks and
  Broadway process_name/2. Request callbacks remain external. Exclude handle_info from
  this classification when the process may activate a socket, including unresolved
  modes: peer bytes can then supply its messages.
  """
  relation runtime_callback(mod: module_name, name: symbol, arity: number)

  rule runtime_callback(m, n, a) do
    otp_callback(func: f, mod: m, callback: n)
    message_callback(n)
    function_def(func: f, mod: m, name: n, arity: a)
    not socket_messages(m, n)
  end

  relation socket_messages(mod: module_name, callback: symbol)

  rule socket_messages(m, "handle_info") do
    socket_active(func: f, mode: mode)
    mode != {:says, "false"}
    mode != {:says, "unset"}
    function_def(func: f, mod: m)
  end

  rule runtime_callback(m, "process_name", 2) do
    behaves_as(m, "Broadway")
    function_def(mod: m, name: "process_name", arity: 2)
  end

  # Decompression from external input
  #
  # Without request reach, require compressed data derived from an exported function's
  # parameter.
  instance inflate_input = ParamReadsReach

  rule inflate_input.seed(func, pos, id) do
    sink(id: id, func: func, kind: {:inflates})
    sink_data_arg(id, func, arg)
    sink_arg_derived(id: id, func: func, arg_pos: arg, param_pos: pos)
  end

  rule inflate_input.seed(func, p, id) do
    sink(id: id, func: func, kind: {:inflates})
    sink_data_arg(id, func, arg)
    sink_reads(site: id, func: func, arg_pos: arg, origin: {:param, p})
  end

  rule caller_input(id) do
    inflate_input.reaches(func: f, target: id)
    outside_api(f)
  end

  # ── Subprocesses ─────────────────────────────────────────────────

  @doc """
  The subprocess APIs among code_execution's: what runs is a program on the host, not
  code in the node. A call is a finding where outside data chooses what runs.
  """
  relation command_api(api: func_id)

  facts command_api: [
          {{:mfa, "System", "cmd", 2}},
          {{:mfa, "System", "cmd", 3}},
          {{:mfa, ":os", "cmd", 1}},
          {{:mfa, ":os", "cmd", 2}},
          {{:mfa, "System", "shell", 1}},
          {{:mfa, "System", "shell", 2}}
        ]

  @doc """
  The arguments of a subprocess call that say what runs: the program System.cmd runs
  and its argument list, which a shell or an interpreter runs as code (a literal
  program that runs none of its arguments is no sink: code_execution leaves it out),
  and the whole command line a shell parses. A shell handed a literal script that takes
  the arguments after it as data (`command_data_args`) runs nothing those arguments
  say. Known limits: an option that makes a program run another (option injection),
  and an `env:` entry such as `LD_PRELOAD`, are not arguments that say what runs here.
  """
  relation command_arg(id: instr_id, pos: number)

  rule command_arg(id, 0) do
    code_execution(id: id, api: api)
    command_api(api)
  end

  rule command_arg(id, 1) do
    code_execution(id, func, {:mfa, "System", "cmd", _})
    not command_data_args(id, func)
  end

  @doc """
  A request's path to a subprocess whose program and script are made of nothing at all:
  literals, and what the environment and the configuration answer (Dependence reads a
  lookup as made of nothing). No request data, and no other source, reaches what runs.
  """
  relation fixed_command_path(id: instr_id, evidence: evidence)

  rule fixed_command_path(id, evidence) do
    sink(id: id, func: func, kind: {:runs_command})
    reached_by_request(id: id, func: func, evidence: evidence)
    evidence != "flow"
    not command_varies(id)
  end

  @doc """
  Something reaches what the subprocess runs: a parameter, a call's or a shared-state
  operation's result (Dependence's sources), or an unresolved fun's result.
  """
  relation command_varies(id: instr_id)

  rule command_varies(id) do
    command_arg(id, pos)
    sink_reads(site: id, arg_pos: pos)
  end

  rule command_varies(id) do
    command_arg(id, pos)
    sink_arg_derived(id: id, arg_pos: pos)
  end

  rule command_varies(id) do
    command_arg(id, pos)
    call_arg_runtime(id: id, pos: pos)
  end

  # Without a request path, the parameters of the program's API that reach what runs.
  instance command_input = ParamReadsReach

  rule command_input.seed(func, pos, id) do
    sink(id: id, func: func, kind: {:runs_command})
    command_arg(id, arg)
    sink_arg_derived(id: id, func: func, arg_pos: arg, param_pos: pos)
  end

  rule command_input.seed(func, p, id) do
    sink(id: id, func: func, kind: {:runs_command})
    command_arg(id, arg)
    sink_reads(site: id, func: func, arg_pos: arg, origin: {:param, p})
  end

  # Made of what a helper returns of its own parameter.
  rule command_input.seed(func, p, id) do
    sink(id: id, func: func, kind: {:runs_command})
    command_arg(id, arg)
    sink_reads(site: id, func: func, arg_pos: arg, origin: {:call, g})
    returns_reads(g, {:param, n})
    call_arg_reads(caller: func, callee: g, arg_pos: n, origin: {:param, p})
  end

  rule command_input.reaches(f, p, t) do
    message_param(f, p, h)
    command_input.reaches(h, 0, t)
  end

  rule caller_input(id) do
    command_input.reaches(func: f, target: id)
    command_entry(f)
  end

  @doc """
  Where a caller outside the program hands a subprocess's function its arguments: the
  program's API, or a named function the program makes a fun of (`&run/1`), which runs
  with whatever its holder hands it.
  """
  relation command_entry(func: func_id)

  rule command_entry(f), do: outside_api(f)

  rule command_entry(f) do
    closure_def(closure_func: f)
    function_def(func: f)
    not function_kind(func: f, kind: "closure")
  end

  @doc """
  A deserialization reported without a literal :safe, whose finding covers the call
  whatever its bytes hold, compressed ETF included: the compressed-ETF finding at the
  same call would report one site twice. A [:safe] decode keeps it, since :safe bounds
  no allocation. A value prior that re-tiers the deserialization re-tiers what it says
  of the compressed form with it: priors move findings, and never add one.
  """
  relation unsafe_decode_reported(id: instr_id)

  rule unsafe_decode_reported(id) do
    sink(id: id, kind: {:decodes, safety})
    safety != "atoms_only"
    request_reached_sink(id: id)
  end

  rule unsafe_decode_reported(id) do
    sink(id: id, kind: {:decodes, safety})
    safety != "atoms_only"
    exposed_sink(id: id)
  end

  # A decode behind a delegate is the delegate's caller's decode
  # (etf_decode_site stands at the caller), and its deserialization is
  # reported at the delegate: the compressed form is not said again one
  # call up.
  rule unsafe_decode_reported(id) do
    etf_decode_site(id: id)
    local_call(id: id, target: delegate)
    reported_decode_in(delegate)
  end

  @doc """
  A delegate of a decode: the function of the program a decode site calls, and the one
  that function calls in turn. It is a delegate that makes its one call and nothing
  else (`Argus.Extractors.EtfAllocation`), or a decoder the table lists that the
  program itself defines, called by its own module (Ash's
  `non_executable_binary_to_term/1`, which calls its `/2` with no options).
  """
  relation decode_delegate(func: func_id)

  rule decode_delegate(g) do
    etf_decode_site(id: id)
    local_call(id: id, target: g)
  end

  rule decode_delegate(h) do
    decode_delegate(g)
    local_call(caller: g, target: h)
  end

  @doc "The decode a delegate makes, itself or through the delegate it calls, is reported."
  relation reported_decode_in(func: func_id)

  rule reported_decode_in(f) do
    decode_delegate(f)
    remote_call(id: id, caller: f)
    unsafe_decode_reported(id)
  end

  rule reported_decode_in(f) do
    decode_delegate(f)
    local_call(caller: f, target: g)
    reported_decode_in(g)
  end

  # A signature-gated decode (secret_gated_decode) is a sink, and every sink that
  # decodes is reported by one of the two rules above: no rule of its own says so.

  # Nearby exported callers provide evidence of public reachability. An exported sink
  # function already serves as its own anchor.
  instance sink_callers = Bounded[root: func_id]
  rule sink_callers.edge(h, g), do: call_edge(g, h)

  rule sink_callers.root(func, func), do: exposed_sink(func: func)
  fact sink_callers.limit(6)

  @doc """
  The exports listed with an exposed sink's finding, one per arity a reader would look
  at, and how each relates to it: its caller's argument reaches the sink's (`input`), or,
  where no export's does, it calls into the sink's function within six calls (`calls`),
  a path that says nothing of the data.
  """
  relation sink_export(sink: instr_id, export: func_id, via: symbol)
  output sink_export

  rule sink_export(id, e, via) do
    export_frame(id, e, via)
    not forwards_to_listed_arity(id, e, via)
  end

  @doc "The candidate frames. An exported sink function already serves as its own anchor."
  relation export_frame(sink: instr_id, export: func_id, via: symbol)

  rule export_frame(id, e, "input") do
    exposed_sink(id: id, func: func)
    sink_input_export(id, e)
    e != func
  end

  rule export_frame(id, e, "calls") do
    sink_export_reach(id, e)
    not sink_input_export(sink: id)
  end

  @doc """
  An export of the program's API whose parameter reaches the sink's argument: the walks
  that found the caller's input (`caller_input`).
  """
  relation sink_input_export(sink: symbol, export: func_id)

  rule sink_input_export(id, e) do
    atom_input.reaches(func: e, target: id)
    outside_api(e)
  end

  rule sink_input_export(id, e) do
    inflate_input.reaches(func: e, target: id)
    outside_api(e)
  end

  rule sink_input_export(id, e) do
    command_input.reaches(func: e, target: id)
    outside_api(e)
  end

  rule sink_input_export(id, e) do
    code_input.reaches(func: e, target: id)
    outside_api(e)
  end

  @doc """
  The exports listed with a code sink a caller's input reaches (code_caller_fed), whose
  finding stands in for the sink_without_request_path one.
  """
  relation code_caller_export(sink: instr_id, export: func_id, via: symbol)
  output code_caller_export

  rule code_caller_export(id, e, via) do
    sink_export(id, e, via)
    code_fed(id)
  end

  @doc """
  An export at least one call above the exposed sink's function, within
  the walk's six calls.
  """
  relation sink_export_reach(sink: instr_id, export: func_id)

  rule sink_export_reach(id, e) do
    exposed_sink(id: id, func: func)
    sink_callers.calls(root: func, func: e)
    api_export(e)
  end

  @doc """
  Suppress redundant evidence frames for exports forwarding to a higher arity of
  themselves, such as default-argument wrappers, when that arity is already listed.
  """
  relation forwards_to_listed_arity(sink: instr_id, export: func_id, via: symbol)

  rule forwards_to_listed_arity(id, e, via) do
    export_frame(id, e, via)
    function_def(func: e, mod: m, name: name, arity: n)
    call_edge(e, g)
    function_def(func: g, mod: m, name: name, arity: k)
    k > n
    export_frame(id, g, via)
  end

  # HTTP routes reaching a sink
  #
  # Attach verb, path, and plug from Phoenix's __routes__/0. Route facts omit compiled
  # pipelines, so they do not establish whether the endpoint is authenticated.

  relation sink_endpoint(sink: symbol, verb: symbol, path: symbol, plug: module_name)
  output sink_endpoint

  # A sink of every kind, from the function holding it up through its
  # callers: a controller action that holds the sink is the endpoint
  # itself, and a code or command sink has its route as the others do.
  instance sink_reach = Backward[target: symbol], edge: call_edge

  rule sink_reach.seed(g, sink), do: sink_call(id: sink, func: g)

  # A controller's route names its action, a function of the controller:
  # the route is the sink's where that action holds or reaches it, and
  # not every route to the controller. A route whose action is no
  # function of its plug (a LiveView's live action) is the sink's where
  # any function of the plug reaches it.
  rule sink_endpoint(sink: sink, verb: verb, path: path, plug: plug) do
    http_route(verb: verb, path: path, plug: plug, action: action)
    routed_action(plug, action, entry)
    sink_reach.reaches(entry, sink)
  end

  rule sink_endpoint(sink: sink, verb: verb, path: path, plug: plug) do
    http_route(verb: verb, path: path, plug: plug, action: action)
    not routed_action(plug: plug, action: action)
    function_def(func: entry, mod: plug)
    sink_reach.reaches(entry, sink)
  end

  # What the plug runs for every action reaches the sink for every
  # route: `call/2`, which runs the controller's own plugs before the
  # action (RoutedSink.AtomInControllerPlug), and the `action/2` Phoenix
  # generates, which hands a result that is no conn to the controller's
  # fallback.
  rule sink_endpoint(sink: sink, verb: verb, path: path, plug: plug) do
    http_route(verb: verb, path: path, plug: plug)
    function_def(func: entry, mod: plug, name: name, arity: 2)
    (name = "call") or (name = "action")
    sink_reach.reaches(entry, sink)
  end

  @doc "The function of `plug` a route's action names: `action/2`, the action spelled as an atom."
  relation routed_action(plug: module_name, action: symbol, func: func_id)

  rule routed_action(plug, action, entry) do
    http_route(plug: plug, action: action)
    function_def(func: entry, mod: plug, name: name, arity: 2)
    action = ":" <> name
  end

  # Request-driven process growth
  #
  # A request can reach start_child under a supervisor without a cap and leave the child
  # running after the request. Repeated requests can accumulate processes. An uncapped
  # supervisor alone is not a finding, and neither is a start every path from the request
  # reaches through an admission control (started_unadmitted).

  @doc """
  Each request starts a child under an uncapped dynamic supervisor without waiting for
  completion, by a path that passes no admission control: nothing argus reads bounds
  the processes that accumulate.
  """
  relation unbounded_request_child(
             supervisor: module_name,
             child: module_name,
             via: func_id,
             kind: symbol
           )

  rule unbounded_request_child(supervisor: sup, child: child, via: via, kind: kind) do
    dynamic_child({:mod, sup}, child, via)
    uncapped_supervisor(sup)
    started_unadmitted(via, kind)
    not disabled_transport(sup)
    not waits_for_child(via, child)
  end

  relation unbounded_children_from_request(
             supervisor: module_name,
             child: module_name,
             via: func_id,
             kind: symbol
           )

  output unbounded_children_from_request

  rule unbounded_children_from_request(supervisor: sup, child: child, via: via, kind: kind) do
    unbounded_request_child(supervisor: sup, child: child, via: via, kind: kind)
  end

  @doc """
  A supervisor with no known finite or dynamic max_children cap: a DynamicSupervisor's
  own (supervisor_max_children), or one a Task.Supervisor's spec states, a literal or
  one a call reads at start (`max_children: Config.pool_size()`, task_supervisor_cap's
  "dynamic"). Dynamic option rows block this conclusion. Pid targets are not resolved
  by points-to here; inline or external supervisors without visible options are
  treated as uncapped, a known limitation.
  """
  relation uncapped_supervisor(supervisor: module_name)

  rule uncapped_supervisor(sup) do
    dynamic_child(supervisor: {:mod, sup})
    not supervisor_max_children(supervisor: sup)
    not capped_task_supervisor({:mod, sup})
  end

  relation capped_task_supervisor(supervisor: module)

  rule capped_task_supervisor(sup) do
    task_supervisor_cap(sup, limit)
    limit != "infinity"
  end

  # Admission control
  #
  # A program may bound what a request starts before the supervisor is reached: a
  # count compared with a limit, a semaphore, a pool's worker held around the start
  # (admitted_start, admitted_call: `Argus.Extractors.Admission`, one function at a
  # time). The start is reported only where some path from the request passes none:
  # where every path does, the children are bounded by the control, whatever the
  # supervisor's own cap. A control admits one pass of what it guards, so one above a
  # loop (a fun run for each element, a function that calls itself) bounds nothing below
  # it: the start is asked for a control under the loop.

  @doc """
  Every call of `callee` by `caller` is under an admission control: one `caller`
  applies itself, or the answer of a function that gives it only where a control of
  its own admits (`Limiter.admit/0` answering `:ok`).
  """
  relation admits_call(caller: func_id, callee: func_id), private: true

  rule admits_call(f, g), do: admitted_call(caller: f, callee: g)

  rule admits_call(f, g) do
    admitted_call_if(caller: f, callee: g, gate: gate, answer: answer)
    admits_by_answer(func: gate, answer: answer)
  end

  @doc "Every start in `func` is under an admission control, as admits_call's calls are."
  relation admits_start(func: func_id), private: true

  rule admits_start(f), do: admitted_start(func: f)

  rule admits_start(f) do
    admitted_start_if(func: f, gate: gate, answer: answer)
    admits_by_answer(func: gate, answer: answer)
  end

  @doc """
  A call edge whose callee may run many times for one pass of the caller: a fun the
  caller builds, which the call it is handed to may run for each element of a
  collection, or later, any number of times (but for a fun a pool's checkout runs,
  which the pool bounds); and a function that calls itself, as a loop over a list is
  written and a comprehension is compiled.
  """
  relation repeats(func: func_id, callee: func_id), private: true

  rule repeats(f, g) do
    fun_built(f, g)
    not admitted_call(caller: f, callee: g, control: "pool")
  end

  rule repeats(f, g) do
    call_edge(f, g)
    call_edge(g, g)
  end

  @doc """
  A call edge some pass of the caller takes freely, once: not every site of it is under
  a control, and the callee runs once for it.
  """
  relation open_call(func: func_id, callee: func_id), private: true

  rule open_call(f, g) do
    call_edge(f, g)
    not admits_call(f, g)
    not repeats(f, g)
  end

  # The functions that reach the start in `via` freely, once for each pass of theirs:
  # `via` starts under no control of its own, and no call on the way is under one or
  # repeats.
  instance open_start = Backward[target: func_id], edge: open_call

  rule open_start.seed(via, via) do
    dynamic_child(caller_func: via)
    not admits_start(via)
  end

  # The functions that reach the start in `via` through a loop under which no control
  # stands: from the loop up, a control admits one pass and the starts below it are
  # many, so every caller reaches it.
  instance looped_start = Backward[target: func_id], edge: call_edge

  rule looped_start.seed(f, via) do
    open_start.reaches(g, via)
    repeats(f, g)
  end

  @doc """
  A request entry of `kind` reaches the function that starts the child by a path no
  admission control bounds (open_start, looped_start). A start every path from the
  request reaches through one has no row, and is not reported.
  """
  relation started_unadmitted(via: func_id, kind: symbol)

  rule started_unadmitted(via, kind) do
    request_entry(entry, kind)
    open_start.reaches(entry, via)
  end

  rule started_unadmitted(via, kind) do
    request_entry(entry, kind)
    looped_start.reaches(entry, via)
  end

  @doc """
  The request bounds child lifetime by enumerating a task stream itself or waiting for
  the child's :DOWN. Live children are then bounded by active callers.
  """
  relation waits_for_child(via: func_id, child: module_name)

  # A stream's tasks are the children the function starts as `Task`.
  rule waits_for_child(via, child) do
    stream_only(via)
    dynamic_child(child_mod: child, caller_func: via)
    child = "Task"
  end

  rule waits_for_child(via, child) do
    dynamic_child(child_mod: child, caller_func: via)
    awaits_child_exit(via)
  end

  @doc """
  Stream-only tasks are bounded by max_concurrency when enumerated by the request's own
  process. Detached enumeration can add a new group per request. A function also
  starting tasks through other APIs remains reportable because dynamic_child is
  function-level.
  """
  relation stream_only(via: func_id)

  rule stream_only(via) do
    task_supervisor_start(func: via, operation: op)
    task_supervisor_operation(op, "stream")
    not starts_tasks_otherwise(via)
    not streams_detached(via)
  end

  relation starts_tasks_otherwise(via: func_id)

  rule starts_tasks_otherwise(via) do
    task_supervisor_start(func: via, operation: op)
    task_supervisor_operation(op, "one")
  end

  # The request reaches the stream through detached or stored-fun execution, or the
  # streaming function starts a fun that may enumerate it. Known limit: a returned stream
  # later enumerated by another process appears to run in the request.
  instance detach_reach = Backward[target: func_id], edge: call_edge

  rule detach_reach.seed(f, via) do
    task_supervisor_start(func: via, operation: op)
    task_supervisor_operation(op, "stream")
    runs_elsewhere(f, g)
    reaches_child_start(g, via)
  end

  relation streams_detached(via: func_id)

  rule streams_detached(via) do
    request_entry(func: entry)
    detach_reach.reaches(entry, via)
  end

  rule streams_detached(via) do
    task_supervisor_start(func: via, operation: op)
    task_supervisor_operation(op, "stream")
    runs_elsewhere(func: via)
  end

  @doc """
  Require evidence that a dependency's transport is enabled. Phoenix socket options are
  visible in compiled __sockets__/0 literals; runtime configuration may remain unknown.
  """
  relation transport_supervisor(supervisor: symbol, transport: socket_transport_kind)

  fact transport_supervisor("Phoenix.Transports.LongPoll.Supervisor", "longpoll")

  relation disabled_transport(supervisor: symbol)

  rule disabled_transport(sup) do
    transport_supervisor(sup, transport)
    not socket_transport(transport: transport)
  end
end
