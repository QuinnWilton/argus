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
      "SharedClaimShapes.NormalizedByCaller"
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
    otp: "28",
    moved: ["Map.put/3"],
    reason:
      "On Erlang/OTP 28 alone, whose compiler writes `Map.put/3` in place: the " <>
        "helper the put is moved into tests its first argument for a map, updates " <>
        "it with `put_map_assoc` and returns, and in the test's other arm raises " <>
        "`badmap`. A helper with a branch is a function (`Argus.Pipeline.Forwarders` " <>
        "reads one that only forwards or only answers where it is called), and the " <>
        "timer's reference handed to it is followed to no field of the state: the " <>
        "loop's finding and the cancel's are lost. On Erlang/OTP 29 the put is a " <>
        "call and the helper forwards. Reading it in place would mean reading a " <>
        "helper whose only other arm raises, with that arm's label written into " <>
        "the caller, which is not done. Seen in the floor's run; the helper's " <>
        "instructions were read there.",
    modules: [
      "TimerRefKept.PutIsLast",
      "TimerRefKept.PutIsLastCancelled"
    ]
  },
  %{
    relation: :extract_calls,
    otp: "28",
    moved: ["Map.put/3"],
    reason:
      "On Erlang/OTP 28 alone, and the same cause as the entry above: with " <>
        "`Map.put(state.subs, ref, pid)` moved into a helper, `handle_call/3` loses " <>
        "`monitor_leak/ended`; with the `Process.monitor/1` or the `Map.delete/2` " <>
        "moved it keeps it (measured on Erlang/OTP 28.3 with Elixir 1.19.4, one call " <>
        "moved at a time). That compiler writes the put in place, so the helper tests " <>
        "its argument for a map and raises `badmap` in the other arm: a helper with a " <>
        "branch is a function, and the monitor's reference handed to it is followed " <>
        "to no record of the state, so there is no record whose drop leaves the " <>
        "monitor. On Erlang/OTP 29 the put is a call, the helper forwards, and the " <>
        "relation holds.",
    modules: [
      "Scenario.RecordForgotten.Planted"
    ]
  },
  %{
    relation: :extract_calls,
    moved: ["Process.exit/2"],
    reason:
      "A miss: with `Process.exit(pid, :kill)` moved into a helper, of any of the " <>
        "four shapes, `cancel/2` loses `ets_broad_delete/after_kill`; with the " <>
        "`:ets.new/2`, the `:ets.insert_new/2` or the `:ets.delete/2` moved it keeps " <>
        "it. The rule reads the kill and the delete in one function " <>
        "(`broad_delete`, races/broad_deletes.ex: `kills(e, f)` and " <>
        "`key_delete(d, f)`), and the exit of a helper that only forwards is not " <>
        "read where the helper is called, as its ETS operations are.",
    modules: [
      "Scenario.ClaimCleared.Planted"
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
