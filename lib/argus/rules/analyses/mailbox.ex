defmodule Argus.Rules.Analyses.Mailbox do
  @moduledoc """
  Mailbox protocol defects: messages with no matching handler, stale timers, repeated
  monitors, lost task results, and missing replies. Findings require a known message
  source or broken reply path; a missing handle_info catch-all alone is not a defect.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.SiteCalls
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.ProcessStatem
  include Argus.Rules.Clientlib.Sends
  include Argus.Rules.Clientlib.Replies
  include Argus.Rules.Clientlib.TestCode
  include Argus.Rules.Clientlib.Vocabulary
  include Argus.Rules.Clientlib.Order
  include Argus.Rules.Clientlib.Trapping
  include Argus.Rules.Clientlib.TimerFlush
  include Argus.Rules.Clientlib.LiveView
  include Argus.Rules.Clientlib.Runs
  include Argus.Rules.Clientlib.Answers
  include Argus.Rules.Clientlib.Tooling
  include Argus.Rules.Clientlib.SocketActivation

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # Defect families share the imports and relation namespace of this program. Each
  # output stays beside the detection and evidence rules that produce it, and each
  # family includes Argus.Rules.Analyses.Mailbox.Shared for the helpers several read.
  # One edge runs between families: task results read unhandled info's runs_in_server.

  include Argus.Rules.Analyses.Mailbox.StaleTimers
  include Argus.Rules.Analyses.Mailbox.TaskResults
  include Argus.Rules.Analyses.Mailbox.MonitorLeaks
  include Argus.Rules.Analyses.Mailbox.Replies
  include Argus.Rules.Analyses.Mailbox.StatemTimeouts
  include Argus.Rules.Analyses.Mailbox.UnreceivedMessages
  include Argus.Rules.Analyses.Mailbox.UnhandledInfo
  include Argus.Rules.Analyses.Mailbox.TimerLoops
  include Argus.Rules.Analyses.Mailbox.StaticRender
  include Argus.Rules.Analyses.Mailbox.RepeatedSubscriptions
end
