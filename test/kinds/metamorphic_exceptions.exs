# The fixture modules a metamorphic relation is known not to hold of
# (test/kinds/metamorphic_test.exs), by relation and reason. A module
# listed here must still differ under its relation: the test fails when
# it stops, and the line is then removed. Modules are named as the
# fixtures name them, under `Argus.Test.Fixtures.Kinds`.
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
      "B5, a miss: the claim is not reported once the helpers that read, mark or " <>
        "normalize are inlined into the claiming function, though the inlined " <>
        "function is the plain form of the same claim. Not traced to a rule.",
    modules: [
      "SharedClaimShapes.FixedKey",
      "SharedClaimShapes.NormalizedByCaller",
      "SharedClaimShapes.VerdictDecidesACall"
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
      "B5, a miss: the inlined helper leaves a closure applied in the function that " <>
        "makes it, which is not followed as running on that function's stack. The " <>
        "same code written by hand (`fun = fn -> ... end; fun.()` in `init/1`) is " <>
        "missed too.",
    modules: [
      "TrapInClosure.SetsInClosure"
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
    reason:
      "B3, a miss: `monitor_leak` follows a monitor into its caller's wait only where " <>
        "the helper's monitor call is a tail call, and where the caller's receive " <>
        "matches the reference the compiler binds a receive marker after the call, so " <>
        "it never is one. Asking instead whether the helper returns the reference " <>
        "reports a caller that waits for another monitor: the fix needs the marker as " <>
        "a fact.",
    modules: [
      "MonitorWait.LeavesMonitor"
    ]
  },
  %{
    relation: :extract_calls,
    reason:
      "An imprecision: the call's options are spelled where the call was and are the " <>
        "helper's parameter where it is, and are read as options not known.",
    modules: [
      "DecodeOptions.OptionsSpelledSafe",
      "DecodeOptions.OptionsSpelledWithout",
      "RequestReach.NotAPipeline",
      "RequestReach.PipelineDecodes",
      "SocketForms"
    ]
  },
  %{
    relation: :extract_calls,
    reason:
      "An imprecision, not triaged one by one: the finding reads the call's arguments " <>
        "or its result where the call is made, and is lost when the call is in a helper " <>
        "that is handed them.",
    modules: [
      "AppliedByName.AppliesNamed",
      "AttributedByTag.AsksAnotherTag",
      "AttributedByTag.AsksInInit",
      "AwaitedBudget.FrontOfBounded",
      "AwaitedBudget.FrontOfUnbounded",
      "CachedSiblingPid.Kept.Client",
      "CachedSiblingPid.Together.Client",
      "CallForms.OnEach",
      "CompiledMapCalls.FetchedCookies",
      "CompiledMapCalls.ResetCancelsFetched",
      "CompiledMapCalls.ResetStoresOver",
      "DemonitorFlushPaths.FlushesOnOnePath",
      "DictionaryPid.RegisteredUnderSecondName",
      "DictionaryPid.Server",
      "DictionaryTable.CapturedBySpawn",
      "DictionaryTable.HandedToSpawn",
      "DownAfterArm.InfoArmAfterCast",
      "DownAfterArm.RetryAfterWiderClause",
      "DownAfterArm.WiderClauseFirst",
      "FieldNamesake.Front",
      "FieldNamesake.Keeps",
      "GatedOnce.LeavesGateOpen",
      "GuardedArmLayout.RaisingArm",
      "HandedOffTasks.SavesUnderLibraryPool",
      "HandedOffTasks.SavesUnderOwnPool",
      "HandsOff.HandsEachTlsOff",
      "HandsOff.HandsTlsOff",
      "HandsOff.KeepsPort",
      "HandsOff.KeepsPortsOfClosure",
      "HandsOff.KeepsTls",
      "KeptByHelper.Sup",
      "LateConfig.AllEnvAfterStart",
      "LateConfig.EnvAfterStart",
      "LatePair.MachineTakesTicksAlone",
      "LatePair.TakesTicksAlone",
      "LookupCaught.CallRescuingError",
      "LookupCaught.ReturnedCatchingExit",
      "MessageFed.RunsCallers",
      "MessageOfAnswer.SendOfLiteral",
      "MessageOfAnswer.TimerOfLiteral",
      "MulticallForms.AcrossNodes",
      "MulticallForms.WithTimeout",
      "OpenTupleRequest.TakesPairs",
      "ReceiveBesideHandler.WaitsForAnother",
      "ReleasedByAnother.Contested",
      "RemotePidField.GlobalHolder",
      "RequestSentAhead.AskedByNothing",
      "RequestSentAhead.AskedBySendRequest",
      "RpcAnswerShape.TakesAMulticallApart",
      "SetoptsMode.TurnsActive",
      "SharedClaimShapes.FixedKey",
      "SharedClaimShapes.NormalizedByCaller",
      "SocketWrappers.ActivatesThroughWrappers",
      "TableHandedToHelper.BothByHelpers",
      "TableHandedToHelper.Inline",
      "TableHandedToHelper.LookupByHelper",
      "TableHandedToHelper.SameOfTwo",
      "TableHandedToHelper.ThroughHelper",
      "TaskHandleGoes.ReadByItsKey",
      "TaskReportsBack.SendsToOwner",
      "TimerRefKept.DropsRef",
      "TimerRefKept.HelperPutsLast",
      "TimerRefKept.HelperPutsLastCancelled",
      "TimerRefKept.PutIsLast",
      "TransactionEffects.CachesInside",
      "TransactionEffects.LocksInside",
      "TransactionEffects.RunsProgramInside",
      "TransactionEffects.WritesFileInside",
      "TransactionRoutes.OnAConnection",
      "TransactionRoutes.ThroughAMulti",
      "TrapInClosure.SetsInClosure",
      "TupleKeyLonger.SameRival",
      "TupleKeyLonger.ShorterRival",
      "UncaughtExit.CallersRescue",
      "UnknownMonitorKind.TakesPortDowns",
      "YieldOnUnknownStart.BodyNotRead"
    ]
  },
  %{
    relation: :extract_calls,
    reason:
      "A false positive behind a helper, not triaged one by one: what keeps the " <>
        "module quiet reads a call where it is made, and no longer sees it in a helper.",
    modules: [
      "ConfigAtoms.ConfigAlone",
      "ConfigAtoms.ConfigAloneThroughHelper",
      "DecodeOptions.OptionsHandedIn",
      "FallbackReach.Server",
      "FixedCommand.Configured",
      "MessageFed.EvaluatesCallers",
      "MonitorOfAnswer.ThroughWrapper",
      "MonitorOfAnswer.WrapperTakesPayload",
      "MonitorReleased.CalleeReleases",
      "MonitorReleased.CallerReleases",
      "MonitorReleased.SiblingReleases",
      "ReadAfterAck.ReadsAfterAck",
      "ReadAfterAck.ReadsBeforeAck",
      "RpcAnswers.AppsOnPeer",
      "RpcAnswers.FileOnPeer",
      "RpcAnswers.RelaysWithin",
      "StaticRenderHooks.ConnectedHook",
      "TransactionEffects.Health"
    ]
  },
  %{
    relation: :duplicate,
    reason:
      "By design: a call is put down to the one server with a clause for its request, " <>
        "and the copy is a second server with that clause.",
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
      "By design: the copy registers and releases the same name, and is the rival the " <>
        "original lacks.",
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
  }
]
