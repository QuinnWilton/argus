defmodule Argus.Rules.Clientlib.PidUse do
  @moduledoc """
  What goes to a process, and which process it may go to, each as one
  relation for the points-to stage, which resolves every use, and for the
  analyses, which read the stage's rows. The calls, casts and sends of
  pid_use are derived here. Its signals are added by the stage itself
  (`Argus.Rules.Clientlib.Processes`) and, for an analysis that asks
  about them, by `Argus.Rules.Clientlib.Signals`.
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

  @doc """
  A use of a pid (pid_use) that may go to `process`: `func` calls, casts,
  sends to or signals it at `site`, directly or through a helper it hands
  the pid, in which case `anchor` is its call into the helper. Of one
  kind, these are the rows of process_call or of process_signal.

  The points-to stage derives it in its fixpoint and publishes the two
  kinds apart. An analysis reads it as what the stage published: the
  calls, casts and sends, and the signals where it includes
  `Argus.Rules.Clientlib.Signals`.
  """
  relation pid_target(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             kind: symbol,
             process: symbol
           )
end
