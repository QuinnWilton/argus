defmodule Argus.Rules.Clientlib.InitPhase do
  @moduledoc """
  Waits that hold startup before init acknowledges its start. Shared by startup and
  blocking so each site is assigned once. This file handles RPC; global_reach.dl
  handles global operations.
  Traversal stops at init_ack or enter_loop; later work belongs to the running server.
  Included by otp.dl after calls.dl and entries.dl.
  """

  use Herbrand.Rules

  @doc """
  An edge whose calls all follow the function's own init_ack, or enter a non-returning
  behaviour loop. A pre-ack enter_loop is reported separately by startup.
  Acknowledgements performed by helpers are not tracked.
  """
  relation acked_edge(func: func_id, callee: func_id)

  rule acked_edge(f, g) do
    call_instr(f, g, id)
    start_acked(id, f)
    not unacked_call(f, g)
  end

  rule acked_edge(f, g) do
    call_edge(f, g)
    g = {:mfa, m, "enter_loop", _}
    matches?(m, ":gen_(server|statem)")
  end

  relation unacked_call(func: func_id, callee: func_id)

  rule unacked_call(f, g) do
    call_instr(f, g, id)
    not start_acked(id, f)
  end

  # init/1 functions that explicitly acknowledge startup before returning. Most GenServer
  # init callbacks instead acknowledge through their return.
  instance ack_reach = BackwardSet, edge: own_stack_edge

  rule ack_reach.seed(f), do: acked_edge(func: f)

  relation acks_in_init(init: func_id)

  rule acks_in_init(i) do
    init_function(func: i)
    ack_reach.reaches(i)
  end

  # Walk forward from explicitly acknowledging init functions, excluding post-ack edges
  # and side paths. Other init functions retain their full reachable phase.
  relation before_ack_edge(func: func_id, callee: func_id), inline: true

  rule before_ack_edge(f, g) do
    own_stack_edge(f, g)
    not acked_edge(f, g)
    not side_call(f, g)
  end

  instance before_ack = ForwardFromFunction, edge: before_ack_edge

  rule before_ack.root(i, i), do: acks_in_init(i)

  @doc """
  `init` is a process module's init/1. The RPC at `site` runs on its
  pre-acknowledgement stack, excluding detached work, logging and telemetry paths
  (side_call), and calls after the local acknowledgement (acked_edge).
  """
  relation rpc_during_init(init: func_id, site: symbol)

  # Walk backward from startup waits through same-process calls before acknowledgement.
  # Exclude side_call and acked_edge (before_ack_edge). Each instance seeds its own sites; startup's
  # own_stack uses the same walk.
  component OwnStackBeforeAck, extends: Backward do
    rule edge(f, g), do: before_ack_edge(f, g)
  end

  component OwnStackBeforeAckToFunction, extends: BackwardToFunction do
    rule edge(f, g), do: before_ack_edge(f, g)
  end

  instance init_rpc_reach = OwnStackBeforeAck

  rule init_rpc_reach.seed(g, site) do
    rpc_call(id: site, func: g)
    not start_acked(site, g)
  end

  rule rpc_during_init(init, site) do
    init_function(func: init)
    init_rpc_reach.reaches(init, site)
  end
end
