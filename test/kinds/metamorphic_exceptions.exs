# The fixture modules a metamorphic relation is known not to hold of
# (test/kinds/metamorphic_test.exs), by relation and reason. A module
# listed here must still differ under its relation: the test fails when
# it stops, and the line is then removed. Modules are named as the
# fixtures name them, under `Argus.Test.Fixtures.Kinds`. `moved` names the
# calls whose move alone changes a listed module (found by moving one
# call at a time, `Argus.Test.Morph.extract_calls/2`): it is for a
# reader, and nothing checks it.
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
    moved: ["Process.send_after/3"],
    reason:
      "A miss, reproduced by hand: a timer armed for a process the function is " <>
        "handed is a timer for some other process, though every caller hands " <>
        "`self()`. With `self()` asked for in the helper the same loop is reported.",
    modules: [
      "CompiledMapCalls.ResetCancelsFetched",
      "CompiledMapCalls.ResetStoresOver",
      "MessageOfAnswer.TimerOfLiteral",
      "TimerRefKept.DropsRef",
      "TimerRefKept.HelperPutsLast",
      "TimerRefKept.HelperPutsLastCancelled",
      "TimerRefKept.PutIsLast",
      "TimerRefKept.PutIsLastCancelled"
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
      "TableHandedToHelper.SameOfTwo",
      "TupleKeyLonger.SameRival"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["Task.async/1", "Enum.each/2", "Repo.transaction/1"],
    reason:
      "A miss: the fun a call runs is read where the call is made, and a closure " <>
        "handed on through a helper is the helper's parameter: a transaction's body, " <>
        "a task's, an enumeration's, a multi's steps.",
    modules: [
      "AppliedByName.AppliesNamed",
      "AwaitedBudget.FrontOfBounded",
      "AwaitedBudget.FrontOfUnbounded",
      "GatedOnce.LeavesGateOpen",
      "TransactionEffects.CachesInside",
      "TransactionEffects.LocksInside",
      "TransactionEffects.RunsProgramInside",
      "TransactionEffects.WritesFileInside",
      "TransactionRoutes.OnAConnection",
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
        "one-line helper is read as dropped by the helper, and a release or a stop in " <>
        "a helper of its own is not paired with the stop or the release beside it " <>
        "(the pairs MonitorReleased holds are by function).",
    modules: [
      "MonitorOfAnswer.ThroughWrapper",
      "MonitorOfAnswer.WrapperTakesPayload",
      "MonitorReleased.CalleeReleases",
      "MonitorReleased.CallerReleases",
      "MonitorReleased.SiblingReleases"
    ]
  },
  %{
    relation: :extract_calls,
    moved: [":ssl.connect/3", ":ssl.handshake/2"],
    reason:
      "An imprecision: which of `:ssl.connect/3`'s forms a call is (a host and a " <>
        "port, or a socket and its options) is read from the arguments' types where " <>
        "the call is made, and a helper's parameters have none. The same for the " <>
        "options of `:ssl.handshake/2`.",
    modules: [
      "HandsOff.HandsEachTlsOff",
      "HandsOff.HandsTlsOff",
      "HandsOff.KeepsTls",
      "SocketForms"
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
      "RemotePidField.GlobalHolder"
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
      "StaticRenderHooks.ConnectedHook"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["Supervisor.init/2", "Supervisor.start_link/2"],
    reason:
      "A miss: a supervisor's children and its start are read from the call in " <>
        "`init/1` and in `start_link`, where the child list is built, and a list " <>
        "built from other calls' answers is not one term a helper can be handed.",
    modules: [
      "KeptByHelper.Sup",
      "LateConfig.AllEnvAfterStart",
      "LateConfig.EnvAfterStart"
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
      "ReadAfterAck.ReadsBeforeAck"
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
        "cuts the tie (the decode is then one call from the action, and reported as " <>
        "that).",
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
    moved: [
      "GenServer.start_link/2",
      "GenServer.start_link/3",
      ":gen_statem.start_link/3",
      "Process.whereis/1",
      "Process.register/2",
      ":ets.new/2",
      ":erlang.binary_to_term/2",
      ":rpc.multicall/4",
      "GenServer.call/2"
    ],
    reason:
      "A miss: a module, a name, a table's name or options that the call's caller " <>
        "spells are the helper's parameter where the call is, and are read as not " <>
        "known. The commonest is a server started by a helper handed its module: the " <>
        "server is then no process argus knows of, and nothing it is sent is checked " <>
        "against its clauses.",
    modules: [
      "AttributedByTag.AsksAnotherTag",
      "AttributedByTag.AsksInInit",
      "CachedSiblingPid.Together.Client",
      "CallForms.OnEach",
      "DecodeOptions.OptionsSpelledSafe",
      "DecodeOptions.OptionsSpelledWithout",
      "DemonitorFlushPaths.FlushesOnOnePath",
      "DictionaryPid.RegisteredUnderSecondName",
      "DictionaryPid.Server",
      "DownAfterArm.RetryAfterWiderClause",
      "FallbackReach.Server",
      "HandedOffTasks.SavesUnderLibraryPool",
      "HandedOffTasks.SavesUnderOwnPool",
      "HandsOff.KeepsPort",
      "HandsOff.KeepsPortsOfClosure",
      "LatePair.MachineTakesTicksAlone",
      "LatePair.TakesTicksAlone",
      "LookupCaught.CallRescuingError",
      "LookupCaught.ReturnedCatchingExit",
      "MessageFed.EvaluatesCallers",
      "MessageFed.RunsCallers",
      "MessageOfAnswer.SendOfLiteral",
      "OpenTupleRequest.TakesPairs",
      "ReceiveBesideHandler.WaitsForAnother",
      "ReleasedByAnother.Contested",
      "RequestReach.NotAPipeline",
      "RequestReach.PipelineDecodes",
      "RequestSentAhead.AskedByNothing",
      "RequestSentAhead.AskedBySendRequest",
      "RetryAfterConnect.TimerOnlyReports",
      "RetryAfterConnect.TimerReconnects",
      "RpcAnswerShape.TakesAMulticallApart",
      "RpcAnswers.FileOnPeer",
      "SetoptsMode.TurnsActive",
      "SocketWrappers.ActivatesThroughWrappers",
      "TableHandedToHelper.BothByHelpers",
      "TableHandedToHelper.Inline",
      "TableHandedToHelper.LookupByHelper",
      "TableHandedToHelper.ThroughHelper",
      "TaskHandleGoes.ReadByItsKey",
      "TaskReportsBack.SendsToOwner",
      "TransactionEffects.Health",
      "TrapInClosure.SetsInClosure",
      "UncaughtExit.CallersRescue",
      "UnknownMonitorKind.TakesPortDowns"
    ]
  },
  %{
    relation: :extract_calls,
    moved: [":ets.delete/2"],
    reason:
      "A false positive behind a helper: the delete that makes the read and the " <>
        "write no claim is looked for in the function that reads, and is in a helper.",
    modules: [
      "TupleKeyLonger.ShorterRival"
    ]
  },
  %{
    relation: :extract_calls,
    moved: [":erlang.binary_to_term/2"],
    reason:
      "A double report: the compressed-ETF finding is withheld where the unsafe " <>
        "decode is reported at the same call. A decode behind a delegate is reported " <>
        "at the delegate, and again, as compressed ETF, at the delegate's caller.",
    modules: [
      "DecodeOptions.OptionsHandedIn"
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
  }
]
