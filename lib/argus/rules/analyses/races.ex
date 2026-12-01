defmodule Argus.Rules.Analyses.Races do
  @moduledoc """
  Check-then-act races on process names, ETS rows, and Mnesia records, plus ETS
  publication-order races and deletes by key that take other processes' rows. A finding
  requires a conflicting concurrent operation and a harmful result that no serial
  ordering produces.
  `CheckThenAct` follows dependent checks and acts across functions. `table_ident`
  provides shared table identity. One `RunsConcurrently` instance classifies the
  processes running all candidate pairs and writes. See
  docs/analyses/races.md#interference-model and
  Christakis and Sagonas, PADL 2010.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.SiteCalls
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.ProcessStatem
  include Argus.Rules.Clientlib.RequestEntry
  include Argus.Rules.Clientlib.Concurrency
  include Argus.Rules.Clientlib.CheckThenAct
  include Argus.Rules.Clientlib.Specs
  include Argus.Rules.Clientlib.Tables
  include Argus.Rules.Clientlib.Order
  include Argus.Rules.Clientlib.Dictionary
  include Argus.Rules.Clientlib.Vocabulary
  include Argus.Rules.Clientlib.Tooling
  include Argus.Rules.Clientlib.Escape

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # Defect families share the imports and relation namespace of this program, and each
  # output stays beside the detection and evidence rules that produce it. A family
  # includes the modules it builds on: Argus.Rules.Analyses.Races.Shared, and
  # Argus.Rules.Analyses.Races.EtsTables for the ETS families. Two pairs of families
  # read each other, which an include cannot say: the ETS rows count a broad delete's
  # table among the contended ones, and premature publication and missing rows share
  # the operations that fail on a missing row.

  include Argus.Rules.Analyses.Races.Names
  include Argus.Rules.Analyses.Races.EtsRows
  include Argus.Rules.Analyses.Races.BroadDeletes
  include Argus.Rules.Analyses.Races.PublishOrder
  include Argus.Rules.Analyses.Races.MissingRows
  include Argus.Rules.Analyses.Races.Mnesia
end
