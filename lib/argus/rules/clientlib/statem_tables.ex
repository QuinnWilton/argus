defmodule Argus.Rules.Clientlib.StatemTables do
  @moduledoc """
  The shapes of what a `gen_statem` callback takes and returns, and
  the envelopes the gen behaviours wrap a message in, as facts: what
  the host's walks of a state machine read
  (`Argus.Extractors.GenStatem`, `Argus.Extractors.GenStatem.CallClauses`,
  `Argus.Extractors.TermFlow`).

  Each walk reads its table when argus is compiled, and a fact a
  package adds does not reach it.
  """

  use Herbrand.Rules, library: true

  @doc """
  An event type a state function is handed that is no call: a helper
  that passes one on redispatches an event.
  """
  relation statem_event_type(type: symbol)

  facts statem_event_type: [
          {"enter"},
          {"internal"},
          {"info"},
          {"cast"},
          {"timeout"},
          {"state_timeout"}
        ]

  @doc """
  A tag a state function's return is headed by. `form` is `bare` where
  the tag is a return on its own as well (`:keep_state_and_data`), and
  `tuple` where it only heads a tuple. `data` is the size of the tuple
  that carries the new data and no actions (`{:next_state, state,
  data}` is 3), or -1 where the return carries no data.
  """
  relation statem_return(tag: symbol, form: symbol, data: number)

  facts statem_return: [
          {"keep_state", "tuple", 2},
          {"keep_state_and_data", "bare", -1},
          {"next_state", "tuple", 3},
          {"repeat_state", "tuple", 2},
          {"repeat_state_and_data", "bare", -1},
          {"stop", "tuple", -1},
          {"stop_and_reply", "tuple", -1}
        ]

  @doc """
  A tag that heads a tuple whose elements a timeout is followed
  through (`Argus.Extractors.GenStatem`): the returns of a state
  function and `init/1`'s `:ok`. Beside `statem_return`: it holds `ok`,
  which is no state function's return, and neither `stop_and_reply`
  nor `repeat_state_and_data`.
  """
  relation statem_flow_head(tag: symbol)

  facts statem_flow_head: [
          {"keep_state"},
          {"keep_state_and_data"},
          {"next_state"},
          {"repeat_state"},
          {"ok"},
          {"stop"}
        ]

  @doc """
  An envelope a gen behaviour wraps a message in, by its tag and its
  size: a tuple of that tag and another size is a message of the
  program's own (`{:system, :reload}` is not `:sys`'s `{:system, from,
  request}`).
  """
  relation gen_envelope(tag: symbol, size: number)

  facts gen_envelope: [{"system", 3}, {"$gen_call", 3}, {"$gen_cast", 2}]
end
