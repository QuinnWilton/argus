defmodule Argus.Rules.Clientlib.Callbacks do
  @moduledoc """
  OTP callback classification: initialization, handlers, termination and state setters.
  Requires imports.dl and behaviours.dl.
  """

  use Herbrand.Rules

  @doc """
  Names a callback loop dispatches to. A function of this name in a
  module of a loop behaviour runs on the server's own stack.
  """
  relation callback_name(name: symbol)

  facts callback_name: [
          {"init"},
          {"handle_call"},
          {"handle_cast"},
          {"handle_info"},
          {"handle_continue"},
          {"handle_event"},
          {"handle_events"},
          {"handle_demand"},
          {"handle_subscribe"},
          {"handle_cancel"},
          {"handle_params"},
          {"handle_in"},
          {"handle_message"},
          {"handle_batch"},
          {"terminate"},
          {"mount"},
          {"code_change"},
          {"format_status"}
        ]

  @doc """
  Callbacks receiving process-owned start arguments, messages, exits, or management
  requests. Excludes callbacks carrying external request data, such as LiveView events,
  channel payloads, and Broadway/GenStage messages. Used by unsafe_input.
  """
  relation message_callback(name: symbol)

  facts message_callback: [
          {"init"},
          {"handle_call"},
          {"handle_cast"},
          {"handle_info"},
          {"handle_continue"},
          {"terminate"},
          {"code_change"},
          {"format_status"}
        ]

  @doc """
  Behaviour-specific callback names and arities avoid mistaking ordinary helpers for
  callbacks. Channel join/out run in the channel; LiveView/LiveComponent async
  callbacks run in the LiveView.
  """
  relation behaviour_callback(behaviour: symbol, name: symbol)

  facts behaviour_callback: [
          {"Phoenix.Channel", "join"},
          {"Phoenix.Channel", "handle_out"},
          {"Phoenix.LiveView", "handle_async"},
          {"Phoenix.LiveComponent", "handle_async"}
        ]

  @doc """
  A loop callback and its canonical behaviour. This relation matches names at any
  arity; consumers needing precision must check function_def arity. Same-name helpers
  can otherwise count as server code.
  """
  relation otp_callback(func: func_id, mod: symbol, callback: symbol, behaviour: symbol)

  rule otp_callback(func: func, mod: mod, callback: name, behaviour: behaviour) do
    behaves_as(mod, behaviour)
    process_behaviour(behaviour, "loop")
    function_def(func: func, mod: mod, name: name)
    callback_name(name)
  end

  rule otp_callback(func: func, mod: mod, callback: name, behaviour: behaviour) do
    behaves_as(mod, behaviour)
    process_behaviour(behaviour, "loop")
    behaviour_callback(behaviour, name)
    function_def(func: func, mod: mod, name: name)
  end

  # An unlisted declared behaviour is treated as a server when its module exposes
  # server-shaped call, cast, or info handlers.
  rule otp_callback(func: func, mod: mod, callback: name, behaviour: behaviour) do
    unlisted_server(mod)
    behaves_as(mod, behaviour)
    function_def(func: func, mod: mod, name: name)
    callback_name(name)
  end

  relation unlisted_server(mod: symbol)

  rule unlisted_server(mod) do
    behaves_as(mod: mod)
    function_def(mod: mod, name: h)
    (h = "handle_call") or (h = "handle_cast") or (h = "handle_info")
    not loop_module(mod)
  end

  relation loop_module(mod: symbol)

  rule loop_module(mod) do
    behaves_as(mod, b)
    process_behaviour(b, "loop")
  end

  @doc """
  Process modules have a recognized process behaviour or inferred server-shaped
  handlers. Merely defining init/1, as Plug or Ecto types do, does not establish
  process ownership.
  """
  relation process_behaviour_module(mod: symbol)

  rule process_behaviour_module(mod) do
    behaves_as(mod, b)
    process_behaviour(canonical: b)
  end

  rule process_behaviour_module(mod) do
    behaves_as(mod: mod)
    function_def(mod: mod, name: h)
    (h = "handle_call") or (h = "handle_cast") or (h = "handle_info")
  end

  @doc """
  init/1 of a process module — a Supervisor's included, since it runs
  inside a start sequence.
  """
  relation init_function(mod: symbol, func: func_id)

  rule init_function(mod, func) do
    function_def(func: func, mod: mod, name: "init", arity: 1)
    process_behaviour_module(mod)
  end

  @doc """
  Process callbacks root execution on the server's own stack. Client-only APIs run in
  callers. Consumers of statem_event_clause add gen_statem state entries separately.
  """
  relation process_entry(mod: symbol, func: func_id)

  rule process_entry(mod, func), do: otp_callback(func: func, mod: mod)
  rule process_entry(mod, func), do: init_function(mod, func)

  rule process_entry(mod, func) do
    function_def(func: func, mod: mod, name: "terminate", arity: 2)
    process_behaviour_module(mod)
  end

  @doc """
  Canonical GenServer-contract call and cast handlers at their expected arities.
  Includes aliases, GenStage, and process behaviours inferred from handle_call/3.
  Shared by dependency, target, and reply rules. gen_statem uses a separate contract; a
  helper module merely defining handle_call is not a server.
  """
  relation handle_call_function(mod: symbol, func: func_id)

  rule handle_call_function(mod, func) do
    function_def(func: func, mod: mod, name: "handle_call", arity: 3)
    gen_server_like(mod)
  end

  relation handle_cast_function(mod: symbol, func: func_id)

  rule handle_cast_function(mod, func) do
    function_def(func: func, mod: mod, name: "handle_cast", arity: 2)
    gen_server_like(mod)
  end

  @doc """
  Treat handle_call/3 in an unlisted server behaviour as following the usual
  request/reply contract.
  """
  relation gen_server_like(mod: symbol)

  rule gen_server_like(mod) do
    behaves_as(mod, b)
    process_behaviour(b, "gen_server_like")
  end

  rule gen_server_like(mod) do
    unlisted_server(mod)
    function_def(mod: mod, name: "handle_call", arity: 3)
  end

  @doc "Any message handler of such a server: what runs once the server is up."
  relation handler_function(mod: symbol, func: func_id)

  rule handler_function(mod, func) do
    gen_server_like(mod)
    otp_callback(func: func, mod: mod, callback: name)

    (name = "handle_call") or (name = "handle_cast") or (name = "handle_info") or
      (name = "handle_continue")
  end

  @doc "terminate/2,3 of a behaviour that calls it."
  relation terminate_callback(func: func_id, mod: symbol, behaviour: symbol)

  rule terminate_callback(func, mod, behaviour) do
    behaves_as(mod, behaviour)
    process_behaviour(behaviour, "terminating")
    function_def(func: func, mod: mod, name: "terminate")
  end

  @doc """
  Callback frequency

  `runs_again_callback` identifies repeatable request/message callbacks.
  `start_callback` identifies init, Channel join, and LiveView mount. handle_continue
  belongs to neither list: runs.dl classifies each clause by whether startup or
  repeatable handlers schedule it.
  """
  relation runs_again_callback(name: symbol, arity: number)

  facts runs_again_callback: [
          {"handle_info", 2},
          {"handle_cast", 2},
          {"handle_call", 3},
          {"handle_in", 3},
          {"handle_event", 3},
          {"handle_params", 3},
          {"handle_async", 3},
          {"handle_demand", 2}
        ]

  relation start_callback(mod: symbol, func: func_id)

  rule start_callback(mod, f), do: init_function(mod, f)

  rule start_callback(mod, f) do
    otp_callback(func: f, mod: mod, callback: "join")
    function_def(func: f, mod: mod, name: "join", arity: 3)
  end

  rule start_callback(mod, f) do
    otp_callback(func: f, mod: mod, callback: "mount")
    function_def(func: f, mod: mod, name: "mount", arity: 3)
  end

  @doc """
  Callbacks returning a GenServer's next state: call, cast, info, continue, and
  code_change. Applies to recognized GenServer wrappers. Unrecognized return shapes
  yield dynamic state; unlisted behaviours are excluded. Used for state gates and
  concurrency handoff.
  """
  relation state_setter(mod: symbol, func: func_id)

  rule state_setter(m, f) do
    behaves_as(m, "GenServer")
    function_def(func: f, mod: m, name: n, arity: a)

    ((n = "handle_call") and (a = 3)) or ((n = "handle_cast") and (a = 2)) or
      ((n = "handle_info") and (a = 2)) or ((n = "handle_continue") and (a = 2)) or
      ((n = "code_change") and (a = 3))
  end
end
