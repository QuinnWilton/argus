defmodule Argus.Rules.Clientlib.Otp do
  @moduledoc """
  Shared OTP vocabulary. Include after imports.dl.
  Provides canonical behaviours and callbacks, staged process targets, execution
  boundaries, call dependencies, supervision order, and init-phase reach. sends.dl and
  signals.dl add their target views separately.
  Include behaviours.dl alone when only the behaviour table is needed; do not include
  it again alongside otp.dl.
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
