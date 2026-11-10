defmodule Argus.Rules.Clientlib.Signals do
  @moduledoc """
  Signal targets resolved by the points-to stage, including caller-specific helper
  parameters. Rejoin staged process_signal with call/use views here so call-only
  consumers need not read signals. Requires imports.dl and otp.dl.
  """

  use Herbrand.Rules

  rule pid_use(id: id, func: f, kind: kind, var_kind: sk, var: s) do
    process_signal_var(id: id, func: f, signal: kind, var_kind: sk, var: s)
  end

  @doc """
  Signal kinds (exit, monitor, link, unlink) are not call kinds, so a
  call's rows are the same with or without these.
  """
  relation process_signal(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             signal: symbol,
             process: symbol
           ),
           mode: :mutable

  input process_signal

  # Resolved when stage inputs are computed (Herbrand M5).
  rule process_call(func: f, anchor: a, site: id, api_kind: signal, process: p),
    extends_input: true do
    process_signal(func: f, anchor: a, site: id, signal: signal, process: p)
  end

  @doc """
  The exit signal, monitor, link or unlink at `id` in `func` may go to
  `proc`.
  """
  relation signal_target(id: instr_id, func: func_id, signal: symbol, process: symbol)

  rule signal_target(id: id, func: g, signal: signal, process: p) do
    process_signal(site: id, signal: signal, process: p)
    process_signal_var(id: id, func: g, signal: signal)
  end

  @doc "A process something monitors or links to: its crash is observed."
  relation watched_process(process: symbol, how: symbol)

  rule watched_process(p, how) do
    signal_target(signal: how, process: p)
    (how = "monitor") or (how = "link")
  end

  @doc """
  An exit signal whose every resolved target the sending module started
  itself (and at least one resolved): a server stopping its own worker.
  """
  relation exit_to_own_process(id: instr_id, func: func_id)

  relation exit_to_other(id: instr_id)

  rule exit_to_other(id) do
    signal_target(id: id, func: f, signal: "exit", process: p)
    function_def(func: f, mod: m)
    not started_by_module(p, m)
  end

  rule exit_to_own_process(id, f) do
    signal_target(id: id, func: f, signal: "exit", process: p)
    function_def(func: f, mod: m)
    started_by_module(p, m)
    not exit_to_other(id)
  end
end
