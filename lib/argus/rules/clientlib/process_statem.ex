defmodule Argus.Rules.Clientlib.ProcessStatem do
  @moduledoc """
  Add gen_statem state/event functions as process entries. Both the points-to stage and
  consuming analyses include these rows so self() and callback state use consistent
  roots. Requires otp.dl, or callbacks.dl in the stage.
  """

  use Herbrand.Rules

  rule process_entry(mod, f), do: statem_event_clause(mod: mod, func: f)
end
