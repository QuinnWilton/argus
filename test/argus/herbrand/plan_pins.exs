# FlowLog's plan of each program argus ships, as a digest
# (`Herbrand.Test.Plan.digest/1`). A plan is the dataflow a program
# runs as, whatever its text: a change here is a change in what a
# program computes, or a FlowLog that plans differently. Recorded by
# `HERBRAND_RECORD_PLANS=1 mix test test/argus/herbrand/plan_pins_test.exs`;
# do not edit.
%{
  "analyses/blocking.dl" => "7e80941022c511c386238d8c83d74baa868eb7aa7c3ae9afae6bdfd56d627fb3",
  "analyses/coupling.dl" => "aa973543a1825571812e54bf2d65419f229dc5b1b8146df96fb3759c39dc967b",
  "analyses/coverage.dl" => "b19d11335bfe1c12679e4609ebe2dcbc402f19f16b9f883283c28e70fa63bbce",
  "analyses/effects.dl" => "4b9e033b78ca1d48439e3a209cfa216beaa44da1d6c81aa46114cf9a70604680",
  "analyses/ets.dl" => "8bf4ed4df9bcb3b9714b6c94b73bc72bcf16a0777e3df4d411dd48abd7d24380",
  "analyses/exposure.dl" => "09f20bcaec4d05d41a62715ec2b4e543c8c2b39d28274123f60e218fbbdc1fc1",
  "analyses/failure.dl" => "194043aacac2e40c075eb19f47b35e6c2a5e278c5399c0c1a0ba11f80bf2ae5f",
  "analyses/mailbox.dl" => "19585ff1227e98c45cae6ed45f6031b2a224d5094884aa7b1461fffba3d1c4fb",
  "analyses/races.dl" => "b705740a0061883aa78833d63f94d1bdce68dbd1a8fed3a270b5ff39e304455b",
  "analyses/shutdown.dl" => "c45b293ef6e9eacc177c3b0f21b9ed109a82fc4dcdcc889ddf042001729541b4",
  "analyses/startup.dl" => "ef1b795c67ff428b190b8dce4f41b12c5c26c96261ec8a4fd62281a2ab2e6fb3",
  "analyses/state_machine.dl" =>
    "a9df82388391340463f37652817826e68cf4412eef1a3347ddb0d954671ccbd0",
  "analyses/structure.dl" => "4514f8de09ad3547191f83a8ad6d38acd95b491bbab56eb918e77db4532f7eec",
  "analyses/unsafe_input.dl" =>
    "01d3751f867cf2b127b4f41b2c307b3b82c37c1303185523168f81706df9bfe6",
  "arguments.dl" => "23156e910a498fde1210135b5f3a86646d8c070c05d36bf79de0233cfca711d8",
  "points_to.dl" => "8007cd0690b0b7e6af5c3d9859a72ce4d1e8670e278f0974965d73840432fbb4",
  "points_to_field_insensitive.dl" =>
    "62a8ed0ba3914e4c22af008c3a5abf2876418a698e80cb966c996e05b2246006",
  "points_to_selective.dl" => "92c4d88055b701bae3e7b16c763023dea34cd875cc9e582616e76cdd66f59cb3",
  "stage0.dl" => "50661e6dc936e7790787d3aa50dc2507f723695ae00e7b0137517acaa5ccd640",
  "values.dl" => "9f2f633435d275b44df215c324d12541cf55c682105edeaf119735ed0fa20a78",
  "values_unknown.dl" => "f5b39d8bbbc89778236455b268a00bb952c289ef654da0f370a0b1c54c5ebfe2"
}
