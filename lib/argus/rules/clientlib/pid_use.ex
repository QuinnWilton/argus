defmodule Argus.Rules.Clientlib.PidUse do
  @moduledoc """
  What goes to a process, as one relation for the points-to stage, which
  resolves every use, and for the analyses, which read the stage's rows.
  The calls, casts and sends are derived here. The signals are added by
  the stage itself (`Argus.Rules.Clientlib.Processes`) and, for an
  analysis that asks about them, by `Argus.Rules.Clientlib.Signals`.
  """

  use Herbrand.Rules

  @doc """
  Everything that goes to a process: a call, cast or send
  (process_call_var), and, where the program asks about signals, an exit
  signal, a monitor or a link (process_signal_var).
  """
  relation pid_use(id: instr_id, func: func_id, kind: symbol, var_kind: symbol, var: symbol)

  rule pid_use(id: id, func: f, kind: kind, var_kind: sk, var: s) do
    process_call_var(id: id, func: f, api_kind: kind, var_kind: sk, var: s)
  end
end
