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

    input given_sink(id: instr_id, func: func_id, api: func_id, sink: sink)

    input given_value(func: func_id, sink: sink, source: symbol, permille: number)
    input given_caller(id: instr_id)
    # The evidence is of the analysis's closed type: a rule here that cast a
    # string to it would be making one.
    input given_reach(id: instr_id, func: func_id, evidence: evidence)
    input given_reads(func: func_id, source: symbol, permille: number)

    rule exposed_sink(id: id, func: f, api: api, sink: s) do
      given_sink(id: id, func: f, api: api, sink: s)
    end

    rule sink_value(func: f, sink: s, source: source, permille: p) do
      given_value(func: f, sink: s, source: source, permille: p)
    end

    rule caller_input(id), do: given_caller(id)

    rule request_reached_sink(id: id, func: f, entry: f, kind: "plug", evidence: e) do
      given_reach(id, f, e)
    end

    rule sink_function_reads(f, source, p), do: given_reads(f, source, p)

    output graded_by_reads
  end

  setup_all do
    rows =
      Idioms.solve(Seeded, %{
        "given_sink" => [
          [id: "A:f/0#1", func: "A:f/0", api: "Api:call/1", sink: {:makes_atom}],
          [id: "B:f/0#1", func: "B:f/0", api: "Api:call/1", sink: {:makes_atom}],
          [id: "C:f/0#1", func: "C:f/0", api: "Api:call/1", sink: {:runs_code}],
          [id: "D:f/0#1", func: "D:f/0", api: "Api:call/1", sink: {:runs_code}]
        ],
        "given_value" => [
          [func: "A:f/0", sink: {:makes_atom}, source: "database", permille: 900],
          [func: "C:f/0", sink: {:runs_code}, source: "config", permille: 800]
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
    assert ["A:f/0#1", "A:f/0", "Api:call/1", {:makes_atom}, "database", 900] in rows[
             "sink_without_request_path"
           ]

    refute ["A:f/0#1", "A:f/0", "Api:call/1", {:makes_atom}, "", 0] in rows[
             "sink_without_request_path"
           ]

    assert ["B:f/0#1", "B:f/0", "Api:call/1", {:makes_atom}, "", 0] in rows[
             "sink_without_request_path"
           ]
  end

  test "code a caller feeds says what it reads where a prior says, and nothing else", %{
    rows: rows
  } do
    assert rows["code_caller_fed"] == [
             ["C:f/0#1", "C:f/0", "Api:call/1", {:runs_code}, "config", 800],
             ["D:f/0#1", "D:f/0", "Api:call/1", {:runs_code}, "", 0]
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
