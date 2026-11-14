defmodule Argus.Rules.Clientlib.SupervisorOptions do
  @moduledoc """
  The values a child spec and a supervisor's flags take, as facts:
  what tells an OTP child spec's tuple from any other tuple, and a
  strategy from any other atom, to the host's walk of a supervision
  tree (`Argus.Extractors.Supervision`). The restarts a child spec
  states are the rules' `known_restart`
  (`Argus.Rules.Clientlib.Supervision`), which the walk reads too.

  The walk reads its tables when argus is compiled, and a fact a
  package adds does not reach it.
  """

  use Herbrand.Rules, library: true

  @doc "A type a child spec states."
  relation child_type_option(type: symbol)

  facts child_type_option: [{"worker"}, {"supervisor"}]

  @doc "A strategy a supervisor's flags state."
  relation strategy_option(strategy: symbol)

  facts strategy_option: [
          {"one_for_one"},
          {"one_for_all"},
          {"rest_for_one"},
          {"simple_one_for_one"}
        ]
end
