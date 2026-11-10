defmodule Argus.ReferenceAgreementTest do
  @moduledoc """
  Herbrand's reference engine and FlowLog on argus's own programs: for
  every program argus ships, every relation an output depends on holds
  the same rows from either engine, over real facts.

  The facts are those of fixture modules, extracted once. Set
  `HERBRAND_FACTS` to directories of facts (`mix argus.flowlog facts`,
  separated by `:`) to hold the same over larger ones: each program is
  given `HERBRAND_FACTS_TIMEOUT` seconds (default 300) of the reference
  engine, which is not built for size.

  The reference engine is asked to wrap arithmetic that leaves its
  width, as FlowLog does today (`docs/herbrand/semantics.md`).
  """

  use ExUnit.Case, async: true

  alias Herbrand.Dl.Parser
  alias Herbrand.Test.Engines

  @moduletag :flowlog
  @moduletag timeout: 3_600_000

  @stages ~w[stage0 points_to points_to_selective points_to_field_insensitive values values_unknown]

  # Fixture modules that between them give every stage and analysis rows
  # to derive: processes and the calls between them, supervisors, tables,
  # secrets, shutdown and mailboxes.
  @stems ~w[
    AppSupervisor MyGenServer Cycle Closure CallArgs Coverage Mailbox ShutdownTrap Races
    EtsReader Secret
  ]

  defp modules do
    for module <- Application.spec(:argus_beam, :modules),
        "Argus.Test.Fixtures." <> name <- [inspect(module)],
        String.starts_with?(name, @stems),
        do: module
  end

  # The entry points, as `Herbrand.GateTest` finds them.
  defp programs do
    root = Path.expand(Argus.Dl.shipped())
    analyses = Path.wildcard(Path.join(root, "analyses/*.dl"))
    stages = Enum.map(@stages, &Path.join(root, &1 <> ".dl"))
    for path <- analyses ++ stages, do: {Path.basename(path, ".dl"), path}
  end

  # Each program whose relations differ between the engines over
  # `facts`, with the relations that do, and each the reference engine
  # did not finish within `timeout`.
  defp disagreements(facts, dir, timeout) do
    programs()
    |> Task.async_stream(
      fn {name, path} ->
        program = Engines.probed(Parser.parse_file!(path).program)
        flowlog = Engines.flowlog_facts(program, facts, Path.join(dir, name))
        inputs = Engines.inputs(program, facts)

        reference =
          Task.async(fn -> Engines.reference(program, inputs, check: false, overflow: :wrap) end)

        case Task.yield(reference, timeout) || Task.shutdown(reference, :brutal_kill) do
          {:ok, ^flowlog} -> []
          {:ok, answer} -> [{name, differing(answer, flowlog)}]
          nil -> [{name, :reference_timeout}]
        end
      end,
      timeout: :infinity,
      ordered: true
    )
    |> Enum.flat_map(fn {:ok, found} -> found end)
  end

  defp differing({:ok, reference}, {:ok, flowlog}) do
    for {relation, rows} <- flowlog, reference[relation] != rows do
      theirs = MapSet.new(rows)
      mine = MapSet.new(Map.get(reference, relation, []))

      {relation,
       flowlog_only: MapSet.size(MapSet.difference(theirs, mine)),
       reference_only: MapSet.size(MapSet.difference(mine, theirs))}
    end
  end

  defp differing(reference, flowlog) do
    summary = fn
      {:ok, rows} -> {:ok, map_size(rows)}
      other -> other
    end

    [reference: summary.(reference), flowlog: summary.(flowlog)]
  end

  @tag :tmp_dir
  test "over fixture modules' facts, every program's relations are the same", %{tmp_dir: dir} do
    {:ok, facts} = Argus.Analysis.extract_facts(modules(), Argus.Analysis.Catalog.names())
    on_exit(fn -> File.rm_rf(Path.dirname(facts)) end)

    assert length(programs()) > length(@stages)
    assert disagreements(facts, dir, 120_000) == []
  end

  for facts <- String.split(System.get_env("HERBRAND_FACTS", ""), ":", trim: true) do
    @tag :tmp_dir
    test "over #{facts}, every program's relations are the same", %{tmp_dir: dir} do
      timeout = String.to_integer(System.get_env("HERBRAND_FACTS_TIMEOUT", "300")) * 1_000
      assert disagreements(unquote(facts), dir, timeout) == []
    end
  end
end
