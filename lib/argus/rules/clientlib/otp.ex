defmodule Argus.Rules.Clientlib.Otp do
  @moduledoc """
  Shared OTP vocabulary. Requires `Argus.Rules.Clientlib.Imports`.
  Provides canonical behaviours and callbacks, staged process targets, execution
  boundaries, call dependencies, supervision order, and init-phase reach.
  `Argus.Rules.Clientlib.Sends` and `Argus.Rules.Clientlib.Signals` add their target views
  separately. Include `Argus.Rules.Clientlib.Behaviours` alone when only the behaviour table is
  needed.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Behaviours
  include Argus.Rules.Clientlib.Callbacks
  include Argus.Rules.Clientlib.StagedProcesses
  include Argus.Rules.Clientlib.RunsElsewhere
  include Argus.Rules.Clientlib.Calls
  include Argus.Rules.Clientlib.Supervision
  include Argus.Rules.Clientlib.ProcessKind
  include Argus.Rules.Clientlib.InitPhase
  include Argus.Rules.Clientlib.Entries
  include Argus.Rules.Clientlib.Deferral
end
