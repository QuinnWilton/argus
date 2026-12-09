defmodule Argus.Schema.GenStatem do
  @moduledoc """
  Layer-2 gen_statem facts: states, transitions, timeouts, and handled event types. \
  Exposed through `Argus.Schema`.

  `Argus.Extractors.GenStatem` writes these rows, column for column in
  the order declared here, and its comment lists the relations by what
  a row says: a column changed here changes there in the same commit.
  """

  @doc "The relations, in the order `Argus.Schema.all/0` lists them."
  @spec relations() :: [Argus.Schema.declaration()]
  def relations do
    Argus.Schema.Reads.record("relations #{__MODULE__}", [
      %{
        name: :statem_module,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:callback_mode, {:one_of, :callback_mode},
           "state_functions or handle_event_function, or unknown where the code does not show it"}
        ],
        doc: "Module implementing gen_statem behaviour."
      },
      %{
        name: :statem_state,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:state, :symbol, "state atom"},
          {:site, :symbol,
           "where the state was found: the state function's ID in state_functions " <>
             "mode, the matching instruction in handle_event mode"}
        ],
        doc: "State in a gen_statem state machine."
      },
      %{
        name: :statem_insert,
        layer: 2,
        fields: [
          {:id, :instr_id, "where the action tuple is built or held"},
          {:func, :func_id, "the function holding it"},
          {:clause, {:value, :clause_tag},
           "the tag of func's clause on the paths to it (clause_call's spelling), `any()` for none"},
          {:type, {:value, :clause_tag},
           "the inserted event's type as a clause head tells it, `any()` unspelled"},
          {:content, {:value, :clause_tag},
           "the inserted event's content as a clause head tells it (its atom, or a tuple's), " <>
             "`any()` unspelled"}
        ],
        doc: """
        A constructed or literal `{:next_event, type, content}` action, whether returned \
        or not. These events run before mailbox messages and are the source of \
        `:internal` events. `{:call, from}` uses type `:call`; unresolved type or \
        content is `any()`. Recorded per clause, using event type/content tags in event \
        functions, for `Argus.Rules.Clientlib.Runs`.
        """
      },
      %{
        name: :statem_initial,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:state, :symbol, "initial state atom"}
        ],
        doc: """
        A literal initial state returned by `init/1`, one row per resolvable clause. \
        Computed states have no row. Gives reachability analysis an explicit entry \
        state.
        """
      },
      %{
        name: :statem_transition,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:from_state, :symbol, "source state"},
          {:event, :symbol, "event type"},
          {:to_state, :symbol, "target state"}
        ],
        doc: "State transition in a gen_statem."
      },
      %{
        name: :statem_helper_transition,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:func, :func_id, "the function that returns it, not a state function"},
          {:to_state, :symbol, "target state, `stop`, or `dynamic` when computed"}
        ],
        doc: """
        A helper's `next_state` or `stop` return on behalf of an unresolved caller \
        state. `keep_state` is omitted because it represents the caller's self-loop.
        """
      },
      %{
        name: :statem_target_param,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:func, :func_id, "a function that is not a state function"},
          {:pos, :number, "0-based position of the parameter its target is"}
        ],
        doc: """
        A helper's `{:next_state, target, ...}` whose target is its parameter at \
        `pos`, directly or through a helper it hands that parameter on to. Its callers \
        name the state (the values stage's `param_origin`); no transition of its own \
        is emitted.
        """
      },
      %{
        name: :statem_returns_call,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:func, :func_id, "a function of a state_functions machine"},
          {:callee, {:value, :acts_through},
           "the local function whose result it returns, or `dynamic()`"}
        ],
        doc: """
        A function of a `state_functions` machine that may return a callee's result. \
        Local calls name the callee; remote calls, applies, and throws are `dynamic()`. \
        gen_statem treats a thrown value as the callback result.
        """
      },
      %{
        name: :statem_timeout,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:state, :symbol, "state setting the timeout"},
          {:type, {:one_of, :statem_timeout_kind},
           "timeout type (state_timeout, event_timeout, generic)"},
          {:value, :symbol, "timeout value"}
        ],
        doc: "Timeout set in a gen_statem state."
      },
      %{
        name: :statem_event_clause,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:func, :func_id, "the state function or handle_event/4"},
          {:event_type, :symbol,
           "a literal event type a clause head compares the first argument to: " <>
             "'info', 'cast', 'timeout', 'state_timeout', ..., or '{call}' / '{timeout}' for tagged tuples"}
        ],
        doc: """
        A possible event type handled by a gen_statem callback. Counts every comparison \
        of the first argument, so consumers use it to check for missing handlers.
        """
      },
      %{
        name: :statem_call_unreplied,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:func, :func_id, "the state function or handle_event/4"},
          {:site, :instr_id,
           "the clause's last pattern test, or the first return of a clause that tests nothing of the call"},
          {:tag, :symbol,
           "the literal that test compares against, as inspect/1 spells it (':cancel'), " <>
             "empty when it has none, '_' for a clause that tests nothing of the call"}
        ],
        doc:
          "A {:call, from} clause returns without a reply action, without " <>
            "postponing, and without keeping `from`: the caller stays blocked. " <>
            "Pattern tests carry the previous clause's line, so `tag` is what a " <>
            "consumer with the source finds the clause head by; a clause taking " <>
            "the call by `_` has no line of its own."
      },
      %{
        name: :untested_clause,
        layer: 2,
        fields: [
          {:func, :func_id, "a function a gen_statem may hand an event"},
          {:head, :symbol,
           "the clause's head as the source spells it: " <>
             "'handle_event(_type, _event, _state, _data)'"}
        ],
        doc:
          "The first clause of a state function or of handle_event/4 that tests nothing " <>
            "of a call: every argument a variable, the event type a variable or " <>
            "`{:call, variable}`, and no guard (`Argus.Extractors.ClauseHeads`, read from " <>
            "the debug information). The bytecode has no line for such a clause, so its " <>
            "head is what a consumer with the source finds it by."
      },
      %{
        name: :statem_enter_stops,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:func, :func_id, "the state function"}
        ],
        doc:
          "The machine runs state enter calls (`state_enter` in its callback " <>
            "mode), and every enter call into this state stops it or raises: no " <>
            "other event reaches the state."
      },
      %{
        name: :statem_info_open,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:func, :func_id, "the state function or handle_event/4"},
          {:shape, {:one_of, :open_shape}, "'any' | 'tuple'"}
        ],
        doc: """
        A non-catch-all clause accepting gen_statem event content by shape without \
        testing its value or tag. Equivalent to `callback_open` for the content register \
        `{x, 1}`.
        """
      },
      %{
        name: :statem_info_tag,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:func, :func_id, "the state function or handle_event/4"},
          {:tag, :symbol, "an atom the callback compares anything to"}
        ],
        doc: """
        An atom compared anywhere in a gen_statem callback. Over-approximates content \
        tags among event types and state names; consumers check for missing tags.
        """
      },
      %{
        name: :statem_info_catchall,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:func, :func_id, "the state function or handle_event/4"}
        ],
        doc: """
        A gen_statem clause accepting any content for `:info`. After establishing that \
        event type, its body is reachable without a successful test on another register.
        """
      },
      %{
        name: :statem_event_catchall,
        layer: 2,
        fields: [
          {:mod, :module_name, "module name"},
          {:func, :func_id, "the state function or handle_event/4"}
        ],
        doc:
          "Some clause of the callback accepts any event: a body is reachable from the entry by failure branches alone."
      }
    ])
  end
end
