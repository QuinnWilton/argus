# FlowLog's plan of each program argus ships, as a digest
# (`Herbrand.Test.Plan.digest/1`). A plan is the dataflow a program
# runs as, whatever its text: a change here is a change in what a
# program computes, or a FlowLog that plans differently. Recorded by
# `HERBRAND_RECORD_PLANS=1 mix test test/argus/herbrand/plan_pins_test.exs`;
# do not edit.
%{
  "analyses/blocking.dl" => "606fadb31772cb215147449fd332ce3f28807dce4759159c3080009747db9b16",
  "analyses/coupling.dl" => "c852cd289dac69136a090b7a98ffeec3327a8f735fb7744fd790d5f2f7aceb1d",
  "analyses/coverage.dl" => "6d8f33746fc22d6f576302be70975e8b26f968b050d174658ff10313dbcf8d1b",
  "analyses/effects.dl" => "4b9e033b78ca1d48439e3a209cfa216beaa44da1d6c81aa46114cf9a70604680",
  "analyses/ets.dl" => "7d547a76b574e2f46e2b4121ed87a8ded1a568717141ad5ce47c05537f221a50",
  "analyses/exposure.dl" => "09f20bcaec4d05d41a62715ec2b4e543c8c2b39d28274123f60e218fbbdc1fc1",
  "analyses/failure.dl" => "888be561d2a8fa60eb2a50600a9748b01b08c5ca800452bbd59980225d781972",
  "analyses/mailbox.dl" => "2c4b902d9aa14b07516d4e04bf92d9682a268637f10f502ea8b701ad0874e0b2",
  "analyses/races.dl" => "8982aa8a7797abb7b43cc3b8db2cab0d37a6b7773d8a87ffc5ebe8444d8edb4d",
  "analyses/shutdown.dl" => "d2dd27c4d643e1e341cdc4d2782476ddf26dc1d2600d82431ebe7ede65531e80",
  "analyses/startup.dl" => "6471b95abec5b91416b9328c2d0ffba46d65a8db42a05ea3b4b995efef13eb7e",
  "analyses/state_machine.dl" =>
    "6bafffcc1282b47d2ea10edd5613d6df430853ed3bd298ec63dae7ad1cd97b1f",
  "analyses/structure.dl" => "f309a1f95d86d4a2010a2eb403760621f59e922f507b53194299862f8f193ba2",
  "analyses/unsafe_input.dl" =>
    "cbd482a741ad746c66dc934b1663bf3e2b2ddea0ab144541c44945fc356d4200",
  "arguments.dl" => "23156e910a498fde1210135b5f3a86646d8c070c05d36bf79de0233cfca711d8",
  "points_to.dl" => "564068175d79ad5094dcb0a968fa222b639c82bf493735fee4ffe051787b57bd",
  "points_to_field_insensitive.dl" =>
    "837e896805365581fe01c30276c3a1f7930c7d0f6be73d445b644251f7a752dd",
  "points_to_selective.dl" => "96572db298d17d92ef2251c80368c3caf2a60bf7cc084f960e0fc4ec5b8f0dac",
  "stage0.dl" => "50661e6dc936e7790787d3aa50dc2507f723695ae00e7b0137517acaa5ccd640",
  "values.dl" => "a214a0ea0e3ebb50f6a06b7829cbc00150cb1a2575117dcdfa13386b6f254eb4",
  "values_unknown.dl" => "fee455e37adb4cb32353e6e630efc96913fe6527c02d356ac29c8a2df009ef6c"
}
