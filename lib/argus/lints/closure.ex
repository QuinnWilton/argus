defmodule Argus.Lints.Closure do
  @moduledoc """
  The closure check: every input of every program argus ships is one
  something writes before the program runs.

  A program's inputs (those FlowLog keeps, `Herbrand.Program.manifest/1`)
  come from two places: the facts, which are the relations of
  `Argus.Schema`, and the stages, each of which publishes relations for
  the programs after it (`Argus.Rules.stages/0`, `Argus.Staged`). An
  input that is neither would be empty in every solve, and the rules
  reading it silently without rows: a staged relation whose stage does
  not write it, a stage reading a later stage's output, a name
  misspelled. On a build that is an error here, before any solve:

    * `A001` — a program reads an input that is not a relation of the
      schema and that no stage running before it publishes. The
      diagnostic names the program and the relation, and the stage that
      would publish it if one derives it or publishes it too late.
    * `A002` — a stage's programs do not publish the same relations.
      The ones after the first run in its place past its budget
      (`Argus.Stages`), and a reader must find every file whichever ran.
    * `A007` — a program other than the core program reads a primitive
      relation (`Argus.Rules.Edb`): a row for each instruction and
      operand of the whole program, which every edit to a function's
      body moves. One engine holding them for one module at a time is
      affordable, and an engine for each analysis holding them for a
      program is not. The core program (`Argus.Rules.Core`) reads them
      and publishes what the others need; it reads nothing else, since
      it runs before anything else is written.

  At run time the same hole is closed for a program this check never
  saw (a caller's own): `Argus.Graph.Solve` and `Argus.FlowLog.run/3`
  both answer an input nobody writes with `Argus.MissingRelationError`.
  """

  @behaviour Herbrand.Lint

  alias Herbrand.Diagnostic
  alias Herbrand.IR
  alias Herbrand.Lint
  alias Herbrand.Program.Manifest

  @impl Herbrand.Lint
  def fingerprint,
    do: {Argus.Schema.names(), Argus.Rules.stages(), Argus.Rules.core(), Argus.Edb.relations()}

  @impl Herbrand.Lint
  def project(programs) do
    core = Argus.Rules.core()
    primitive = MapSet.new(Argus.Edb.relations(), &Atom.to_string/1)
    {own, others} = Enum.split_with(programs, &(&1.entry == core))

    check(others, Argus.Rules.stages(), schema()) ++
      primitive_reads(others, primitive) ++ Enum.flat_map(own, &core_reads(&1, primitive))
  end

  defp schema, do: MapSet.new(Argus.Schema.names(), &Atom.to_string/1)

  @doc """
  `A007` for programs that are not the core program: each input of
  theirs that is one of `primitive`, the primitive relations' names.
  """
  @spec primitive_reads([Lint.program()], MapSet.t(String.t())) :: [Diagnostic.t()]
  def primitive_reads(programs, primitive) do
    for program <- programs,
        %{name: relation} <- Herbrand.Program.manifest!(program.linked.program).inputs,
        MapSet.member?(primitive, relation) do
      %Diagnostic{
        severity: :error,
        code: "A007",
        message:
          "the `#{program.name}` program reads `#{relation}`, a primitive relation only " <>
            "the core program reads",
        span: declared_at(program.linked, relation),
        notes: [
          "the primitive relations hold a row for each instruction and operand, and move " <>
            "with every edit to a function's body: an engine that read them for a whole " <>
            "program would hold all of it"
        ],
        help:
          "derive what this program needs in Argus.Rules.Core, which is solved a module at " <>
            "a time, and read that"
      }
    end
  end

  @doc """
  `A007` for the core program: each input of its that is not one of
  `primitive`. It runs as a module is extracted, before any fact or
  stage output is written.
  """
  @spec core_reads(Lint.program(), MapSet.t(String.t())) :: [Diagnostic.t()]
  def core_reads(program, primitive) do
    for %{name: relation} <- Herbrand.Program.manifest!(program.linked.program).inputs,
        not MapSet.member?(primitive, relation) do
      %Diagnostic{
        severity: :error,
        code: "A007",
        message: "the core program reads `#{relation}`, which is not a primitive relation",
        span: declared_at(program.linked, relation),
        notes: [
          "the core program is solved for one module as it is extracted, over the rows " <>
            "Argus.Edb writes of it: nothing else exists yet"
        ],
        help: "read a relation of Argus.Rules.Edb, or derive this in a stage"
      }
    end
  end

  @doc """
  The check itself, over any programs: `stages` in the order they run,
  each with its programs' entry modules, and `facts`, the names of the
  relations the facts hold. A program whose entry is in no stage is an
  analysis, and runs after every stage.
  """
  @spec check([Lint.program()], [{atom(), [module()]}], MapSet.t(String.t())) ::
          [Diagnostic.t()]
  def check(programs, stages, facts) do
    by_entry = Map.new(programs, &{&1.entry, &1})
    manifests = Map.new(programs, &{&1.entry, Herbrand.Program.manifest!(&1.linked.program)})

    # Each stage with the programs of it that were handed over, and what
    # its first program publishes.
    stages =
      for {stage, entries} <- stages,
          [first | _] = known = Enum.filter(entries, &is_map_key(by_entry, &1)) do
        {stage, known, published(manifests[first])}
      end

    uneven(stages, by_entry, manifests) ++ unpublished(programs, stages, manifests, facts)
  end

  defp published(manifest), do: manifest |> Manifest.published() |> MapSet.new(& &1.name)

  # A002: a stage's later programs against its first.
  defp uneven(stages, by_entry, manifests) do
    for {stage, [first | others], expected} <- stages,
        entry <- others,
        actual = published(manifests[entry]),
        actual != expected do
      program = by_entry[entry]
      missing = expected |> MapSet.difference(actual) |> Enum.sort()
      extra = actual |> MapSet.difference(expected) |> Enum.sort()

      %Diagnostic{
        severity: :error,
        code: "A002",
        message:
          "the `#{program.name}` program does not publish what `#{by_entry[first].name}` " <>
            "does, in whose place it runs (stage `#{stage}`)",
        span: own(program),
        notes:
          for(
            {what, names} <- [{"it does not write", missing}, {"it alone writes", extra}],
            names != [],
            do: "#{what} #{Enum.map_join(names, ", ", &"`#{&1}.facts`")}"
          ),
        help: "write the same `.facts` outputs from every program of the stage"
      }
    end
  end

  # The first statement written in the program's entry module.
  defp own(%{entry: entry, linked: linked}) do
    index =
      Enum.find(0..(length(linked.program.statements) - 1)//1, fn index ->
        Lint.written_in(linked, index) == entry
      end)

    index && Lint.span(linked, [index])
  end

  # A001: each program's inputs against the facts and the stages before it.
  defp unpublished(programs, stages, manifests, facts) do
    order =
      for {{stage, entries, _published}, at} <- Enum.with_index(stages), into: %{} do
        {stage, {at, entries}}
      end

    for program <- programs,
        runs_at = position(program.entry, order),
        earlier = published_before(stages, order, runs_at),
        %{name: relation} <- manifests[program.entry].inputs,
        not MapSet.member?(facts, relation),
        not MapSet.member?(earlier, relation) do
      %Diagnostic{
        severity: :error,
        code: "A001",
        message:
          "the `#{program.name}` program reads `#{relation}`, which is not a fact relation " <>
            "and which no stage before it publishes",
        span: declared_at(program.linked, relation),
        notes: [source(relation, runs_at, stages, order, programs, manifests)],
        help:
          "output it from the stage that derives it, to `#{relation}.facts`; nothing else " <>
            "writes an input's rows"
      }
    end
  end

  # What the stages before place `runs_at` publish.
  defp published_before(stages, order, runs_at) do
    for {stage, _entries, published} <- stages,
        elem(order[stage], 0) < runs_at,
        reduce: MapSet.new() do
      acc -> MapSet.union(acc, published)
    end
  end

  # Where a program runs: its stage's place, or after every stage.
  defp position(entry, order) do
    Enum.find_value(order, map_size(order), fn {_stage, {at, entries}} ->
      entry in entries and at
    end)
  end

  # Which stage would publish the relation, if any is known to.
  defp source(relation, runs_at, stages, order, programs, manifests) do
    late =
      Enum.find_value(stages, fn {stage, _entries, published} ->
        MapSet.member?(published, relation) and elem(order[stage], 0) >= runs_at and stage
      end)

    derives =
      Enum.find(programs, fn program ->
        position(program.entry, order) < map_size(order) and
          Enum.any?(manifests[program.entry].relations, &(&1.name == relation)) and
          not Enum.any?(manifests[program.entry].inputs, &(&1.name == relation))
      end)

    cond do
      late ->
        "stage `#{late}` publishes it, and does not run before this program"

      derives ->
        "the `#{derives.name}` program (#{inspect(derives.entry)}) derives a relation of " <>
          "this name and does not write it to `#{relation}.facts`"

      true ->
        "no stage derives a relation of this name"
    end
  end

  defp declared_at(linked, relation) do
    Enum.find_value(Enum.with_index(linked.program.statements), fn
      {%IR.Relation{name: ^relation}, index} -> Lint.span(linked, [index], relation)
      _other -> nil
    end)
  end
end
