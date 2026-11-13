defmodule Argus.Rules.Clientlib.SocketActivation do
  @moduledoc """
  Where a socket is made active: its owner receives the peer's bytes and its
  close as messages. A literal active mode at a connect, open or setopts site, or one a
  caller hands a wrapper's options parameter, directly or forwarded through its own
  parameters. Options it cannot read (`dynamic`), or a setopts leaving the mode `unset`, prove nothing. Reads
  socket_active and socket_options_arg, which stage 0 derives
  (Argus.Rules.Clientlib.SocketCalls).
  """

  use Herbrand.Rules

  relation socket_active_mode(mode: symbol)

  facts socket_active_mode: [{"true"}, {"once"}, {"n"}, {"default"}]

  @doc """
  The literal a caller hands a wrapper's options parameter, directly or
  forwarded through its own parameters.
  """
  relation socket_options_needed(func: func_id, pos: number)

  rule socket_options_needed(g, p), do: socket_active(func: g, mode: "param", param: p)

  rule socket_options_needed(f, q) do
    socket_options_needed(g, p)
    call_arg_forward(caller: f, callee: g, arg_pos: p, forward_pos: q)
  end

  relation socket_options_at(
             func: func_id,
             pos: number,
             site: instr_id,
             caller: func_id,
             mode: symbol
           )

  rule socket_options_at(func: g, pos: p, site: id, caller: c, mode: mode) do
    socket_options_needed(g, p)
    socket_options_arg(id: id, caller: c, callee: g, pos: p, mode: mode)
  end

  rule socket_options_at(func: g, pos: p, site: id, caller: c, mode: mode) do
    socket_options_needed(g, p)
    call_arg_forward(caller: f, callee: g, arg_pos: p, forward_pos: q)
    socket_options_at(func: f, pos: q, site: id, caller: c, mode: mode)
  end

  @doc """
  `func` makes a socket of `transport` active at `site`: the call itself,
  or the call handing a wrapper the literal it sets.
  """
  relation socket_activation(func: func_id, site: instr_id, transport: symbol)

  rule socket_activation(f, id, t) do
    socket_active(id: id, func: f, transport: t, mode: mode)
    socket_active_mode(mode)
  end

  rule socket_activation(c, id, t) do
    socket_active(func: g, transport: t, mode: "param", param: p)
    socket_options_at(func: g, pos: p, site: id, caller: c, mode: mode)
    socket_active_mode(mode)
  end
end
