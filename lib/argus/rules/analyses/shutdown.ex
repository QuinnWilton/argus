defmodule Argus.Rules.Analyses.Shutdown do
  @moduledoc """
  Shutdown defects: skipped or unbounded cleanup, unhandled trapped exits, teardown
  calls to stopped siblings, children outliving their owner, deliberate kills handled
  as crashes, permanent children restarting after normal stops, and external programs
  a killed task leaves running. Supervisor shutdown
  runs terminate only when the process traps exits.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.SiteCalls
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.ProcessTables
  include Argus.Rules.Clientlib.ProcessStatem
  include Argus.Rules.Clientlib.Signals
  include Argus.Rules.Clientlib.Vocabulary
  include Argus.Rules.Clientlib.Order
  include Argus.Rules.Clientlib.Trapping
  include Argus.Rules.Clientlib.Tooling

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # Defect families share the imports and relation namespace of this program.
  # Cleanup defines shutdown-reason helpers also used by sibling calls; sibling
  # calls define supervision helpers used by foreign children and handler stops.
  # Each output stays beside the detection and evidence rules that produce it.

  include Argus.Rules.Analyses.Shutdown.Cleanup
  include Argus.Rules.Analyses.Shutdown.SiblingCalls
  include Argus.Rules.Analyses.Shutdown.ForeignChildren
  include Argus.Rules.Analyses.Shutdown.HandlerStops
  include Argus.Rules.Analyses.Shutdown.TrappedExits
  include Argus.Rules.Analyses.Shutdown.MonitoredChildren
  include Argus.Rules.Analyses.Shutdown.PermanentChildren
  include Argus.Rules.Analyses.Shutdown.OsProcesses
  include Argus.Rules.Analyses.Shutdown.Draining
end
