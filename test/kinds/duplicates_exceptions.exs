# Pairs of findings of one kind at a helper and at its only caller that
# are two faults and not one bug said twice (test/kinds/duplicates_test.exs,
# `Argus.Test.Duplicates`): the corpus (`:kinds` for the kinds fixtures,
# `:suite` for every fixture module the suite compiles), the analysis, the
# kind, the module as that corpus names it, the two functions, and what was
# read to say so. A pair listed here must still be reported.
[
  %{
    corpus: :suite,
    analysis: :unsafe_input,
    kind: "sink_reachable/atom/fed/live_view",
    module: "Argus.Test.Fixtures.Taint.FlowLiveView",
    helper: {:order_by, 1},
    caller: {:handle_event, 3},
    reason:
      "Two sinks: the first clause of handle_event/3 makes an atom of the event's " <>
        "`name` itself, and the second hands `params[\"order_by\"]` to the helper, " <>
        "which makes an atom of that. Each is a conversion a person fixes on its own."
  }
]
