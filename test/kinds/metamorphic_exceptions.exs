# The fixture modules a metamorphic relation is known not to hold of
# (test/kinds/metamorphic_test.exs), by relation and reason. A module
# listed here must still differ under its relation: the test fails when
# it stops, and the line is then removed. Modules are named as the
# fixtures name them, under `Argus.Test.Fixtures.Kinds`. `moved` names the
# calls whose move alone changes a listed module (found by moving one
# call at a time, `Argus.Test.Morph.extract_calls/2`): it is for a
# reader, and nothing checks it. A reason that says "reproduced by hand"
# was confirmed with a program written for it. The others say which
# call's move changes the module and which finding it loses or gains at
# which function, both measured with that one call moved, and what of
# the call the finding reads there, which is read off the fixture and the
# rule's doc and agrees with what was measured, but is not traced through
# the rule.
[
  %{
    relation: :inline,
    reason:
      "By design: the kind says how many calls lie between the entry and the sink, " <>
        "and an inlined helper is one fewer.",
    modules: [
      "ConfigAtoms.AnswerThroughHelper",
      "ConfigAtoms.ChosenAtomThroughHelper",
      "ConfigAtoms.RespelledByHelper",
      "ConfigAtoms.RespelledOnTheWay",
      "ConfigAtoms.StoredNameThroughHelper",
      "RequestReach.ControllerAtoms",
      "RequestReach.LiveAtoms",
      "RequestReach.PipelineAtoms",
      "RequestReach.PlugAtoms"
    ]
  },
  %{
    relation: :inline,
    reason:
      "By design (B5): the helper that holds the sink is exported, so once it is " <>
        "inlined into the callback its original stays in the module with no request " <>
        "reaching it, and is reported as that beside the callback's copy.",
    modules: [
      "RequestReach.ControllerDecodes",
      "RequestReach.LiveCode",
      "RequestReach.WorkerCode"
    ]
  },
  %{
    relation: :inline,
    reason:
      "B5, a miss, reproduced by hand: with the helper that normalizes inlined, " <>
        "each of the two sites computes its key itself (`String.downcase/1` of the " <>
        "same literal or parameter), and a key computed alike at two sites is two " <>
        "unknown keys. The fix is value identity for a term two sites compute alike " <>
        "by a pure call, which the claim's key has not.",
    modules: [
      "SharedClaimShapes.FixedKey",
      "SharedClaimShapes.NormalizedByCaller",
      "SharedClaimShapes.VerdictDecidesACall"
    ]
  },
  %{
    relation: :inline,
    reason:
      "By design: inlined, each caller holds its own copy of the helper's call and " <>
        "spells its own term there, so callers that differ, or that the module's API " <>
        "hides, are each read with what they hand.",
    modules: [
      "HandedByCallers.CallerOutOfView",
      "HandedByCallers.CallersDiffer",
      "HandedByCallers.ConnectsWithEither",
      "HandedByCallers.HandedAsAFun",
      "HandedByCallers.HelperStartsAny"
    ]
  },
  %{
    relation: :inline,
    reason:
      "By design (B5): through the helper the module is kept quiet, because one " <>
        "call hands it an atom that names no state function. Inlined, each transition " <>
        "is spelled where it is made, and the state nothing moves to is reported, " <>
        "which is right.",
    modules: [
      "StatemTargets.NamesNoState"
    ]
  },
  %{
    relation: :inline,
    reason:
      "By design: the kind says where the guard is, and the callers' guard is the " <>
        "function's own once the function is inlined into its caller.",
    modules: [
      "UncaughtExit.CallersRescue"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["String.to_atom/1", "System.cmd/2"],
    reason:
      "By design: the kind says how many calls lie between the entry and the sink, " <>
        "and the helper is one more.",
    modules: [
      "ConfigAtoms.WithAChosenAtom",
      "ConfigAtoms.WithAStoredName",
      "ConfigAtoms.WithAnAnswer",
      "FixedCommand.Answered"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["Process.send_after/3", "Map.put/3"],
    reason:
      "A miss: a timer's reference is followed from its arm to where the arming " <>
        "function keeps it, by the call form of `Map.put/3` or by one helper that " <>
        "puts it. With the arm in a helper that hands the reference back and the put " <>
        "in a second helper (`HelperPutsLast`), or the `Map.put/3` itself moved into " <>
        "one that takes three arguments (`PutIsLast`), the handler's loop and its " <>
        "cancel are lost. One helper between is followed (the scenarios' " <>
        "`keep: :schedule_helper`).",
    modules: [
      "TimerRefKept.HelperPutsLast",
      "TimerRefKept.HelperPutsLastCancelled",
      "TimerRefKept.PutIsLast",
      "TimerRefKept.PutIsLastCancelled"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["Process.cancel_timer/1", "Map.fetch!/2"],
    reason:
      "An imprecision: a cancel is the stored timer's where the fetch of the field " <>
        "and the cancel are in the handler. With either in a helper the handler is " <>
        "read as arming over a timer it never cancelled, and is reported as the loop " <>
        "armed again in place of the cancel without a flush.",
    modules: [
      "CompiledMapCalls.ResetCancelsFetched",
      "Scenario.TimerCancel.Planted",
      "Scenario.TimerCancel.Repaired"
    ]
  },
  %{
    relation: :extract_calls,
    moved: [":ets.lookup/2", ":ets.insert/2", "Map.new/2"],
    reason:
      "A miss, the class of a claim whose read and write are helpers handed a " <>
        "field's table (m44 B2): an operation on a table that is the helper's " <>
        "parameter is paired with another only where the caller names the table by an " <>
        "atom every caller agrees on. A table read from a field, the process " <>
        "dictionary or a per-element site is the helper's parameter and no one table.",
    modules: [
      "DictionaryTable.CapturedBySpawn",
      "DictionaryTable.HandedToSpawn",
      "FieldNamesake.Front",
      "FieldNamesake.Keeps",
      "Scenario.RowRival.Planted",
      "TableHandedToHelper.SameOfTwo",
      "TupleKeyLonger.SameRival"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["Task.async/1", "Repo.transaction/1"],
    reason:
      "A miss: the fun a call runs is read where the call is made, and a closure " <>
        "handed on through a helper is the helper's parameter. A transaction's body " <>
        "is followed through such a wrapper (TransactionRoutes.ThroughAWrapper); a " <>
        "task's and a multi's steps are not.",
    modules: [
      "AwaitedBudget.FrontOfBounded",
      "AwaitedBudget.FrontOfUnbounded",
      "Scenario.OrphanedProgram.Planted",
      "TransactionRoutes.ThroughAMulti"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["Task.Supervisor.async/5", "Task.yield/2"],
    reason:
      "A miss: the task a yield is handed is known by the start in the same " <>
        "function, and the start's handle comes back from a helper.",
    modules: [
      "YieldOnUnknownStart.BodyNotRead"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["Process.monitor/1", "Process.demonitor/2", "GenServer.stop/1"],
    reason:
      "A false positive behind a helper: a monitor's reference handed back by a " <>
        "one-line helper is read as dropped by the helper (MonitorOfAnswer), or as " <>
        "never released, so that its `:DOWN` finds no clause (DemonitorFlushPaths: " <>
        "the caller's flushing demonitor is not the helper's), and a release or a " <>
        "stop in a helper of its own is not paired with the stop or the release " <>
        "beside it (the pairs MonitorReleased holds are by function).",
    modules: [
      "DemonitorFlushPaths.FlushesOnEveryPath",
      "MonitorOfAnswer.ThroughWrapper",
      "MonitorOfAnswer.WrapperTakesPayload",
      "MonitorReleased.CalleeReleases",
      "MonitorReleased.CallerReleases",
      "MonitorReleased.SiblingReleases",
      "Scenario.DownUnflushed.Repaired",
      "Scenario.RestartedTwice.Repaired"
    ]
  },
  %{
    relation: :extract_calls,
    moved: [
      "DynamicSupervisor.start_child/2",
      "Process.whereis/1",
      "GenServer.call/2",
      "Process.alive?/1"
    ],
    reason:
      "A miss: the pid a start answers is followed to its monitor, its cache or its " <>
        "probe in the function that starts or looks it up, and not out of a helper " <>
        "that hands the answer back.",
    modules: [
      "CachedSiblingPid.Kept.Client",
      "DownAfterArm.InfoArmAfterCast",
      "DownAfterArm.WiderClauseFirst",
      "RemotePidField.GlobalHolder",
      "Scenario.RestartedTwice.Planted"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["GenServer.call/2", "Phoenix.LiveView.connected?/1"],
    reason:
      "By the call's place: a try, a catch or a guard is read as covering the calls " <>
        "written under it, and the call is now the helper's. A call that exits inside " <>
        "a helper is the helper's exit (reported or withheld there), and a hook's " <>
        "`connected?/1` test in a helper guards nothing in the hook.",
    modules: [
      "GuardedArmLayout.RaisingArm",
      "LookupCaught.CallCatchingExit",
      "Scenario.ExitUncaught.Planted",
      "Scenario.LookupUnchecked.Repaired",
      "Scenario.NoprocPartial.Planted",
      "StaticRenderHooks.ConnectedHook"
    ]
  },
  %{
    relation: :extract_calls,
    moved: [
      "Supervisor.init/2",
      "Supervisor.start_link/2",
      "ConsumerSupervisor.init/2"
    ],
    reason:
      "A miss: a supervisor's children and its start are read from the call in " <>
        "`init/1` and in `start_link`, where the child list is built, and a list " <>
        "built from other calls' answers is not one term a helper can be handed.",
    modules: [
      "KeptByHelper.Sup",
      "LateConfig.AllEnvAfterStart",
      "LateConfig.EnvAfterStart",
      "Scenario.ConsumerPermanent.Planted",
      "Scenario.LateConfig.Planted",
      "Scenario.RegistrationLost.Planted",
      "Scenario.SiblingNotRestarted.Planted",
      "Scenario.SiblingPidKept.Planted.Client",
      "Scenario.TasksOutliveOwner.Planted.Owner"
    ]
  },
  %{
    relation: :extract_calls,
    moved: [":proc_lib.init_ack/1"],
    reason:
      "By the call's place in `init/1`: what a start does before and after its " <>
        "acknowledgement is ordered within the function that acknowledges, and the " <>
        "acknowledgement or the read is in a helper.",
    modules: [
      "ReadAfterAck.ReadsAfterAck",
      "ReadAfterAck.ReadsBeforeAck",
      "Scenario.ReadHoldsStart.Planted",
      "Scenario.ReadHoldsStart.Repaired"
    ]
  },
  %{
    relation: :extract_calls,
    moved: [":erpc.call/2", ":rpc.multicall/4"],
    reason:
      "An imprecision: an rpc's target and its answer's use are read at the call. " <>
        "Behind a helper the fun an `:erpc.call/2` runs is a parameter, so the wait " <>
        "is reported though the fun is one that returns; and a multicall's module and " <>
        "function, handed in, are checked against no definition.",
    modules: [
      "MulticallForms.AcrossNodes",
      "MulticallForms.WithTimeout",
      "RpcAnswers.AppsOnPeer",
      "RpcAnswers.RelaysWithin"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["Application.get_env/3"],
    reason:
      "A false positive behind a helper: a value read from the application's " <>
        "configuration is known as configuration where the read is made, and not as " <>
        "the answer of a helper that makes it.",
    modules: [
      "ConfigAtoms.ConfigAlone",
      "ConfigAtoms.ConfigAloneThroughHelper",
      "FixedCommand.Configured"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["Plug.Conn.fetch_cookies/2", "Map.fetch!/2", ":erlang.binary_to_term/1"],
    reason:
      "By the call's place: a cookie's verification and the decode of its bytes are " <>
        "tied within the action, and each of the three calls between them, moved out, " <>
        "cuts the tie (the decode is then reported as fed by the request, not as the " <>
        "action's own).",
    modules: [
      "CompiledMapCalls.FetchedCookies"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["String.downcase/1"],
    reason:
      "A miss, reproduced by hand: a key two sites compute alike from one literal " <>
        "(`String.downcase(\"Leader\")` written at both) is two unknown keys. A key is " <>
        "one key by its spelling, a parameter, a field, or the answer of one local " <>
        "helper called alike, and the helper's answer is no longer read once it is " <>
        "itself built from a helper's.",
    modules: [
      "SharedClaimShapes.FixedKey",
      "SharedClaimShapes.NormalizedByCaller"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["Port.open/2", ":ssl.connect/3"],
    reason:
      "A false positive behind a helper: a port or a socket opened by a helper and " <>
        "handed to another process is still read as its opener's, and what it " <>
        "delivers as sent to the opener.",
    modules: [
      "HandsOff.HandsEachPortOff",
      "HandsOff.HandsEachTlsOff",
      "HandsOff.HandsPortOff",
      "HandsOff.HandsTlsOff"
    ]
  },
  %{
    relation: :extract_calls,
    moved: [":ssl.handshake/2"],
    reason:
      "A false positive behind a helper: `verify: :verify_none` spelled at a " <>
        "server's handshake is the server's option, which asks its clients for no " <>
        "certificate. Spelled in a function that hands it to a helper, it is a " <>
        "mention of `verify_none` with no call beside it to say whose it is, and is " <>
        "reported as verification turned off.",
    modules: [
      "SocketForms"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["GenServer.start_link/3"],
    reason:
      "A miss: a table a server's `start_link` makes is the starting process's where " <>
        "the function that makes it also starts the server. With the start moved " <>
        "into a helper the function makes a table and calls a helper, and " <>
        "`ets_created_in_start` is lost (measured: the start alone, moved).",
    modules: [
      "Scenario.TableInStart.Planted"
    ]
  },
  %{
    relation: :extract_calls,
    moved: [":global.register_name/2", ":global.register_name/3"],
    reason:
      "A miss: `init/1` blocks on its peers where it registers with `:global` " <>
        "itself. With the registration moved into a helper `blocks_on_peer/init_remote` " <>
        "is lost (measured: the registration alone, moved), though the structure " <>
        "analysis still reports the name's risk at the helper.",
    modules: [
      "Scenario.GlobalUnresolved.Planted",
      "Scenario.GlobalUnresolved.Repaired"
    ]
  },
  %{
    relation: :duplicate,
    reason:
      "By design: a call is put down to the one server with a clause for its " <>
        "request, and the copy is a second server with that clause.",
    modules: [
      "AttributedByTag.AsksInInit"
    ]
  },
  %{
    relation: :duplicate,
    reason:
      "By design: the copy registers the same name, so two processes do claim it. " <>
        "Reported once for the pair, at the module that sorts first (B6).",
    modules: [
      "DictionaryPid.RegisteredFromDictionary",
      "DictionaryPid.RegisteredUnderSecondName",
      "NameOfReceivedPid.TakesInCallback",
      "NameOfReceivedPid.TakesInReceive"
    ]
  },
  %{
    relation: :duplicate,
    reason:
      "By design: the copy registers and releases the same name, and is the rival " <>
        "the original lacks.",
    modules: [
      "ReleasedByAnother.Uncontested"
    ]
  },
  %{
    relation: :duplicate,
    reason:
      "By design: the copy works on the same named table, from another process than " <>
        "the table's owner.",
    modules: [
      "TupleKeyLonger.SameRival",
      "TupleKeyLonger.ShorterRival"
    ]
  },
  %{
    relation: :no_debug_info,
    reason:
      "By design: who wrote a function is read from the debug information " <>
        "(`macro_written`), and without it the `handle_info/2` that `use GenServer` " <>
        "defines is read as a catch-all the module wrote: the message is still " <>
        "reported as unhandled, as dropped by a catch-all and not by GenServer's " <>
        "default.",
    modules: [
      "RequestSentAhead.AskedByNothing",
      "RequestSentAhead.AskedBySendRequest"
    ]
  }
]
