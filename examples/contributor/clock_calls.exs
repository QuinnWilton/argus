defmodule Argus.Examples.ClockCalls do
  @moduledoc "An informational extension: calls that read wall-clock time."
  @behaviour Argus.Extractor

  alias Argus.Extractor.Helpers
  alias Argus.Extractor.Facts
  alias Argus.InstrId

  @impl true
  def relations, do: [:clock_read]

  # The relation's columns are the ones the rule module declares for it.
  @impl true
  def declarations,
    do: Argus.Extractor.Declarations.from_rules(Argus.Examples.Rules.Clock, relations())

  @impl true
  def extract(data) do
    facts =
      Helpers.each_remote_call(data, %{}, fn facts, ctx, mfa ->
        if mfa == {:erlang, :system_time, 0},
          do:
            Facts.add_fact(facts, :clock_read, [InstrId.mint(ctx.func_id, ctx.idx), ctx.func_id]),
          else: facts
      end)

    Map.new(facts, fn {name, rows} -> {name, Enum.sort(rows)} end)
  end
end

defmodule Argus.Examples.Rules.Clock do
  @moduledoc """
  The tutorial's rules: a clock read is a clock use.

  The extractor's relation is declared here, as an input, with the types
  argus's own relations give an instruction and a function
  (`Argus.Rules.Types`): `Argus.Examples.ClockCalls.declarations/0`
  reads them from this module, so the columns are said once.
  """
  use Herbrand.Rules

  include Argus.Rules.Types

  @doc "A call that reads wall-clock time, and the function that makes it."
  input clock_read(site: instr_id, func: func_id)

  @doc "A clock read, with its caller and its place in the source."
  relation clock_use(site: instr_id, func: func_id)
  output clock_use

  rule clock_use(site, func), do: clock_read(site, func)
end

defmodule Argus.Examples.ClockUses do
  @moduledoc "Turns the tutorial's clock_use rows into informational findings."
  @behaviour Argus.Analysis

  alias Argus.Findings

  @impl true
  def name, do: :tutorial_clock
  @impl true
  def description, do: "functions that read wall-clock time"
  @impl true
  def rules, do: Argus.Examples.Rules.Clock
  @impl true
  def extractors, do: [Argus.Examples.ClockCalls]

  @impl true
  def output_relations do
    [
      %{
        name: :clock_use,
        fields: [{:site, :instr_id, "the clock call"}, {:func, :func_id, "the caller"}],
        key: [:site],
        doc: "A call reading wall-clock time; this is not a defect claim."
      }
    ]
  end

  @impl true
  def finding(:clock_use, [site, func]) do
    Findings.new(:info, "Reads wall-clock time", "#{func} reads the system clock.",
      at: Findings.at_instr(site)
    )
  end
end
