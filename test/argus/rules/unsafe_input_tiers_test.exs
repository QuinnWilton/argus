defmodule Argus.Rules.UnsafeInputTiersTest do
  @moduledoc """
  Three preferences of the unsafe-input analysis whose earlier tier
  needs a prior (a stored source a sink's function reads) and so fires
  on no saved fact set: each tier on the reference engine, in a group
  of its own, with the tier it displaces beside it.

  The program is the analysis with the relations the tiers read given
  rows directly, from inputs of the test's own: what a sink is, what a
  request reaches and what a prior says are the analysis's to derive,
  and are not what is held here.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Idioms

  defmodule Seeded do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Analyses.UnsafeInput

    relation given_sink(id: instr_id, func: func_id, sink: symbol), mode: :mutable
    input given_sink

    relation given_value(func: func_id, sink: symbol, source: symbol, permille: number),
      mode: :mutable

    input given_value
    relation given_caller(id: instr_id), mode: :mutable
    input given_caller
    relation given_reach(id: instr_id, func: func_id, evidence: symbol), mode: :mutable
    input given_reach
    relation given_reads(func: func_id, source: symbol, permille: number), mode: :mutable
    input given_reads

    rule exposed_sink(id: id, func: f, api: "Api.call/1", sink: s, safety: "unsafe") do
      given_sink(id, f, s)
    end

    rule sink_value(func: f, sink: s, source: source, permille: p) do
      given_value(func: f, sink: s, source: source, permille: p)
    end

    rule caller_input(id), do: given_caller(id)

    rule request_reached_sink(id: id, func: f, entry: f, kind: "plug", evidence: as(e, evidence)) do
      given_reach(id, f, e)
    end

    rule sink_function_reads(f, source, p), do: given_reads(f, source, p)

    output graded_by_reads
  end

  setup_all do
    rows =
      Idioms.solve(Seeded, %{
        "given_sink" => [
          [id: "A:f/0#1", func: "A:f/0", sink: "atom"],
          [id: "B:f/0#1", func: "B:f/0", sink: "atom"],
          [id: "C:f/0#1", func: "C:f/0", sink: "code"],
          [id: "D:f/0#1", func: "D:f/0", sink: "code"]
        ],
        "given_value" => [
          [func: "A:f/0", sink: "atom", source: "database", permille: 900],
          [func: "C:f/0", sink: "code", source: "config", permille: 800]
        ],
        "given_caller" => [[id: "C:f/0#1"], [id: "D:f/0#1"]],
        "given_reach" => [
          [id: "E:f/0#1", func: "E:f/0", evidence: "flow"],
          [id: "F:f/0#1", func: "F:f/0", evidence: "direct"],
          [id: "G:f/0#1", func: "G:f/0", evidence: "direct"]
        ],
        "given_reads" => [
          [func: "E:f/0", source: "database", permille: 950],
          [func: "F:f/0", source: "database", permille: 750]
        ]
      })

    %{rows: rows}
  end

  test "a sink no request reaches says what it reads where a prior says, and nothing else", %{
    rows: rows
  } do
    # A's function has a value by the prior: the first tier's row, and
    # not the fallback's beside it. B's has none: the fallback's.
    assert ["A:f/0#1", "A:f/0", "Api.call/1", "atom", "database", 900, "unsafe"] in rows[
             "sink_without_request_path"
           ]

    refute ["A:f/0#1", "A:f/0", "Api.call/1", "atom", "", 0, "unsafe"] in rows[
             "sink_without_request_path"
           ]

    assert ["B:f/0#1", "B:f/0", "Api.call/1", "atom", "", 0, "unsafe"] in rows[
             "sink_without_request_path"
           ]
  end

  test "code a caller feeds says what it reads where a prior says, and nothing else", %{
    rows: rows
  } do
    assert rows["code_caller_fed"] == [
             ["C:f/0#1", "C:f/0", "Api.call/1", "code", "config", 800, "unsafe"],
             ["D:f/0#1", "D:f/0", "Api.call/1", "code", "", 0, "unsafe"]
           ]

    # A caller's code is reported as that, and not as a sink without a path.
    refute Enum.any?(rows["sink_without_request_path"], &(hd(&1) in ["C:f/0#1", "D:f/0#1"]))
  end

  test "a reach is graded by proof, then by what the function reads, then not at all", %{
    rows: rows
  } do
    assert rows["graded_by_reads"] == [
             # Proven: the prior's reading does not regrade it.
             ["E:f/0", "flow", "", 0],
             # By path alone, and the function reads stored data.
             ["F:f/0", "direct", "database", 750],
             # By path alone, and nothing is known of the function.
             ["G:f/0", "direct", "", 0]
           ]
  end
end
