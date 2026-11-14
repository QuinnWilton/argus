# FlowLog's plan of each program argus ships, as a digest
# (`Herbrand.Test.Plan.digest/1`). A plan is the dataflow a program
# runs as, whatever its text: a change here is a change in what a
# program computes, or a FlowLog that plans differently. Recorded by
# `HERBRAND_RECORD_PLANS=1 mix test test/argus/herbrand/plan_pins_test.exs`;
# do not edit.
%{
  "analyses/blocking.dl" => "8c60cd565681d4d93016149acb2a58d438b03f8e5c309e646e9329ecde68ba8e",
  "analyses/coupling.dl" => "6fa1cdee65acde1d29b2096345779f6d76d3259f854280c4f4bf09d99ee1d13b",
  "analyses/coverage.dl" => "b19d11335bfe1c12679e4609ebe2dcbc402f19f16b9f883283c28e70fa63bbce",
  "analyses/effects.dl" => "4b9e033b78ca1d48439e3a209cfa216beaa44da1d6c81aa46114cf9a70604680",
  "analyses/ets.dl" => "4667f4d68565c68f3c30126c0a7de8eeeb4bb3581a76d1d049b148630507b7c7",
  "analyses/exposure.dl" => "09f20bcaec4d05d41a62715ec2b4e543c8c2b39d28274123f60e218fbbdc1fc1",
  "analyses/failure.dl" => "554da4e388b747281d87d34eb199bcafdd835a10bff73c090d024a495da013c2",
  "analyses/mailbox.dl" => "a5d38b0b4bccc56ba21814053a2b797840a0af644c59b6bd45407d720f5a99c8",
  "analyses/races.dl" => "64a6e7d00201de23009bdfe037e4c47d703aaec5d55040be9a498a1aaf8c472b",
  "analyses/shutdown.dl" => "515535312c63ed7589f5e0f71d8442ad70afddc6b49833c03d7f2334c011802f",
  "analyses/startup.dl" => "562aea5b538de64ccb6efd2e19f54083fe027ced74717da872c3c828dd9da2c3",
  "analyses/state_machine.dl" =>
    "8db4632cae29eaa1911295a7c339c1c2c6cd7ab760d40e43c46a024a91ee1e70",
  "analyses/structure.dl" => "f309a1f95d86d4a2010a2eb403760621f59e922f507b53194299862f8f193ba2",
  "analyses/unsafe_input.dl" =>
    "cbd482a741ad746c66dc934b1663bf3e2b2ddea0ab144541c44945fc356d4200",
  "arguments.dl" => "23156e910a498fde1210135b5f3a86646d8c070c05d36bf79de0233cfca711d8",
  "points_to.dl" => "8007cd0690b0b7e6af5c3d9859a72ce4d1e8670e278f0974965d73840432fbb4",
  "points_to_field_insensitive.dl" =>
    "62a8ed0ba3914e4c22af008c3a5abf2876418a698e80cb966c996e05b2246006",
  "points_to_selective.dl" => "92c4d88055b701bae3e7b16c763023dea34cd875cc9e582616e76cdd66f59cb3",
  "stage0.dl" => "50661e6dc936e7790787d3aa50dc2507f723695ae00e7b0137517acaa5ccd640",
  "values.dl" => "9f2f633435d275b44df215c324d12541cf55c682105edeaf119735ed0fa20a78",
  "values_unknown.dl" => "f5b39d8bbbc89778236455b268a00bb952c289ef654da0f370a0b1c54c5ebfe2"
}
