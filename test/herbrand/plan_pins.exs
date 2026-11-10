# FlowLog's plan of each program argus ships, as a digest
# (`Herbrand.Test.Plan.digest/1`). A plan is the dataflow a program
# runs as, whatever its text: a change here is a change in what a
# program computes, or a FlowLog that plans differently. Recorded by
# `HERBRAND_RECORD_PLANS=1 mix test test/herbrand/plan_pins_test.exs`;
# do not edit.
%{
  "analyses/blocking.dl" => "704e6217871764fb22656aac84c908f4571e9d1c290d7d0e80329047af31ad70",
  "analyses/coupling.dl" => "0493af41f55339413363cb2b03e427613412edab0459072d39bf7849328ad37c",
  "analyses/coverage.dl" => "5ea14c8aff4f6c12ae978506ee2a68078499779f493739ebb3b4981735eaab7e",
  "analyses/effects.dl" => "06d81b3f934caf021145d8aaeec037257473d5c027906e2d9fabc0654bce0f44",
  "analyses/ets.dl" => "5f027b6adbfcf55faa3a8eea9858af6384b612b828a69921ce041b8e446340c3",
  "analyses/exposure.dl" => "1b94c003dd01f31bf0754892ad2196bfda591fc1a7cab163ff21fc2318d9641c",
  "analyses/failure.dl" => "6e191a33d8e2114a054964d4a547893eea39f90a499692ac565977095c4a368c",
  "analyses/mailbox.dl" => "dad10ded2f575d3c3291ebdc09d76b209dad31e63ca5fc49439c47ff7dbfae3a",
  "analyses/races.dl" => "394a49f4e0277e8994fde923c9d3a892ec63a29cddb808c92a0fb3b900acb0f6",
  "analyses/shutdown.dl" => "d79e2e46076cf9c9d148252a4ab8bb872a1ff5800d96143c6df39a8584dce048",
  "analyses/startup.dl" => "887c05796b7b748450d5bce1ca877867dc518e52b3b4e2e4fd848cc0a7c24f4e",
  "analyses/state_machine.dl" =>
    "50b8df970ea959a16d129e04e189e74d1209380e98369cc2e9a32bfe2064d405",
  "analyses/structure.dl" => "d7f8087de5d4bfdd0c8ca19f5c91dd2a5578f16340c92ea01dbbc95a762f88e4",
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
