# The scenarios argus is known to get wrong (test/kinds/scenarios_test.exs,
# `Argus.Test.Scenarios`): knob values, the property a scenario with those
# values fails, and why. A scenario an entry matches must fail that
# property: the test fails when one stops, and the entry is then narrowed
# or removed. A knob given a list matches any of its values.
[
  %{
    name: "B1: a claim on a per-element site's table, its callers out of view",
    property: :planted,
    knobs: %{class: :ets_claim, table: :sliced, driver: false},
    reason:
      "A miss, a stated blind spot of `race_table` (races.ex): a table known only by " <>
        "its field is the per-element site's only where an operation in view reads the " <>
        "site's table from two fields. With no caller of the claim in view the site is " <>
        "not sliced, both operations keep the field's name, and nothing says that " <>
        "table is public. With a `run/1` that makes the tables and claims, it is " <>
        "reported. A rule tying a field to its site with no reader in view must not " <>
        "bring back the namesake fault a field's bare name had (11d96cfa)."
  },
  %{
    name: "an exit signal sent to a monitored process",
    property: :planted,
    knobs: %{class: :kills_monitored, stop: :exit_kill},
    reason:
      "A miss, left: `Process.exit(pid, :kill)` of a process the server monitors makes " <>
        "the same `:DOWN` a crash would, and is no stop to `kills_monitored_child`, " <>
        "which reads the stops of `process_stop_api` and not the exits of `exit_api`. " <>
        "The exit itself is reported (`orphan_process/exit`). Whether a deliberate " <>
        "exit belongs here turns on its reason (`:normal` sent to another process " <>
        "does nothing), which the rule would have to read."
  },
  %{
    name: "an rpc with no timeout whose closure makes one of its own",
    property: :once,
    knobs: %{class: :rpc_unbounded, work: :relay},
    reason:
      "By design, two waits: `:erpc.call(node, fn -> :rpc.call(other, m, f, []) end)` " <>
        "waits without bound in the caller, for the peer, and in the closure, on the " <>
        "peer, for the third node. The closure is its maker's only \"caller\", and each " <>
        "call takes a timeout of its own to repair: with one on the closure's rpc " <>
        "alone the caller's wait is bounded too and nothing is reported " <>
        "(`RpcAnswers.RelaysWithin`), and with one on the caller's alone the closure's " <>
        "is still reported."
  },
  %{
    name: "a name registered with :global by a start",
    property: :planted,
    knobs: %{class: :global_unresolved, form: :start_name},
    reason:
      "A miss, left: `GenServer.start_link(m, arg, name: {:global, name})` registers " <>
        "with `:global.register_name/2` and its default resolver, which kills one " <>
        "holder at random after a partition heals, as the call spelled out does. " <>
        "`global_register_risk` reads `global_register`, the fact of a call of " <>
        "`:global.register_name/2,3`, and a start's name is `process_register`'s. A " <>
        "start has no resolver to name, so the finding's remedy (name one) is not " <>
        "this form's; reporting it would say of every globally named server that " <>
        "it should register by hand."
  },
  %{
    name: "TLS options that say nothing of verification, built by a helper that does more",
    property: :planted,
    knobs: %{class: :verify_unsaid, options: :helper_works},
    reason:
      "A miss, a stated limit of `unstated_verification` (exposure.ex): only an " <>
        "option list that is a literal in the connecting function is read as leaving " <>
        "`:verify` out, since options built elsewhere may add it out of the " <>
        "extractor's view. A list bound to a variable first is read, and so is one " <>
        "that is the whole body of a private helper, which is read where it is " <>
        "called (`Argus.Pipeline.Forwarders`). A helper that does work of its own " <>
        "is a function, and its list is built elsewhere. `verify: :verify_none` in " <>
        "such a helper's list is reported, at the helper: a setting that is there " <>
        "is evidence where one that is absent is not."
  },
  %{
    name: "a listener's verify_none, built by a helper that does more",
    property: :repaired,
    knobs: %{class: :verify_none, options: :helper_works, repair: :listener},
    reason:
      "A false positive behind a helper: `verify: :verify_none` in a list " <>
        "`:ssl.listen/2` is handed asks the listener's clients for no certificate, " <>
        "and is exempt where the list is spelled or bound in the listening function " <>
        "(`server_setting`), or is the whole body of a helper read there. A list a " <>
        "helper that is a function of its own returns is a setting returned, which " <>
        "stays reportable since a client's connect may take it too, and nothing " <>
        "reads that this helper's one caller is a listener. The same fault as " <>
        "`SocketForms` under the metamorphic `extract_calls`."
  },
  %{
    name: "a timer armed by a helper that does more before it hands the reference back",
    property: :planted,
    knobs: %{class: :timer_cancel, schedule: :helper_works},
    reason:
      "A miss: the cancel is the stored timer's only where the stored reference is " <>
        "read as an arming call's answer. A helper whose body is the arming call " <>
        "alone is read where it is called (`Argus.Pipeline.Forwarders`), and the " <>
        "reference is then the call's own. One that binds the reference, does " <>
        "something else and answers it is a function, and the timer it answers is " <>
        "not followed into the field its caller stores it in: the cancel is read " <>
        "as no stored timer's, in every shape of the class. Found by the second " <>
        "shape of a scenario's helper; not traced to the reader that would follow it."
  }
]
