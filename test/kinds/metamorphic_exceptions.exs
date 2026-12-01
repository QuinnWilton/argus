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
        "each of the two sites builds its key itself (`\"claim:\" <> " <>
        "String.downcase(key)`), and a key built alike at two sites is two unknown " <>
        "keys. One pure call applied alike at two sites is one key " <>
        "(`Argus.Extractors.SharedStore`); a term built around its answer is not, " <>
        "and the fix is value identity for such a term.",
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
    moved: ["Map.fetch!/2"],
    reason:
      "A helper that answers and calls nothing: `Map.fetch!(state, :timer)` moved " <>
        "into a helper is the instruction `map_get` and a return there, no call of " <>
        "another module, so the helper is no forwarder to read at its caller " <>
        "(`Argus.Pipeline.Forwarders` reads a helper that ends in a call). The field's " <>
        "read is then the helper's answer: the handler is read as arming over a " <>
        "timer it never cancelled (`timer_loop_rearmed` in place of " <>
        "`timer_cancel_without_flush`), and the cookie's decode as fed by the " <>
        "request and not as the action's own (`fed` in place of `direct`). " <>
        "Measured: this call alone, moved; the other calls of both modules move " <>
        "nothing.",
    modules: [
      "CompiledMapCalls.FetchedCookies",
      "CompiledMapCalls.ResetCancelsFetched"
    ]
  },
  %{
    relation: :extract_calls,
    otp: "28",
    moved: ["Map.put/3"],
    reason:
      "The same, on Erlang/OTP 28 alone, whose compiler writes `Map.put/3` as the " <>
        "instruction `put_map_assoc`: the helper the put is moved into answers with " <>
        "an instruction and calls nothing, so it is no forwarder, and the timer's " <>
        "reference is followed to no field of the state (the loop's finding and the " <>
        "cancel's are lost). On Erlang/OTP 29 the put is a call and the helper is " <>
        "read at its caller. Seen in the floor's run of the suite; that the put is " <>
        "the call is read off the helper, not measured by moving it alone there.",
    modules: [
      "TimerRefKept.PutIsLast",
      "TimerRefKept.PutIsLastCancelled"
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
