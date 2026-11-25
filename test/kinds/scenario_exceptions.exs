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
    name: "B2: a claim whose read and write are both helpers handed a field's table",
    property: :planted,
    knobs: %{class: :ets_claim, table: :field, driver: false, helper: :both},
    reason:
      "A miss, a stated limit of `rows.under_field` (races.ex): a helper handed a " <>
        "field no operation of its caller reads is left with its parameter. With both " <>
        "operations in helpers the claiming function reads the field nowhere itself, " <>
        "so each helper keeps its own parameter and the two are not one table. With " <>
        "either operation in place, or a caller of the claim in view, it is reported."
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
    name: "a subscription behind a gate its clause leaves open",
    property: :planted,
    knobs: %{class: :subscribes_again, plant: :gate_left_open, via: :inline},
    reason:
      "A miss, by a stated heuristic of `repeated_subscription` (mailbox.ex, " <>
        "`state_decided`): a subscription whose run a test of the callback's state " <>
        "parameter decides is taken as guarded, whether or not the clause then closes " <>
        "the gate it tested. The same subscription in a closure handed to `Enum.each/2` " <>
        "is reported, because the closure's site is not decided by its maker's " <>
        "parameter and is held to the gate's proof (`once_site`), which fails for a " <>
        "clause that hands the state back as it came."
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
  }
]
