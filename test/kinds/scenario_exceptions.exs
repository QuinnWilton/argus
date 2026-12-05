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
    name:
      "a published value's row written two calls down, by way of a helper that writes nothing",
    property: :planted,
    knobs: %{class: :published_early, complete: :helper_relay},
    reason:
      "A miss, a limit of `ets_effect_order` (extractors/ets.ex): the writer calls " <>
        "`index/2`, which does work of its own and calls `store/2`, which inserts. A " <>
        "call's arguments are named (`ets_call_arg`) only in a function whose effects " <>
        "are ordered: one that inserts itself, or calls two writers of its module. " <>
        "`index/2` is neither, so the row's key, a parameter of `store/2`, is never " <>
        "read in the writer's terms (`key_in`). With an insert of its own in " <>
        "`index/2` (`complete: :helper_chain`) it is reported."
  },
  %{
    name: "a value published by a helper, and its row written by another module",
    property: :planted,
    knobs: %{class: :published_early, publish: [:helper, :helper_literal], complete: :remote},
    reason:
      "A miss, a stated limit of `ets_effect_order` (extractors/ets.ex): a function " <>
        "with no insert of its own is ordered where it calls two functions of its " <>
        "module that insert, and which functions of another module insert is not " <>
        "known while this one is extracted. With either write in the writer itself " <>
        "the pair is reported."
  },
  %{
    name: "a process's own row checked and counted in two functions",
    property: :planted,
    knobs: %{class: :row_missing, key: :own, where: [:act_helper, :check_helper]},
    reason:
      "A miss of `CheckThenAct` (clientlib/check_then_act.ex): a key that is " <>
        "`self()` at the check and `self()` at the act is one key where a function " <>
        "holds both, and the process is the same in a helper it calls, but " <>
        "`crosses_calls` carries literals, `any()`, names and tables across a call " <>
        "and not `self()`, so the pair never meets. With the lookup and the count in " <>
        "one function it is reported."
  },
  %{
    name: "an agent started under a looked-up name by a helper that hands the answer back",
    property: :planted,
    knobs: %{class: :name_claimed, start: :agent, where: :helper},
    reason:
      "A miss, its cause not found: `Agent.start_link(fn -> %{} end, name: name)` in " <>
        "a helper that binds the answer, yields and returns it is not reported, " <>
        "however its caller takes the answer. The same helper around " <>
        "`Agent.start_link(Map, :new, [], name: name)`, which makes no fun, is " <>
        "reported, as is the start with the fun spelled in the function that looks " <>
        "the name up, and a `GenServer.start_link/3` in either place."
  },
  %{
    name: "a key looked up and registered in a registry the caller hands in",
    property: :planted,
    knobs: %{class: :child_claimed, registry: :variable, claim: :register},
    reason:
      "A miss of `names.check` and `names.act` (races/names.ex): a registry that is " <>
        "a variable is the resource `dynamic()` at the lookup and at the " <>
        "registration, and two of those are not known to be one registry, though " <>
        "here one variable holds both. With the registry named it is reported, and " <>
        "so is a child started after the lookup in the variable's registry, since a " <>
        "start_child's registry is any."
  },
  %{
    name: "a completed row read under a key taken out of a persistent term",
    property: :planted,
    knobs: %{class: :published_read, key: :of_term},
    reason:
      "A miss, its cause not found: a reader keyed by " <>
        "`:persistent_term.get(:current)` reads a value the program does not show " <>
        "the origin of, which `open_source` (races/publish_order.ex) says may be the " <>
        "published one, by its rule for a call nothing tracks the answer of. Nothing " <>
        "is reported. Keyed by `String.to_integer(text)` of its parameter the same " <>
        "reader is reported, as an export's parameter is open."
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
  }
]
