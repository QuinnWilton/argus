# FlowLog's plan of each program argus ships, as a digest
# (`Herbrand.Test.Plan.digest/1`). A plan is the dataflow a program
# runs as, whatever its text: a change here is a change in what a
# program computes, or a FlowLog that plans differently. Recorded by
# `HERBRAND_RECORD_PLANS=1 mix test test/herbrand/plan_pins_test.exs`;
# do not edit.
%{
  "analyses/blocking.dl" => "70213bd68deac20e35a059a230559ae9b1dc3827612981448775ee1c2c587799",
  "analyses/coupling.dl" => "be621c4d043cb44a56e434fc2acab5975ed4d374432009f0a10f9ce06f1c472e",
  "analyses/coverage.dl" => "5ea14c8aff4f6c12ae978506ee2a68078499779f493739ebb3b4981735eaab7e",
  "analyses/effects.dl" => "06d81b3f934caf021145d8aaeec037257473d5c027906e2d9fabc0654bce0f44",
  "analyses/ets.dl" => "77d7a329c0d2d7037261ef340c0c422a92eb816f13b59f5a1318e18075c07911",
  "analyses/exposure.dl" => "481062edb03594b026a072e4641165e2040930665419b02645965831476f7187",
  "analyses/failure.dl" => "d135b89f6843c1b6fbc4e42808d36fe0eeddb94cbcffeca31d27b36652edc567",
  "analyses/mailbox.dl" => "018f3286e13ad3eb46fc983988ba798a291771949919a440b55b23f1a5f2bf10",
  "analyses/races.dl" => "e1b46aca1aeaa6d7409da177a05b2c9896d0f7951517ed93a91997222239a65c",
  "analyses/shutdown.dl" => "0cc571257542752a5c63e71631c2561020d19e9db623d2f8fa65403bea17a613",
  "analyses/startup.dl" => "b00576283689efbbb87d8abb9f27a3787ea4601ff74844ad86fe2b13a811e1b9",
  "analyses/state_machine.dl" =>
    "aa48ca09d23aef2265ec226f0da3c5c50817a6fec5c094d50a3ecb12625d13e2",
  "analyses/structure.dl" => "93912e41fa301bf0f8d678bd5d55f641b5e97f4a588685d81838b3b4ccd6917c",
  "analyses/unsafe_input.dl" =>
    "d65bb721cf1badec589a748aef9d90ef781c31556f84cc2fd81dcab06a3a825e",
  "points_to.dl" => "e106a7decc342387fd23daad42cc8c7646c638f51649b06da905b60fa5f97327",
  "points_to_field_insensitive.dl" =>
    "ba1c92d6cb7b9df5355209512c5394fb599ebaf16a7861eca4c3fd718cd3bb86",
  "points_to_selective.dl" => "46568f623e9e1c7d7258fb075ee8c93ce0490e1709def831278fc18fab110cd9",
  "stage0.dl" => "50661e6dc936e7790787d3aa50dc2507f723695ae00e7b0137517acaa5ccd640",
  "values.dl" => "a861df6fbf51fe6590328df35193c9c080d732132f126304c23e61fb38a1a8c5",
  "values_unknown.dl" => "d094b9309d4a5584b1a88023c26874821a050736f924c81007e3018f6dc0eca1"
}
