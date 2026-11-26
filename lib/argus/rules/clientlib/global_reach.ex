defmodule Argus.Rules.Clientlib.GlobalReach do
  @moduledoc """
  Global operations that hold a caller. `global_path(func, call, site)` identifies the
  operation and func's first call toward it, or an empty call for a site-less edge.
  Shared by startup and blocking to assign each finding once.
  Traverse backward through same-process and awaited-task edges, excluding
  logging/telemetry and post-ack work. Literal first arguments narrow dispatcher
  clauses; other arguments use full function reach.
  Requires `Argus.Rules.Clientlib.Imports` and `Argus.Rules.Clientlib.Otp`.
  """

  use Herbrand.Rules

  relation global_path(func: func_id, call: where, site: instr_id)

  @doc """
  A :global call on init/1's stack holds up supervisor startup. This complements RPC
  tracking in `Argus.Rules.Clientlib.InitPhase`.
  """
  relation global_call_during_init(init: func_id, site: instr_id)

  rule global_call_during_init(init, site) do
    init_function(func: init)
    global_path(func: init, site: site)
  end

  rule global_path(f, {:at, site}, site) do
    global_operation(id: site, func: f)
    not start_acked(site, f)
  end

  # Direct calls stay on f's stack. Site-less edges, such as closures, stay only when
  # runs_elsewhere does not classify them as detached.

  rule global_path(f, {:at, id}, site) do
    call_instr(f, g, id)
    not side_call(f, g)
    not acked_edge(f, g)
    global_path(func: g, site: site)
    not literal_first(func: f, callee: g)
  end

  rule global_path(f, {:at, id}, site) do
    call_instr(f, g, id)
    not side_call(f, g)
    not acked_edge(f, g)
    literal_first(f, g, a)
    global_path(g, s, site)
    clause_of(g, s, c)
    (c = a) or (c = "any") or clause_event(func: g, tag: c, type: a)
  end

  rule global_path(f, {:nowhere}, site) do
    call_edge(f, g)
    not call_instr(func: f, callee: g)
    not runs_elsewhere(f, g)
    not side_call(f, g)
    not acked_edge(f, g)
    global_path(func: g, site: site)
  end

  rule global_path(f, {:at, id}, site) do
    awaits_task(f, id, runs)
    not start_acked(id, f)
    global_path(func: g, site: site)
    runs = {:runs_function, g}
  end

  @doc """
  The first-argument tag the clause holding `call` serves, or "any" for
  a call every clause shares, or a hop with no call.
  """
  relation clause_of(func: func_id, call: where, tag: symbol)

  rule clause_of(g, s, tag) do
    global_path(func: g, call: s)
    clause_at(s, g, tag)
  end

  # Derived inside `global_path`'s recursion: the fallback negates `clause_at`, which
  # lies below it.
  rule clause_of(g, s, "any") do
    global_path(func: g, call: s)
    not clause_at(site: s, func: g)
  end
end
