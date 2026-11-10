defmodule Argus.Rules.Staged.PointsToSignals do
  @moduledoc """
  The signals the points-to stage publishes (`Argus.Rules.PointsTo`),
  declared once for the stage and for the analyses that ask about
  signals (`Argus.Rules.Clientlib.Signals`), as
  `Argus.Rules.Staged.PointsTo` declares the rest of what the stage
  publishes.

  Apart from that module because only an analysis that includes
  `Argus.Rules.Clientlib.Signals` reads it, and reads it where that
  module is included: FlowLog lists a program's inputs in the order
  they are declared, which is part of the plan each program is pinned
  to (`test/herbrand/plan_pins.exs`).
  """

  use Herbrand.Rules

  @doc """
  The exit signals, monitors, links and unlinks, staged apart from the
  calls, casts and sends: only signals.dl reads them. Signal kinds
  (exit, monitor, link, unlink) are not call kinds, so a call's rows
  are the same with or without these.
  """
  relation process_signal(
             func: func_id,
             anchor: instr_id,
             site: instr_id,
             signal: symbol,
             process: symbol
           ),
           shared: true
end
