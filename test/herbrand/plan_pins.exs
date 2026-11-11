# FlowLog's plan of each program argus ships, as a digest
# (`Herbrand.Test.Plan.digest/1`). A plan is the dataflow a program
# runs as, whatever its text: a change here is a change in what a
# program computes, or a FlowLog that plans differently. Recorded by
# `HERBRAND_RECORD_PLANS=1 mix test test/herbrand/plan_pins_test.exs`;
# do not edit.
%{
  "analyses/blocking.dl" => "4ad695002dc80e1e63a609efbca3ca9c3289ad6c0a475b8b7537a76db53e388b",
  "analyses/coupling.dl" => "502be0832a41ab14dd6a194a072212f4747dfa120b49671119cffe5f1bb0e8a1",
  "analyses/coverage.dl" => "5ea14c8aff4f6c12ae978506ee2a68078499779f493739ebb3b4981735eaab7e",
  "analyses/effects.dl" => "c87d3db8b8255e9e44a8c1cb42f0330b67f156472c5084d4d4e5d218b4e87e31",
  "analyses/ets.dl" => "6cb7cdf0f8c2baf3701d8d4a51f87e609815d6415a48ccf65f040d196bd0ae9d",
  "analyses/exposure.dl" => "8e1cebdf407a78e015bb7288dba0985c812a22353115eef0cf413b74e1dcb5c4",
  "analyses/failure.dl" => "4c4914983c0951b78d5d28886cfc188acacaccfb57bca9dfea0de945d330d9ba",
  "analyses/mailbox.dl" => "689a304843d8163d981291883a14034eb12a2810bbfa423954250b230430badc",
  "analyses/races.dl" => "ab8b031007cc0ff96726d7c06a9e415852164f6883fe9083c3c2a24028e7c5b4",
  "analyses/shutdown.dl" => "595341898cee3f6e2fc626c4e97103bdafa6a169d42633c549bff77b1bf82cfd",
  "analyses/startup.dl" => "048ab55692d07b83f13f47fdab142784a855bc580f93f78d38bd901d6b229340",
  "analyses/state_machine.dl" =>
    "6bafffcc1282b47d2ea10edd5613d6df430853ed3bd298ec63dae7ad1cd97b1f",
  "analyses/structure.dl" => "e961463bc926612f1128b518262ccf6fd03abb3730f4e157c1fada13468c08c1",
  "analyses/unsafe_input.dl" =>
    "5ab5a6a6bfb98a31e0226cd0c33c3cb7f308e4c7e9797467e4f7999e6d4707ce",
  "core.dl" => "6fb958d427b3fad6719089b15b3ea7718f9899f9cf474cc4dea2146fa309bd31",
  "points_to.dl" => "e106a7decc342387fd23daad42cc8c7646c638f51649b06da905b60fa5f97327",
  "points_to_field_insensitive.dl" =>
    "ba1c92d6cb7b9df5355209512c5394fb599ebaf16a7861eca4c3fd718cd3bb86",
  "points_to_selective.dl" => "46568f623e9e1c7d7258fb075ee8c93ce0490e1709def831278fc18fab110cd9",
  "stage0.dl" => "50661e6dc936e7790787d3aa50dc2507f723695ae00e7b0137517acaa5ccd640",
  "values.dl" => "a861df6fbf51fe6590328df35193c9c080d732132f126304c23e61fb38a1a8c5",
  "values_unknown.dl" => "d094b9309d4a5584b1a88023c26874821a050736f924c81007e3018f6dc0eca1"
}
