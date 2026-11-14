defmodule Argus.Graph.Solve do
  @moduledoc """
  The solves: the shared stages, and one per analysis.

    * `stage({program, :stage0})` — the call graph (`Argus.Rules.Stage0`),
      derived once for every analysis that reads it.
    * `stage({program, :arguments})` — what the argument facts say of
      each call (`Argus.Rules.Arguments`): the calls argus knows by
      name, what a call hands its callee, what it does. It reads none of
      stage 0's outputs, and stage 0 none of its inputs but the calls
      themselves: an edit that moves the inputs of one of the two alone
      solves that one alone.
    * `stage({program, :points_to})` — points-to, the full
      program or, when it outgrows its budget, the selective one, or the
      field-insensitive one when that does too (`Argus.Stages`), over stage 0's
      call graph.
    * `stage({program, :values})` — which literals each parameter may
      hold (`Argus.Rules.Values`), or, past its budget, the program that
      knows none, over stage 0's call graph.
    * `stage_output({program, stage, file})` — the digest of one file a
      stage wrote: the second and third cutoff seams. An edit that moves
      instructions but no call leaves the call graph byte-identical, and
      one that moves no process leaves points-to so, and one that moves
      no literal passed between functions leaves the values so; every
      solve reading only those outputs is then valid without running.
    * `analysis_inputs({program, analysis})` — the digest of each file
      the analysis's program reads: a stage's output from the stage (and
      only the stages it reads are demanded: an analysis that reads
      neither never waits for one, nor degrades with it), a relation
      of the schema from `relation` (`Argus.Graph.Relations`). An input
      that is neither is an `Argus.MissingRelationError`, as its missing
      file is to a solve over a facts directory, never an empty relation.
    * `solve({program, analysis})` — the analysis's outputs, each file
      by its digest in the blob store: one `Argus.FlowLog.Solve`, keyed
      by the program's digest and its inputs', and committed (on a
      miss) to the engine this database keeps for the program and the
      analysis, which takes only the inputs whose digests moved. The
      engines stop when the database does (`Roux.Database.shutdown/1`,
      or the exit of the process that opened it).

  A solve that fails — the engine's error or timeout, a stage it reads
  failing, an output the engine did not write, two union values that
  were given one id (`Argus.FlowLog.Values.refused/2`) — is a value,
  `{:error, reason}`, and a transient one: it is not kept in a manifest, and
  neither is anything that read it, so the next run solves again. A
  failed call graph degrades every analysis with the stage's reason, a
  failed points-to stage the analyses reading it with
  `{:points_to, reason}`, and a failed values stage with `{:values,
  reason}` (`Argus.Findings.Degradation`).
  """

  use Roux.Query,
    code: [exclude: &Argus.Graph.Reads.schema_module?/1],
    around: {Argus.Graph.Reads, :around}

  alias Argus.FlowLog.Solve
  alias Argus.FlowLog.Values
  alias Argus.Graph.{Programs, Relations}
  alias Argus.Staged
  alias Argus.Stages
  alias Roux.Blob
  alias Roux.Runtime

  defquery :stage, key: {program, stage}, store: :blob, transient: &match?({:error, _}, &1) do
    case stage do
      :stage0 ->
        with {:ok, outputs} <- solve_program(db, program, :stage0) do
          {:ok, %{outputs: outputs, mode: nil}}
        end

      :arguments ->
        with {:ok, outputs} <- solve_program(db, program, :arguments) do
          {:ok, %{outputs: outputs, mode: nil}}
        end

      :points_to ->
        points_to(db, program)

      :values ->
        values(db, program)
    end
  end

  # The full values program, then the one that knows no value over the
  # same facts when the full one outgrew its budget.
  defp values(db, program) do
    {:ok, full} = Programs.rules_path(:values)
    {:ok, unknown} = Programs.rules_path(:values_unknown)
    programs = %{full => :values, unknown => :values_unknown}

    solve = fn rules_path, _previous ->
      with {:ok, outputs} <- solve_program(db, program, Map.fetch!(programs, rules_path)),
           {:ok, results} <- read_outputs(db, outputs, ["values_overflow.csv"]) do
        {:ok, results, outputs}
      end
    end

    case Stages.values(solve, nil, full, unknown) do
      {:ok, outputs, mode} -> {:ok, %{outputs: outputs, mode: mode}}
      {:error, reason, _outputs} -> Stages.values_failed(reason)
    end
  end

  # The full program, then the selective one over the same facts when
  # the full fixpoint outgrew its budget, and the field-insensitive one
  # when the selective one did too; the stage is the last one's.
  defp points_to(db, program) do
    {:ok, full} = Programs.rules_path(:points_to)
    {:ok, selective} = Programs.rules_path(:points_to_selective)
    {:ok, field_insensitive} = Programs.rules_path(:points_to_field_insensitive)

    programs = %{
      full => :points_to,
      selective => :points_to_selective,
      field_insensitive => :points_to_field_insensitive
    }

    solve = fn rules_path, _previous ->
      with {:ok, outputs} <- solve_program(db, program, Map.fetch!(programs, rules_path)),
           {:ok, results} <-
             read_outputs(db, outputs, ["points_to_overflow.csv", "hub_object.csv"]) do
        {:ok, results, outputs}
      end
    end

    case Stages.points_to(solve, nil, full, selective, field_insensitive) do
      {:ok, outputs, mode} -> {:ok, %{outputs: outputs, mode: mode}}
      {:error, reason, _outputs} -> Stages.failed(reason)
    end
  end

  defquery :stage_output, key: {program, stage, file} do
    case Runtime.query(db, :stage, {program, stage}) do
      {:ok, %{outputs: %{^file => digest}}} -> {:ok, digest}
      {:ok, _} -> {:error, {:missing_output, file}}
      {:error, _} = error -> error
    end
  end

  defquery :analysis_inputs, key: {program, analysis} do
    with {:ok, io} <- Runtime.query(db, :program_io, analysis) do
      inputs(db, program, io.inputs)
    end
  end

  # Where one input file of a program comes from, by its digest: the
  # stage that publishes it (`Argus.Staged`, read off the stages'
  # programs), or the program's facts.
  defp input(db, program, relation, file) do
    case Staged.stage_of_file(file) do
      {:ok, stage} -> stage_input(db, program, stage, file)
      :error -> relation_input(db, program, relation, file)
    end
  end

  defp stage_input(db, program, stage, file) do
    case {stage, Runtime.query(db, :stage_output, {program, stage, file})} do
      {_stage, {:ok, digest}} -> {:ok, {:cas, digest}}
      # Every analysis degrades with the call graph's own reason, and
      # with the arguments stage's, which nearly every one reads too.
      {:stage0, {:error, reason}} -> {:error, reason}
      {:arguments, {:error, reason}} -> {:error, reason}
      {stage, {:error, {stage, _}} = error} -> error
      {stage, {:error, reason}} -> {:error, {stage, reason}}
    end
  end

  # A relation of the program's facts: one the schema declares, which
  # holds the rows the program's modules have for it, none when they
  # have none; an in-process one is extracted for the program that reads
  # it (`Argus.Graph.Relations`).
  #
  # An input that is neither a stage's nor the schema's is nobody's to
  # write: a staged relation its stage does not publish, or a name
  # misspelled. A facts directory has no file for it and its solve says
  # so (`Argus.FlowLog.run/3`); here it would have been an empty
  # relation, and the rules reading it silently without rows. So it is
  # the same error.
  defp relation_input(db, program, name, file) do
    case schema_relation(name) do
      {:ok, relation} ->
        {:ok, {:relation, relation, Runtime.query(db, :relation, {program, relation})}}

      :error ->
        {:error, %Argus.MissingRelationError{relation: name, path: file, reason: :unwritten}}
    end
  end

  defp schema_relation(name) do
    relation = String.to_existing_atom(name)

    # Its columns alone: whether the schema has it reads none of its prose.
    case Argus.Schema.columns(relation) do
      {:ok, _columns} -> {:ok, relation}
      :error -> :error
    end
  rescue
    ArgumentError -> :error
  end

  defquery :solve, key: {program, analysis}, store: :blob, transient: &match?({:error, _}, &1) do
    with {:ok, digest} <- Runtime.query(db, :program_digest, analysis),
         {:ok, io} <- Runtime.query(db, :program_io, analysis),
         {:ok, inputs} <- Runtime.query(db, :analysis_inputs, {program, analysis}) do
      run(db, program, analysis, digest, io, inputs)
    end
  end

  # A stage's program solved over the program's relations and, for the
  # points-to and values stages, what the stages before them publish.
  defp solve_program(db, program, stage_program) do
    with {:ok, digest} <- Runtime.query(db, :program_digest, stage_program),
         {:ok, io} <- Runtime.query(db, :program_io, stage_program),
         {:ok, inputs} <- inputs(db, program, io.inputs) do
      run(db, program, stage_program, digest, io, inputs)
    end
  end

  # Analyses and stages resolve the same input sources and stop at the first
  # missing relation. Sort both so their solve keys are deterministic.
  defp inputs(db, program, inputs) do
    Enum.reduce_while(inputs, {:ok, []}, fn {relation, file}, {:ok, acc} ->
      case input(db, program, relation, file) do
        {:ok, source} -> {:cont, {:ok, [{relation, file, source} | acc]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, inputs} -> {:ok, Enum.sort(inputs)}
      error -> error
    end
  end

  # How long a commit may run and how many workers an engine has decide
  # no output: the program's digest carries the toolchain's, which does.
  # Read without an edge, so a timeout raised solves nothing again.
  defp run(db, program, rules_program, digest, io, inputs) do
    {:ok, solver} = Runtime.untracked(fn -> Programs.solver(db) end)
    {:ok, path} = Programs.rules_path(rules_program)
    key = {digest, Enum.map(inputs, fn {_name, file, source} -> {file, identity(source)} end)}
    outputs = io.outputs |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort()

    engine = fn ->
      with {:ok, built} <- Argus.FlowLog.engine(path) do
        if built.digest != digest do
          {:error, {:flowlog_stale_engine, built.executable, digest, built.digest}}
        else
          {:ok,
           %{
             lineage: {program, rules_program},
             owner: db.supervisor,
             start: [
               executable: built.executable,
               args: built.args,
               digest: digest,
               workers: Map.get(solver, :workers, :auto),
               log: Argus.FlowLog.Toolchain.run_log(built.toolchain, digest)
             ]
           }}
        end
      end
    end

    result =
      Solve.run(db.blob, key, fn -> placed(db, program, inputs) end, outputs, engine,
        timeout: Map.get(solver, :timeout, Argus.FlowLog.default_timeout())
      )

    with {:ok, written} <- result,
         :ok <- answered(db, io, written) do
      Runtime.hold(Map.values(written))
      {:ok, written}
    end
  end

  # A solve of a program that holds union values as ids has an answer
  # only when its collision output is empty (`Argus.FlowLog.Values`): two
  # values under one id make every row of it mean nothing, so the solve
  # fails, and so does everything that reads it, before a row is read.
  defp answered(db, io, written) do
    case Map.get(io, :values) do
      nil ->
        :ok

      plan ->
        files = Map.new(io.outputs)

        refusals =
          for relation <- Values.refusal_outputs(plan),
              file = Map.get(files, relation),
              digest = file && Map.get(written, file),
              digest != nil,
              do: {relation, file, digest}

        with {:ok, rows} <- refusal_rows(db, refusals), do: Values.refused(plan, rows)
    end
  end

  defp refusal_rows(db, refusals) do
    Enum.reduce_while(refusals, {:ok, %{}}, fn {relation, file, digest}, {:ok, rows} ->
      case Solve.rows(db.blob, file, digest) do
        {:ok, found} -> {:cont, {:ok, Map.put(rows, relation, found)}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp identity({:cas, digest}), do: {:cas, digest}
  defp identity({:relation, _relation, digest}), do: {:relation, digest}

  # Each input as the engine reads it, by relation name with the
  # identity its content goes by: a stage's output by its entry, and
  # every relation of the program's facts assembled (or remembered) in
  # one pass.
  defp placed(db, program, inputs) do
    relations =
      for {_name, _file, {:relation, relation, digest}} <- inputs, do: {relation, digest}

    with {:ok, files} <- Relations.files(db, program, relations) do
      {:ok,
       Enum.map(inputs, fn
         {name, file, {:cas, digest} = source} ->
           :ok = present!(db, program, file, digest)
           {name, source, identity(source)}

         {name, _file, {:relation, relation, _digest} = source} ->
           {name, {:cas, Map.fetch!(files, relation)}, identity(source)}
       end)}
    end
  end

  # A stage's output a solve links, in the store: an entry that vanished
  # (another store than the one the stage ran in, a collection) is
  # derived again by reading the stage, whose value is then missing too
  # and computed again — solved again, as its solve's outputs are no
  # longer kept — with the same digests.
  defp present!(db, program, file, digest) do
    store = db.blob

    unless Blob.member?(store, digest) do
      {:ok, stage} = Staged.stage_of_file(file)
      _ = Runtime.untracked(fn -> Runtime.query(db, :stage, {program, stage}) end)

      unless Blob.member?(store, digest) do
        raise Blob.MissingError, store: store.root, digest: digest
      end
    end

    :ok
  end

  @doc """
  The rows of a solve's outputs, by relation name (each file's name
  without its extension), for the files named: what the stage's policy
  and the findings read back.
  """
  @spec read_outputs(Roux.Database.t(), %{String.t() => String.t()}, [String.t()] | :csv) ::
          {:ok, %{String.t() => [[String.t()]]}} | {:error, term()}
  def read_outputs(db, outputs, which) do
    files =
      case which do
        :csv -> for {file, _} <- outputs, Path.extname(file) == ".csv", do: file
        files -> Enum.filter(files, &Map.has_key?(outputs, &1))
      end

    Enum.reduce_while(files, {:ok, %{}}, fn file, {:ok, acc} ->
      case Solve.rows(db.blob, file, Map.fetch!(outputs, file)) do
        {:ok, rows} -> {:cont, {:ok, Map.put(acc, Path.rootname(file), rows)}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end
end
