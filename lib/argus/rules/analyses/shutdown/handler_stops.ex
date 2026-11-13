defmodule Argus.Rules.Analyses.Shutdown.HandlerStops do
  @moduledoc """
  Handlers stopping supervised siblings

  A stop can trigger a permanent sibling's restart or fail with noproc if supervision
  already stopped it. terminate-path calls are checked separately.
  """

  use Herbrand.Rules

  @doc """
  A handler stops a sibling the supervisor owns: the supervisor restarts
  it, or has stopped it already and the stop exits in the handler.
  """
  relation stop_of_owned_sibling(
             mod: symbol,
             handler: func_id,
             via: func_id,
             sibling: symbol,
             supervisor: symbol
           )

  rule stop_of_owned_sibling(
         mod: mod,
         handler: handler,
         via: via,
         sibling: sibling,
         supervisor: sup
       ) do
    handler_function(mod, handler)
    stops_process_of(handler, via, sibling)
    sibling(sup, mod, sibling)
  end

  @doc """
  `handler` reaches a stop of mod's process through GenServer.stop or mod's API.
  Exclude calls whose targets are all privately owned (private_stop).
  """
  relation stops_process_of(handler: func_id, via: func_id, mod: symbol)

  rule stops_process_of(h, via, m) do
    handler_function(func: h)
    stop_reach.reaches(h, via)
    stops_process(via, m)
  end

  rule stops_process_of(h, via, m) do
    handler_function(func: h)
    stop_reach.reaches(h, via)
    function_def(func: via, mod: m)
    not private_stop(h, via, m)
  end

  @doc """
  `func` stops a process with GenServer.stop, `target` the module it
  names.
  """
  relation stops_process(func: func_id, target: symbol), inline: true

  rule stops_process(f, target) do
    supervisor_call(func: f, api: "GenServer", operation: "stop", target: target)
  end

  # What reaches a function that stops a process.
  instance stop_reach = Backward
  rule stop_reach.edge(f, g), do: call_edge(f, g)

  rule stop_reach.seed(f, f), do: stops_process(func: f)

  rule teardown_touches_sibling(
         mod: mod,
         sibling: sib,
         phase: "handler",
         kind: "stop",
         via: via,
         supervisor: sup,
         handler: h,
         site: site,
         supervisor_site: sup_site
       ) do
    stop_of_owned_sibling(mod: mod, handler: h, via: via, sibling: sib, supervisor: sup)
    site_or_empty_call(h, via, site)
    supervisor_site_or_empty(sup, sup_site)
  end

  @doc "The call in `h` toward `via`, when h calls it directly; empty when it only reaches it."
  relation site_or_empty_call(func: symbol, callee: symbol, site: instr_id),
    prefer: [by: [:func, :callee]]

  rule site_or_empty_call(f, g, id), do: call_instr(f, g, id)
  rule site_or_empty_call(f, g, ""), tier: 1, do: stop_reach.reaches(f, g)

  @doc "A process `handler` hands `via` as its first parameter (points-to)."
  relation stop_arg(handler: func_id, via: func_id, process: symbol)

  rule stop_arg(h, via, p) do
    handler_function(func: h)
    call_arg_var(caller: h, callee: via, arg_pos: "0", via: "call", var_kind: sk, var: s)
    var_process(func: h, var_kind: sk, var: s, process: p)
  end

  @doc """
  Every process of sib's that `handler` hands `via` is one a function
  keeps for itself (private_process), and there is one.
  """
  relation private_stop(handler: func_id, via: func_id, sib: symbol)

  rule private_stop(h, via, sib) do
    stop_arg(h, via, p)
    server_process(p, sib)
    private_process(process: p)
    not shared_stop(h, via, sib)
  end

  @doc """
  A process of sib's that `handler` hands `via` is one no function keeps
  for itself.
  """
  relation shared_stop(handler: func_id, via: func_id, sib: symbol)

  rule shared_stop(h, via, sib) do
    stop_arg(h, via, p)
    server_process(p, sib)
    not private_process(process: p)
  end
end
