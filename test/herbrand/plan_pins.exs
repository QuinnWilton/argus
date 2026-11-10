# FlowLog's plan of each program argus ships, as a digest
# (`Herbrand.Test.Plan.digest/1`). A plan is the dataflow a program
# runs as, whatever its text: a change here is a change in what a
# program computes, or a FlowLog that plans differently. Recorded by
# `HERBRAND_RECORD_PLANS=1 mix test test/herbrand/plan_pins_test.exs`;
# do not edit.
%{
  "analyses/blocking.dl" => "871195d7898d81d9db407e68b2c4e7f8281b5b6ac0e3118be7cf47c18cace6ae",
  "analyses/coupling.dl" => "e7efbc4fc4f9ec166faafe48b9ceda5a396f6187af5cbb4ebd5c94492b6ca57a",
  "analyses/coverage.dl" => "5ea14c8aff4f6c12ae978506ee2a68078499779f493739ebb3b4981735eaab7e",
  "analyses/effects.dl" => "c87d3db8b8255e9e44a8c1cb42f0330b67f156472c5084d4d4e5d218b4e87e31",
  "analyses/ets.dl" => "4f6bf3207364446a742eda9f8006cc79b0377c989f40dd71cae9ac8b65e05198",
  "analyses/exposure.dl" => "c6a0ebbe1bd8a2fe97bf19470300a5939b0413e21606adc70fd257d6984eb11f",
  "analyses/failure.dl" => "4c4914983c0951b78d5d28886cfc188acacaccfb57bca9dfea0de945d330d9ba",
  "analyses/mailbox.dl" => "b3414a1d3cdcb14e5f96a0ec60eae86162feb39b7fb09652b6ea976c8d4fe3c7",
  "analyses/races.dl" => "097b8da1a5410f8b7bd4ed39a12d8dba0b8ea012e6acec8a65a15e58b31b7bda",
  "analyses/shutdown.dl" => "595341898cee3f6e2fc626c4e97103bdafa6a169d42633c549bff77b1bf82cfd",
  "analyses/startup.dl" => "1eb0a2511f0be4e95090269b3a01f9d55e8772a4b70a8d8dcff34a9d313fa4d0",
  "analyses/state_machine.dl" =>
    "6bafffcc1282b47d2ea10edd5613d6df430853ed3bd298ec63dae7ad1cd97b1f",
  "analyses/structure.dl" => "e961463bc926612f1128b518262ccf6fd03abb3730f4e157c1fada13468c08c1",
  "analyses/unsafe_input.dl" =>
    "5ab5a6a6bfb98a31e0226cd0c33c3cb7f308e4c7e9797467e4f7999e6d4707ce",
  "points_to.dl" => "e106a7decc342387fd23daad42cc8c7646c638f51649b06da905b60fa5f97327",
  "points_to_field_insensitive.dl" =>
    "ba1c92d6cb7b9df5355209512c5394fb599ebaf16a7861eca4c3fd718cd3bb86",
  "points_to_selective.dl" => "46568f623e9e1c7d7258fb075ee8c93ce0490e1709def831278fc18fab110cd9",
  "stage0.dl" => "50661e6dc936e7790787d3aa50dc2507f723695ae00e7b0137517acaa5ccd640",
  "values.dl" => "a861df6fbf51fe6590328df35193c9c080d732132f126304c23e61fb38a1a8c5",
  "values_unknown.dl" => "d094b9309d4a5584b1a88023c26874821a050736f924c81007e3018f6dc0eca1"
}
