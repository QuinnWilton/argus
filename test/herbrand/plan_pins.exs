# FlowLog's plan of each program argus ships, as a digest
# (`Herbrand.Test.Plan.digest/1`). A plan is the dataflow a program
# runs as, whatever its text: a change here is a change in what a
# program computes, or a FlowLog that plans differently. Recorded by
# `HERBRAND_RECORD_PLANS=1 mix test test/herbrand/plan_pins_test.exs`;
# do not edit.
%{
  "analyses/blocking.dl" => "16d76aecec462a2bf80ef3a22db47586873699bfc0ab640a931449863669f108",
  "analyses/coupling.dl" => "7e6fa8b3f11ff3064ff8564108be55baeb9343fab69c04a3a392c623c1b629fd",
  "analyses/coverage.dl" => "75ba45a6f47642217d78c39637c0e1736f68db7759053f35d3ff540a50921413",
  "analyses/effects.dl" => "499ac0d43e21765507497f32c7fdea75e3057867f073afbbde32fbc6f174c4f4",
  "analyses/ets.dl" => "786c9d49d904d1e9a5e2ecf64dcf8d3404a0249670d782a97f0b6922ed4034cf",
  "analyses/exposure.dl" => "2d4de93f10fd17d0599ea6205c0d0ef8e711f8c9e7e2f2fd82c9c50939dd1881",
  "analyses/failure.dl" => "7d314939b384c1606f6712e68efff41026db7e85784bc1cd83489c6a7541371a",
  "analyses/mailbox.dl" => "4b4456ad6eeb97febe8084c1b3d499d427e63bae77e09fe7ff3086acf7575df2",
  "analyses/races.dl" => "3db01db9c28acaa03bfd58addf6190b8b8fa3f19d8bd17a209f886efe6b90c9d",
  "analyses/shutdown.dl" => "d25173ade56e002e54aec1e478c28332625d9810499a38ebce3cef13fda045d8",
  "analyses/startup.dl" => "70bfe8e3b0619ef37cd4261d1de512785af6abf3cc066a53a296868505c61d82",
  "analyses/state_machine.dl" =>
    "b72e92cdb8b988cd49b100c08587e6fa60be8443e7eae28352900700d2d0490b",
  "analyses/structure.dl" => "208e9f6d20f24ecdd765b8525284b2db836d8c6d1611eee478011cab1ff12293",
  "analyses/unsafe_input.dl" =>
    "116ae72591fa2b91776039dc41d2d3ec8957e18c6ee478afbdb9e8b9770501a7",
  "points_to.dl" => "2c04610fba331a66769d8cbced074bed979e629b3e5218d22379373b3cdd12d6",
  "points_to_field_insensitive.dl" =>
    "528074543311898d3a9232e2c64c53db1654d8fca0fd843f559124170f4f13ab",
  "points_to_selective.dl" => "418bb46820273e43b627a0e99d37fd158d32dc11915a7720085992fcde454372",
  "stage0.dl" => "f7c421c6e2348a69561a1a3b9fab29c75fcd834f353af339483c2f4319f5802c",
  "values.dl" => "e9dd48a90c0778775fed4e343b6ef811c1bf9b10c2cbf2834648615b406357a6",
  "values_unknown.dl" => "1deebf85ab4071028a618c8d9cc3a4fec00346cdfd432b51b8e410e2a6a1c3a1"
}
