defmodule Argus.Graph.BystanderTest do
  @moduledoc """
  A module added beside a program runs the solves that read a relation
  it has rows in, and nothing past a solve whose rows did not move.

  Two things of the whole program once stood in what a solve's readers
  read, and each built every analysis's findings again for any module
  added: a constructor's relation written out whole (a row for each
  function of the program, `Argus.Graph.Named`), and the fences of
  every module in the lookup the findings are anchored by
  (`Argus.Graph.Sites`).
  """

  use ExUnit.Case, async: true

  alias Argus.Graph.{Findings, Relations, Solve}
  alias Argus.Test.Graph
  alias Roux.QueryLog
  alias Roux.Runtime

  @moduletag :flowlog
  @moduletag timeout: 300_000

  # Analyses whose findings over the program below are anchored at
  # instructions and name functions: both lookups are asked.
  @analyses [:mailbox, :shutdown]

  defp beam(module), do: module |> :code.which() |> List.to_string()

  defp program do
    Graph.parity!()
    |> Map.filter(fn {module, _path} ->
      name = Atom.to_string(module)

      String.starts_with?(name, "Elixir.Argus.Test.Fixtures.UnreceivedMessage") or
        String.starts_with?(name, "Elixir.Argus.Test.Fixtures.Shutdown")
    end)
  end

  defp ask(db) do
    for analysis <- @analyses, into: %{} do
      {:ok, solved} = Runtime.query(db, :solve, {:test, analysis})
      {:ok, findings, []} = Findings.findings(db, {:test, analysis})
      {analysis, {solved, findings}}
    end
  end

  test "a module added beside the program builds no findings again" do
    program = program()
    db = Graph.new_db(program, store: :temporary)
    log = QueryLog.start(db)
    on_exit(fn -> QueryLog.stop(log) end)

    alone = ask(db)
    # The test holds something only if the findings name instructions.
    for analysis <- @analyses, do: assert({_solved, [_ | _]} = alone[analysis])

    QueryLog.reset(log)
    bystander = Argus.Test.Fixtures.LoudInspect
    Graph.sync!(db, Map.put(program, bystander, beam(bystander)))
    beside = ask(db)

    keys = for analysis <- @analyses, do: {:test, analysis}

    # The module has functions, and every solve reads the functions.
    assert QueryLog.executions(log, :solve) == keys
    # Its rows are in no answer: each solve's value is the one it had.
    assert beside == alone
    assert QueryLog.cutoffs(log, :solve) == keys
    assert QueryLog.executions(log, :findings) == []

    Roux.Database.shutdown(db)
  end

  test "a solve's constructor rows are those its outputs name" do
    program = program()
    db = Graph.new_db(program, store: :temporary)

    {:ok, solved} = Runtime.query(db, :solve, {:test, :mailbox})
    {:ok, %{values: plan, outputs: outputs}} = Runtime.query(db, :program_io, :mailbox)
    files = Map.new(outputs)

    # The functions the solve's file of them holds, and those of the
    # program: the file holds the ones a row names, and not each.
    file = Map.fetch!(files, "func_id__mfa")
    {:ok, %{"func_id__mfa" => held}} = Solve.read_outputs(db, solved, [file])
    functions = Relations.rows(db, :test, :func_id__mfa__given)

    assert held != []
    assert length(held) < length(functions)

    # And every row reads back: no id an output holds lost its row.
    {:ok, rows} = Solve.read_outputs(db, solved, Map.keys(solved))
    assert {:ok, _decoded} = Argus.FlowLog.Values.decode(plan, rows)

    Roux.Database.shutdown(db)
  end
end
