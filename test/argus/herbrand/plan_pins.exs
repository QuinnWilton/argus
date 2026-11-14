# FlowLog's plan of each program argus ships, as a digest
# (`Herbrand.Test.Plan.digest/1`). A plan is the dataflow a program
# runs as, whatever its text: a change here is a change in what a
# program computes, or a FlowLog that plans differently. Recorded by
# `HERBRAND_RECORD_PLANS=1 mix test test/argus/herbrand/plan_pins_test.exs`;
# do not edit.
%{
  "analyses/blocking.dl" => "c26f78cc5d665aaf4a4cf97a7c116923b49a98a2b13e60fac982e51e389b38a9",
  "analyses/coupling.dl" => "45e76720b4a3e6ff3adf4706c43c70e237b92f517ef390aab4afe26730c0e05c",
  "analyses/coverage.dl" => "32c811380c6da0c38f4c98ccbf0ace23772dcf4cd111e4a1a36ee68d32ada572",
  "analyses/effects.dl" => "c87d3db8b8255e9e44a8c1cb42f0330b67f156472c5084d4d4e5d218b4e87e31",
  "analyses/ets.dl" => "6cb7cdf0f8c2baf3701d8d4a51f87e609815d6415a48ccf65f040d196bd0ae9d",
  "analyses/exposure.dl" => "8e1cebdf407a78e015bb7288dba0985c812a22353115eef0cf413b74e1dcb5c4",
  "analyses/failure.dl" => "4c4914983c0951b78d5d28886cfc188acacaccfb57bca9dfea0de945d330d9ba",
  "analyses/mailbox.dl" => "bdb98e78d297300fe8b642434c710ce6801a48949d0587dc09ea5acb2084870f",
  "analyses/races.dl" => "ab8b031007cc0ff96726d7c06a9e415852164f6883fe9083c3c2a24028e7c5b4",
  "analyses/shutdown.dl" => "6d96ce11f60425c15f1b1dd22b99ead24c21a36ef3d4be971211378f4914a5cc",
  "analyses/startup.dl" => "048ab55692d07b83f13f47fdab142784a855bc580f93f78d38bd901d6b229340",
  "analyses/state_machine.dl" =>
    "6bafffcc1282b47d2ea10edd5613d6df430853ed3bd298ec63dae7ad1cd97b1f",
  "analyses/structure.dl" => "e961463bc926612f1128b518262ccf6fd03abb3730f4e157c1fada13468c08c1",
  "analyses/unsafe_input.dl" =>
    "5ab5a6a6bfb98a31e0226cd0c33c3cb7f308e4c7e9797467e4f7999e6d4707ce",
  "arguments.dl" => "f4e74996e7012cfc13818df2b39abb3ff5c63a06514a3b0ce75c7ae72685f3d3",
  "points_to.dl" => "e106a7decc342387fd23daad42cc8c7646c638f51649b06da905b60fa5f97327",
  "points_to_field_insensitive.dl" =>
    "ba1c92d6cb7b9df5355209512c5394fb599ebaf16a7861eca4c3fd718cd3bb86",
  "points_to_selective.dl" => "46568f623e9e1c7d7258fb075ee8c93ce0490e1709def831278fc18fab110cd9",
  "stage0.dl" => "50661e6dc936e7790787d3aa50dc2507f723695ae00e7b0137517acaa5ccd640",
  "values.dl" => "dc875251dcc9c00de01c369ddfd248ad1aefa47bf008ece2375e4e1fc436ecfe",
  "values_unknown.dl" => "a05c7dae9027f4adbe203fe4f64fefecfec157b12f576f7c853776f34c005991"
}
