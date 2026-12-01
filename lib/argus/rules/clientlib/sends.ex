defmodule Argus.Rules.Clientlib.Sends do
  @moduledoc """
  Send destinations from staged points-to results. Requires `Argus.Rules.Clientlib.Imports` and
  `Argus.Rules.Clientlib.Otp`, which provides `Argus.Rules.Clientlib.StagedProcesses`.
  """

  use Herbrand.Rules

  @doc """
  The send may reach proc through its direct target or a parameter supplied by a caller
  (process_call).
  """
  relation send_target(id: instr_id, func: func_id, message: message, process: object)

  rule send_target(id: id, func: f, message: m, process: p) do
    process_send_var(id: id, func: f, message: m)
    call_site_target(id: id, func: f, api_kind: "info", process: p)
  end

  # Behaviour envelopes use tag and tuple size: `$gen_call`, `$gen_cast`, and `system`
  # are dispatched as calls, casts, or sys requests, not info messages. Check each send's
  # `send_envelope`; tag alone would misclassify ordinary messages such as `{:system,
  # :reload}`.
end
