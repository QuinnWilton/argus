defmodule Argus.Rules.Clientlib.Deferral do
  @moduledoc """
  Ways to defer or retry work after init: a timer, self-message, handle_continue, or
  gen_statem timeout. `deferral_path` records the kind. Requires `Argus.Rules.Clientlib.Otp`.
  """

  use Herbrand.Rules

  relation deferral_path(mod: module_name, kind: symbol)

  rule deferral_path(mod, "timer") do
    mailbox_writer(func: f, kind: "timer")
    function_def(func: f, mod: mod)
  end

  rule deferral_path(mod, "timer") do
    mailbox_writer(func: f, kind: "timer_bare")
    function_def(func: f, mod: mod)
  end

  rule deferral_path(mod, "self") do
    mailbox_writer(func: f, kind: "self")
    function_def(func: f, mod: mod)
  end

  rule deferral_path(mod, "continue"), do: init_continues_to(mod: mod)
  rule deferral_path(mod, "continue"), do: handle_continue_clause(mod: mod)
  rule deferral_path(mod, "statem_timeout"), do: statem_timeout(mod: mod)
end
