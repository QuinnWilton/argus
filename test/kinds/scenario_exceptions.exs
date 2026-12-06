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
    name: "a row of counters first made, its read or its insert in a helper",
    property: :planted,
    knobs: %{class: :row_harm, harm: :clobber_array, helper: [:check, :act, :accessors]},
    reason:
      "A miss, its cause not traced: a lookup that finds no row decides an insert of " <>
        "`{key, :atomics.new(1, signed: false)}`, which lands over the array another " <>
        "process made and counted in. With the lookup and the insert in one function " <>
        "it is reported (`clobber`, races/ets_rows.ex); with either in a helper, of " <>
        "one line or with work of its own, nothing is. The other harms are reported " <>
        "through the same helpers, but for a minted value's write."
  },
  %{
    name: "a minted value written by a helper handed it",
    property: :planted,
    knobs: %{class: :row_harm, harm: [:minted, :minted_helper], helper: [:act, :accessors]},
    reason:
      "A miss, its cause not traced: a value minted where no row was found is " <>
        "handed out and written by `write_row(key, token)`, a helper of one line or " <>
        "with work of its own, and two callers hand out two values. With the insert in the function " <>
        "that mints, or with the lookup in a helper, it is reported (`minted`, " <>
        "races/ets_rows.ex)."
  },
  %{
    name: "a Mnesia claim, or a record taken, inside a dirty activity",
    property: :planted,
    knobs: %{class: :record_pair, form: :activity, harm: [:claim, :delete_takes]},
    reason:
      "A miss, its cause not traced: inside `:mnesia.async_dirty/1` the pair is in a " <>
        "fun, and what the read decided (`:ok` or `{:error, :taken}`, the job taken) " <>
        "leaves by the fun's answer. A claim is then reported as nothing, or beside " <>
        "another module's writer as a `fill`, which a second claimant's `:ok` is " <>
        "not; a record taken is not reported. With `dirty_read` and `dirty_write` in " <>
        "the function itself both are reported, and the other harms are reported " <>
        "inside the activity."
  },
  %{
    name: "a Mnesia default written over a count, inside a dirty activity",
    property: :planted,
    knobs: %{class: :record_pair, form: :activity, harm: :fill, runner: :api},
    reason:
      "A miss, its cause not traced: `get/1` writes a default where it read no " <>
        "record and `bump/1` counts in the record, each inside " <>
        "`:mnesia.async_dirty/1`. Nothing is reported. With the dirty operations in " <>
        "the functions themselves it is, and so it is inside the activity where a " <>
        "server runs `get/1` and another module writes the table."
  },
  %{
    name: "a rival's delete in an accessor handed its caller's own pid",
    property: :repaired,
    knobs: %{class: :row_rival, rival: :accessor, repair: :own_row},
    reason:
      "A false positive: `Store.remove(self())` deletes the row under the caller's " <>
        "pid, which no `{:collected, id, name}` names, and spelled in the rival " <>
        "itself that delete is quiet (`keys_apart`: a pid is no tuple). Through the " <>
        "accessor the key is its parameter, which may be any term: what a caller " <>
        "hands is known where it builds a tuple (`caller_tuple`) and not where it " <>
        "hands `self()`."
  },
  %{
    name: "a rival's delete in an accessor handed a tuple of another shape",
    property: :repaired,
    knobs: %{class: :row_rival, rival: :accessor, repair: :other_key},
    reason:
      "A false positive: `Store.remove({id, :meta})` deletes a row no " <>
        "`{:collected, id, name}` names, and spelled in the rival itself that delete " <>
        "is quiet (`tuple_elements_apart`). Through the accessor the key is the " <>
        "tuple its caller builds (`caller_tuple`, races/ets_rows.ex), which keeps " <>
        "nothing of the tuple's shape, so only a key that is no tuple is apart from it."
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
