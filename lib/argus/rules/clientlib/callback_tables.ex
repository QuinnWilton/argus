defmodule Argus.Rules.Clientlib.CallbackTables do
  @moduledoc """
  The callbacks of a server behaviour that the host's walks read by
  name and arity, as facts: what each is for, and the argument holding
  the server's state.

  The rules know a callback by its name (`callback_name`,
  `message_callback`, `runs_again_callback` of
  `Argus.Rules.Clientlib.Callbacks`). A walk that reads a callback's
  code needs its arity and where its state arrives as well, and
  several walks each held a list. `callback_api` is the one list, and
  a walk is a reader of the roles `callback_reader` gives it. The
  host's views are generated from the facts here when argus is
  compiled (`Argus.CallbackTable`), and a fact a package adds does not
  reach them.
  """

  use Herbrand.Rules, library: true

  @doc """
  A callback a server behaviour runs: the parameter holding the
  server's state (0-based, -1 where the callback is handed none), and
  its role: `message` for a handler of what another process sent
  (`handle_call/3`, `handle_cast/2`, `handle_info/2`); `continue` for
  `handle_continue/2`, which the server sends itself; `init` for
  `init/1`, whose return starts the state; `upgrade` for
  `code_change/3`; `event` for `gen_statem`'s `handle_event/4`, whose
  state and data are two arguments and which is read here for its
  return alone.
  """
  relation callback_api(name: symbol, arity: number, state: number, role: symbol)

  facts callback_api: [
          {"handle_call", 3, 2, "message"},
          {"handle_cast", 2, 1, "message"},
          {"handle_info", 2, 1, "message"},
          {"handle_continue", 2, 1, "continue"},
          {"init", 1, -1, "init"},
          {"code_change", 3, 1, "upgrade"},
          {"handle_event", 4, -1, "event"}
        ]

  @doc """
  A walk of the host that reads callbacks, and a role it reads:
  `callback_tag` the callbacks whose clauses are tagged by the message
  they take (`Argus.Extractors.CallbackTag`); `reply` the callbacks
  whose return shape is a contract worth recording
  (`Argus.Extractors.Reply`); `state_gate` the handlers whose state a
  gate reads and `state_setting` the callbacks whose returns set the
  state (`Argus.Extractors.StateGate`).
  """
  relation callback_reader(reader: symbol, role: symbol)

  facts callback_reader: [
          {"callback_tag", "message"},
          {"reply", "message"},
          {"reply", "continue"},
          {"reply", "init"},
          {"reply", "event"},
          {"state_gate", "message"},
          {"state_gate", "continue"},
          {"state_setting", "message"},
          {"state_setting", "continue"},
          {"state_setting", "upgrade"},
          {"state_setting", "init"}
        ]

  @doc """
  A function name in a `gen_statem` callback module that is no state
  function: a callback the behaviour calls by that name, or a function
  the compiler adds (`Argus.Extractors.GenStatem`).
  """
  relation statem_callback_name(name: symbol)

  facts statem_callback_name: [
          {"init"},
          {"callback_mode"},
          {"handle_event"},
          {"terminate"},
          {"code_change"},
          {"format_status"},
          {"handle_common"},
          {"module_info"}
        ]
end
