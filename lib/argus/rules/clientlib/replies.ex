defmodule Argus.Rules.Clientlib.Replies do
  @moduledoc """
  GenServer reply contracts. `answers_calls` identifies handle_call/3; `defers_reply`
  identifies noreply returns requiring a later GenServer.reply/2. Used by mailbox and
  blocking checks. Requires `Argus.Rules.Clientlib.Imports`, `Argus.Rules.Clientlib.Otp`, and
  Reply extraction for callback_return.
  """

  use Herbrand.Rules

  relation answers_calls(mod: module_name, func: func_id), private: true, inline: true

  rule answers_calls(mod, func), do: handle_call_function(mod, func)

  relation defers_reply(mod: module_name, func: func_id, id: instr_id)

  rule defers_reply(mod, func, id) do
    answers_calls(mod, func)
    callback_return(id: id, func: func, callback: "handle_call", tag: ":noreply")
  end
end
