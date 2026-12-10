defmodule Argus.Analyses.Options do
  @moduledoc false

  # Keyword options a call writes and the function it calls never reads.
  #
  # - `unread_option(caller, site, callee, key)` — the call at `site`
  #   hands `callee` a keyword list holding `key`, and neither `callee`
  #   nor any function it hands the list to reads it: a misspelt key, or a
  #   setting threaded to a function that does not take it. A list handed
  #   to a function outside the program, returned, stored, walked or read
  #   by a computed key may have any key read, and is not reported.

  @behaviour Argus.Analysis

  alias Argus.Findings

  @impl true
  def name, do: :options

  @impl true
  def description, do: "keyword options a call writes and the function never reads"

  @impl true
  def rules, do: Argus.Rules.Analyses.Options

  @impl true
  def extractors, do: [Argus.Extractors.Options, Argus.Extractors.Tooling]

  @impl true
  def output_relations do
    [
      %{
        name: :unread_option,
        fields: [
          {:caller, :symbol, "the function making the call"},
          {:site, :symbol, "the call"},
          {:callee, :symbol, "the function called"},
          {:key, :symbol, "the option nothing reads"}
        ],
        key: [:site, :key],
        doc: "An option a call writes and the function it calls never reads."
      },
      Argus.Findings.Tooling.relation()
    ]
  end

  @impl true
  def finding(:unread_option, [caller, site, callee, key]) do
    Findings.new(
      :warning,
      "Option nothing reads",
      "#{caller} hands #{callee} the option `#{key}:`, which neither " <>
        "#{callee} nor any function it hands its options to reads: the " <>
        "option does nothing.",
      at: Findings.at_instr(site),
      at_label: "`#{key}:` is never read",
      help: [
        "check the key's spelling against the options #{callee} reads",
        "or hand the option to the function that takes it"
      ]
    )
  end
end
