defmodule Argus.Rules.Clientlib.Entries do
  @moduledoc """
  Dependencies of init, request handlers, and continuations. Keep separate relations
  per entry so FlowLog can prune unused phases and their input facts. Requires
  `Argus.Rules.Clientlib.Otp`, especially callbacks, calls, and init_phase.
  """

  use Herbrand.Rules

  # How one module waits on another while it starts.
  type dependency_kind ::
         one_of(
           "blocking_server",
           "call",
           "cast",
           "global",
           "global_assumed",
           "global_bounded",
           "parent",
           "remote",
           "sup",
           "window_call"
         )

  @doc """
  A synchronous pre-ack init dependency holds startup. Post-ack calls do not. Keep
  same-module targets for consumers to classify rather than filtering them here.
  """
  relation init_dependency(
             mod: module_name,
             to_mod: module,
             kind: dependency_kind,
             witness: func_id
           )

  rule init_dependency(mod: mod, to_mod: to, kind: "call", witness: f) do
    init_function(mod, f)
    not acks_in_init(f)
    reaches_sync_dependency(f, to)
  end

  # For an explicitly acknowledging init/1, include its pre-ack call sites and waits
  # reached through pre-ack helpers.
  rule init_dependency(mod: mod, to_mod: to, kind: "call", witness: f) do
    init_function(mod, f)
    acks_in_init(f)
    sync_site(f, to, id)
    not start_acked(id, f)
  end

  rule init_dependency(mod: mod, to_mod: to, kind: "call", witness: f) do
    init_function(mod, f)
    acks_in_init(f)
    before_ack.reaches(f, g)
    g != f
    sync_dependency(g, to)
  end

  @doc """
  Startup window

  Acknowledgement releases the supervisor but does not guarantee later siblings are
  ready. Follow init's full reach, including detached work and post-ack calls,
  excluding logging/telemetry side paths.
  `init_window_dependency` records casts and non-blocking-start calls (`window_call`) that can
  race later siblings. Pre-ack synchronous waits belong to `init_dependency` as
  startup-blocking calls.
  """
  relation init_window_dependency(
             mod: module_name,
             to_mod: module,
             kind: dependency_kind,
             witness: func_id
           )

  instance init_window = Forward[root: func_id]

  rule init_window.edge(f, g) do
    call_edge(f, g)
    not side_call(f, g)
  end

  rule init_window.root(i, i), do: init_function(func: i)

  rule init_window_dependency(mod: mod, to_mod: to, kind: "cast", witness: i) do
    init_function(mod, i)
    init_window.reaches(i, g)
    async_dependency(g, to)
  end

  # A synchronous init_dependency already reports this peer's startup dependency. Suppress
  # weaker warnings for other calls to the same peer.
  rule init_window_dependency(mod: mod, to_mod: to, kind: "window_call", witness: i) do
    init_function(mod, i)
    init_window.reaches(i, g)
    sync_dependency(g, to)
    not init_dependency(mod: mod, to_mod: to, kind: "call")
  end

  @doc """
  A GenServer request handler waits on another process: through a
  resolved call ("call"), or only through a tag-attributed one ("tag").
  """
  relation handler_dependency(
             mod: module_name,
             callback: symbol,
             to_mod: module,
             kind: symbol,
             witness: func_id
           )

  rule handler_dependency(mod: mod, callback: "handle_call", to_mod: to, kind: "call", witness: f) do
    handle_call_function(mod, f)
    reaches_sync_dependency(f, to)
    {:mod, mod} != to
  end

  rule handler_dependency(
         mod: mod,
         callback: "handle_call",
         to_mod: {:mod, to},
         kind: "tag",
         witness: f
       ) do
    handle_call_function(mod, f)
    reaches_tag_dependency(f, to)
    mod != to
  end

  rule handler_dependency(mod: mod, callback: "handle_cast", to_mod: to, kind: "call", witness: f) do
    handle_cast_function(mod, f)
    reaches_sync_dependency(f, to)
    {:mod, mod} != to
  end

  @doc "A handle_continue reached from init/1 waits on another process."
  relation continue_dependency(mod: module_name, to_mod: module, witness: func_id)

  rule continue_dependency(mod, to, f) do
    init_continues_to(mod: mod)
    handle_continue_clause(mod: mod, func_id: f)
    reaches_sync_dependency(f, to)
    {:mod, mod} != to
  end

  # The handle_continue call leading to a wait, directly or through a helper. Anchor at
  # the call rather than the shared function head. Use an empty site if no call
  # instruction represents the path.
  rule site_request_asked(f), do: continue_dependency(witness: f)

  relation continue_site(func: func_id, to: module, site: instr_id), private: true

  rule continue_site(f, to, id) do
    continue_dependency(to_mod: to, witness: f)
    site_request(func: f, site: {:at, id}, mod: to)
  end

  relation continue_wait(mod: module_name, to: module, site: where)

  rule continue_wait(mod, to, {:at, id}) do
    continue_dependency(mod, to, f)
    continue_site(f, to, id)
  end

  rule continue_wait(mod, to, {:nowhere}) do
    continue_dependency(mod, to, f)
    not continue_site(func: f, to: to)
  end
end
