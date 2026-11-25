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
    * `stage({program, {:custom, path}})` — a program of the session's
      extension solved as a stage (`Argus.Graph.Extension`), over the
      facts and what the extension's stages before it publish.
    * `stage_values({program, stage})` — what a stage hands its readers
      of the union values in what it publishes: the plan of the program
      that ran (`Argus.FlowLog.Values`) and the file of each of its
      outputs, or `nil` for a stage whose program holds no value.
    * `values_checked({program, type})` — that no two values of a union
      type the facts hold share an id: each constructor's given relation
      has one row for each id (`Argus.Values.collided/1`). The shipped
      programs take the values they are given as checked
      (`Argus.Rules.tree/1`), so a solve of one that reads a value
      demands this of every type its inputs' values may be of, before
      it reads a row. Asked once for a session's facts, where each
      program that held a value read every constructor's rows to look;
      a collision is the error a solve that found one answers,
      `{:value_collision, type, {salt, bits}}`.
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
      file is to a solve over a facts directory, never an empty relation;
      and so is `line_info`, the one relation of the schema the graph
      hands to no solve (`Argus.Graph.Relations.left_out/0`).
      An input that is given a constructor's rows (a program that holds
      union values, `Argus.FlowLog.Values`) is the facts' given relation
      of that constructor together with the rows each stage the program
      reads wrote of it (`Argus.FlowLog.Values.handed/2`): one source as
      it is, several as one file of all their rows, none as the empty
      relation. Rows that come from two stages are held to one row for
      each id where they are put together: each stage held what it
      built apart from what it was given, and neither from what the
      other built.
    * `solve({program, analysis})` — the analysis's outputs, each file
      by its digest in the blob store: one `Argus.FlowLog.Solve`, keyed
      by the program's digest and its inputs', and committed (on a
      miss) to the engine this database keeps for the program and the
      analysis, which takes only the inputs whose digests moved. The
      engines stop when the database does (`Roux.Database.shutdown/1`,
      or the exit of the process that opened it).

  A solve that fails — the engine's error or timeout, a stage it reads
  failing, an output the engine did not write, two union values that
  were given one id (`Argus.FlowLog.Values.refused/2`), values written
  under another salt or width than the program's (`{:value_ids,
  program, {source, theirs}}`) or declared otherwise than it declares
  them (`{:value_declared, type, stage}`) — is a value,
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
  alias Argus.Graph.{Extension, Programs, Relations}
  alias Argus.Staged
  alias Argus.Stages
  alias Roux.Blob
  alias Roux.Runtime

  defquery :stage, key: {program, stage}, store: :blob, transient: &match?({:error, _}, &1) do
    case stage do
      :stage0 -> single(db, program, :stage0)
      :arguments -> single(db, program, :arguments)
      :points_to -> points_to(db, program)
      :values -> values(db, program)
      {:custom, _path} = custom -> single(db, program, custom)
    end
  end

  # A stage of one program.
  defp single(db, program, stage_program) do
    with {:ok, outputs} <- solve_program(db, program, stage_program) do
      staged(db, stage_program, outputs, nil)
    end
  end

  # A stage's value: its outputs and the mode it ran in, and, when the
  # program that ran holds union values, what reads its ids
  # (`stage_values`): `nil` for a stage whose program holds none.
  defp staged(db, ran, outputs, mode) do
    case Runtime.query(db, :program_io, ran) do
      {:ok, %{values: nil}} ->
        {:ok, %{outputs: outputs, mode: mode, values: nil}}

      {:ok, %{values: plan} = io} ->
        {:ok, %{outputs: outputs, mode: mode, values: %{plan: plan, files: Map.new(io.outputs)}}}

      {:error, _} = error ->
        error
    end
  end

  # The full values program, then the one that knows no value over the
  # same facts when the full one outgrew its budget.
  defp values(db, program) do
    {:ok, full} = Programs.rules_path(:values)
    {:ok, unknown} = Programs.rules_path(:values_unknown)
    programs = %{full => :values, unknown => :values_unknown}

    solve = fn rules_path, _previous ->
      ran = Map.fetch!(programs, rules_path)

      with {:ok, outputs} <- solve_program(db, program, ran),
           {:ok, results} <- read_outputs(db, outputs, ["values_overflow.csv"]) do
        {:ok, results, {ran, outputs}}
      end
    end

    case Stages.values(solve, nil, full, unknown) do
      {:ok, {ran, outputs}, mode} -> staged(db, ran, outputs, mode)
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
      ran = Map.fetch!(programs, rules_path)

      with {:ok, outputs} <- solve_program(db, program, ran),
           {:ok, results} <-
             read_outputs(db, outputs, ["points_to_overflow.csv", "hub_object.csv"]),
           {:ok, results} <- hubs_named(db, ran, outputs, results) do
        {:ok, results, {ran, outputs}}
      end
    end

    case Stages.points_to(solve, nil, full, selective, field_insensitive) do
      {:ok, {ran, outputs}, mode} -> staged(db, ran, outputs, mode)
      {:error, reason, _outputs} -> Stages.failed(reason)
    end
  end

  # The output a selective or field-insensitive solve names its hub
  # objects in.
  @hub_object "hub_object"

  # The hub objects a selective or field-insensitive solve reports, each
  # as the name a notice shows it by (`Argus.Values`, "An object"). The
  # solve wrote an object as its id: it is read back by the program's
  # plan, from the rows the solve wrote of the constructors an object
  # is made of. A solve that reports none reads no such row.
  defp hubs_named(db, ran, outputs, %{@hub_object => [_ | _] = hubs} = results) do
    case Runtime.query(db, :program_io, ran) do
      {:ok, %{values: %{outputs: %{@hub_object => {relation, columns}}} = plan} = io} ->
        files = Map.new(io.outputs)

        constructors =
          for type <- held(plan, for({:value, type} <- columns, do: type), []),
              %{relation: constructor} when constructor != nil <- plan.types[type].constructors,
              do: Map.fetch!(files, constructor)

        with {:ok, written} <- read_outputs(db, outputs, constructors),
             {:ok, %{@hub_object => named}} <-
               Values.decode(plan, Map.put(written, relation, hubs)) do
          {:ok, Map.put(results, @hub_object, named)}
        end

      {:ok, _holds_no_value} ->
        {:ok, results}

      {:error, _} = error ->
        error
    end
  end

  defp hubs_named(_db, _ran, _outputs, results), do: {:ok, results}

  # The types whose values stand inside a value of one of `types`, those
  # among them: the constructors whose rows read such a value back.
  defp held(_plan, [], seen), do: seen

  defp held(plan, [type | rest], seen) do
    if type in seen do
      held(plan, rest, seen)
    else
      inner =
        for %{fields: fields} <- plan.types[type].constructors,
            field <- fields,
            type <- inside(field),
            do: type

      held(plan, inner ++ rest, [type | seen])
    end
  end

  defp inside({:leaf, _index, {:value, type}}), do: [type]
  defp inside({:leaf, _index, _kind}), do: []
  defp inside({:record, shapes}), do: Enum.flat_map(shapes, &inside/1)

  @doc """
  What the stages `analyses` read ran as, where one did not run in full
  (`t:Argus.Findings.notice/0`): the points-to stage selective or
  field-insensitive, with the objects it resolved so, and the values
  stage knowing no value.

  `analyses` are the programs of the analyses a run reports for (a
  built-in's name, a program's `{:custom, path}`). The stages they
  read are found from the programs, a stage's own reads among them, and
  each is asked of the graph: an answer the analyses' solves already
  demanded. A stage none of them reads is not asked, and so is neither
  solved for the notice nor reported from a run before; one that
  failed says nothing here, since its readers degraded with its reason.
  """
  @spec stage_notices(Roux.Database.t(), term(), [Argus.Analysis.analysis()]) ::
          [Argus.Findings.notice()]
  def stage_notices(db, program, analyses) when is_list(analyses) do
    read = stages_read(db, analyses, MapSet.new())

    values =
      with true <- MapSet.member?(read, :values),
           {:ok, %{mode: :unknown}} <- Runtime.query(db, :stage, {program, :values}) do
        [:values_unknown]
      else
        _full_or_unread -> []
      end

    points_to =
      with true <- MapSet.member?(read, :points_to),
           {:ok, %{mode: mode}} <- Runtime.query(db, :stage, {program, :points_to}) do
        case mode do
          {:selective, hubs} -> [{:points_to_selective, hubs}]
          {:field_insensitive, objects} -> [{:points_to_field_insensitive, objects}]
          _full -> []
        end
      else
        _failed_or_unread -> []
      end

    values ++ points_to
  end

  # The shipped stages the programs read, and those the stages read in
  # turn: a stage is named as the program it runs in full.
  defp stages_read(_db, [], seen), do: seen

  defp stages_read(db, [reader | rest], seen) do
    stages =
      case Runtime.query(db, :program_io, reader) do
        {:ok, %{inputs: inputs}} ->
          for {_name, file} <- inputs,
              {:ok, stage} <- [Staged.stage_of_file(file)],
              not MapSet.member?(seen, stage),
              uniq: true,
              do: stage

        {:error, _reason} ->
          []
      end

    stages_read(db, stages ++ rest, Enum.into(stages, seen))
  end

  defquery :stage_values, key: {program, stage} do
    case Runtime.query(db, :stage, {program, stage}) do
      {:ok, %{values: values}} -> {:ok, values}
      {:error, _} = error -> error
    end
  end

  defquery :values_checked, key: {program, type} do
    declared = Extension.declared(db)

    case Enum.find(declared.types, fn {name, _type} -> Atom.to_string(name) == type end) do
      # A type the facts do not declare has no given rows among them.
      nil -> :ok
      {_name, declared_type} -> facts_checked(db, program, type, declared_type)
    end
  end

  defp facts_checked(db, program, type, declared_type) do
    relations =
      for %{name: relation} <- Argus.Values.given([declared_type]),
          digest = Runtime.query(db, :relation, {program, relation}),
          digest != "empty",
          do: {relation, digest}

    with {:ok, files} <- Relations.files(db, program, relations) do
      collided? =
        Enum.any?(relations, fn {relation, _digest} ->
          {:ok, content} = Blob.get(db.blob, Map.fetch!(files, relation))
          Argus.Values.collided([content]) != nil
        end)

      if collided?, do: {:error, value_collision(db, type)}, else: :ok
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
      inputs(db, program, analysis, io)
    end
  end

  # Where one input file of a program comes from, by its digest: the
  # stage that publishes it (`Argus.Staged`, read off the stages'
  # programs; for a session with stages of its own, one of those,
  # `Argus.Graph.Extension`), or the program's facts.
  defp input(db, program, reader, relation, file) do
    case stage_of(db, reader, file) do
      {:ok, stage} -> stage_input(db, program, stage, file)
      :error -> relation_input(db, program, reader, relation, file)
    end
  end

  defp stage_of(db, reader, file) do
    with :error <- Staged.stage_of_file(file), do: Extension.stage_of(db, reader, file)
  end

  defp stage_input(db, program, stage, file) do
    case Runtime.query(db, :stage_output, {program, stage, file}) do
      {:ok, digest} -> {:ok, {:stage, stage, digest}}
      {:error, reason} -> stage_failed(stage, reason)
    end
  end

  # A reader's error for a stage that failed. Every analysis degrades
  # with the call graph's own reason, and with the arguments stage's,
  # which nearly every one reads too.
  defp stage_failed(stage, reason) when stage in [:stage0, :arguments], do: {:error, reason}
  defp stage_failed(stage, {stage, _reason} = failed), do: {:error, failed}
  defp stage_failed(stage, reason), do: {:error, {stage, reason}}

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
  #
  # A relation the graph hands to no solve (`Relations.left_out/0`:
  # `line_info`) has no digest a solve could be keyed by, and would be
  # read the same way: without rows. Refused by its name too.
  #
  # A stage of the session's own whose program cannot be read publishes
  # nothing anyone can see, so an input nobody else writes may be its:
  # the reader fails with that stage's reason, which says what to mend,
  # where "unwritten" would send its author looking for a misspelling.
  defp relation_input(db, program, reader, name, file) do
    case schema_relation(db, name) do
      {:ok, relation} ->
        if relation in Relations.left_out(),
          do:
            {:error, %Argus.MissingRelationError{relation: name, path: file, reason: :left_out}},
          else: {:ok, {:relation, relation, Runtime.query(db, :relation, {program, relation})}}

      :error ->
        with :none <- Extension.unreadable_stage(db, reader) do
          {:error, %Argus.MissingRelationError{relation: name, path: file, reason: :unwritten}}
        end
    end
  end

  # The schema's relation of that name, or one the session's extension
  # declares.
  defp schema_relation(db, name) do
    # Its columns alone: whether the schema has it reads none of its prose.
    with {:ok, relation} <- existing_atom(name),
         {:ok, _columns} <- Argus.Schema.columns(relation) do
      {:ok, relation}
    else
      :error -> Extension.relation(db, name)
    end
  end

  # A name no atom spells is no relation's. Only the lookup is rescued:
  # an `ArgumentError` from reading the schema or the extension is a
  # fault of its own, and is not to read as a relation nobody writes.
  defp existing_atom(name) do
    {:ok, String.to_existing_atom(name)}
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
         {:ok, inputs} <- inputs(db, program, stage_program, io) do
      run(db, program, stage_program, digest, io, inputs)
    end
  end

  # Analyses and stages resolve the same input sources and stop at the first
  # missing relation. Sort both so their solve keys are deterministic.
  #
  # An input that is given a constructor's rows (the plan's `given`) is
  # resolved after the others: what it holds depends on the stages they
  # were read from.
  defp inputs(db, program, reader, io) do
    plan = io.values
    given = if plan, do: plan.given, else: %{}
    {given_inputs, plain} = Enum.split_with(io.inputs, &is_map_key(given, elem(&1, 0)))

    with {:ok, plain} <- plain_inputs(db, program, reader, plain),
         :ok <- reads_text(db, reader, plan, plain),
         stages = value_stages(plan, plain),
         :ok <- checked(db, program, plan, stages),
         {:ok, given} <- given_inputs(db, program, plan, given_inputs, stages) do
      {:ok, Enum.sort(plain ++ given)}
    end
  end

  # A program with no plan is `.dl` text, or a rule module that
  # declares a valued column as text: a relation that holds union
  # values holds ids it has no rows for, and would answer rows that
  # mean nothing. Refused by name; the program is to be a rule module
  # that declares the type (`Argus.Analysis.Catalog.written/1`).
  defp reads_text(_db, _reader, plan, _plain) when plan != nil, do: :ok

  defp reads_text(db, reader, nil, plain) do
    case Enum.find(plain, fn {name, _file, source} -> valued?(db, name, source) end) do
      nil -> :ok
      {name, _file, _source} -> {:error, {:valued_relation, name, reader_path(reader)}}
    end
  end

  defp valued?(db, _name, {:relation, relation, _digest}) do
    columns =
      with :error <- Argus.Schema.columns(relation),
           do: Map.fetch(Extension.declared(db).columns, relation)

    match?({:ok, _}, columns) and
      Enum.any?(elem(columns, 1), fn {_field, kind} -> Argus.Values.type_of(kind) != nil end)
  end

  # A shipped stage's relation, by its declared columns; a session's
  # own stage is read by a program of the session's own.
  defp valued?(_db, name, {:stage, _stage, _digest}) do
    case Staged.columns(name) do
      {:ok, columns} ->
        Enum.any?(columns, fn {_field, kind} -> Argus.Values.type_of(kind) != nil end)

      :error ->
        false
    end
  end

  defp reader_path({:custom, path}), do: path
  defp reader_path(program), do: program

  # The stages a program that holds values may hold an id from: each
  # stage it reads a relation from. A stage that publishes an id writes
  # the rows of the value it stands for out with it, whether it built
  # the value or was handed it (`Herbrand.Pass.Constructors`), so the
  # stages a stage read in its turn need not be asked.
  defp value_stages(nil, _plain), do: []

  defp value_stages(_plan, plain) do
    for({_relation, _file, {:stage, stage, _digest}} <- plain, uniq: true, do: stage)
    |> Enum.sort()
  end

  # A program that takes its given values as checked is solved only over
  # values that were: of every type a value in an input it reads may be
  # of, whether or not it reads the type's rows. A program that only
  # joins two relations on a value would join two values under one id
  # as one.
  #
  #   * The facts' values are checked once for the session
  #     (`values_checked`), and are the program's only when it was
  #     lowered as they were written.
  #   * A stage that builds a constructor's values was given every row
  #     of it the facts hold, and every row the stages it reads built,
  #     and held its own apart from them. So the facts' rows and one
  #     stage's are checked rows, and rows two stages built are checked
  #     here, where a program reads both: neither need have been given
  #     the other's.
  defp checked(_db, _program, nil, _stages), do: :ok

  defp checked(db, program, plan, stages) do
    case Values.checked(plan) do
      [] ->
        :ok

      types ->
        with :ok <- facts_values_checked(db, program, plan, types),
             {:ok, built} <- built(db, program, types, stages),
             :ok <- stages_apart(db, built) do
          within_limits(db, program, plan, built)
        end
    end
  end

  # A program that builds no value of a type with a `bound:` counts
  # none: every value of the type it holds is one it is given, and the
  # given ones are counted here (`Argus.FlowLog.Values`, `uncounted`).
  # They are the rows of the type's constructors that the facts hold
  # and that the stages the program reads wrote, each different row
  # once: what the program is given of the constructors it reads, and
  # would be of the others. More than the limit is the answer a solve
  # that counted would give.
  defp within_limits(db, program, plan, built) do
    plan
    |> Values.uncounted()
    |> Enum.sort()
    |> Enum.reduce_while(:ok, fn {type, limit}, :ok ->
      case given_rows(db, program, type, built) do
        {:ok, rows} when rows > limit -> {:halt, {:error, {:value_limit, type, rows, limit}}}
        {:ok, _within} -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp given_rows(db, program, type, built) do
    relations =
      for {name, declared} <- Extension.declared(db).types,
          Atom.to_string(name) == type,
          %{name: relation, constructor: constructor} <- Argus.Values.given([declared]),
          digest = Runtime.query(db, :relation, {program, relation}),
          digest != "empty",
          do: {Atom.to_string(constructor), relation, digest}

    facts = for {_constructor, relation, digest} <- relations, do: {relation, digest}

    with {:ok, files} <- Relations.files(db, program, facts) do
      of_facts =
        Map.new(relations, fn {constructor, relation, _digest} ->
          {constructor, [Map.fetch!(files, relation)]}
        end)

      of_stages =
        for {{^type, constructor}, digests} <- built, into: %{}, do: {constructor, digests}

      of_facts
      |> Map.merge(of_stages, fn _constructor, facts, stages -> facts ++ stages end)
      |> Enum.reduce_while({:ok, 0}, fn {_constructor, digests}, {:ok, sum} ->
        case rows_held(db.blob, digests) do
          {:ok, rows} -> {:cont, {:ok, sum + rows}}
          {:error, _} = error -> {:halt, error}
        end
      end)
    end
  end

  # How many different rows the entries hold between them, remembered
  # by the entry that holds them all.
  defp rows_held(store, [digest]) do
    key = {__MODULE__, :rows_held, digest}

    case Blob.recall(store, key) do
      {:ok, rows} when is_integer(rows) ->
        {:ok, rows}

      _miss ->
        with {:ok, [content]} <- contents(store, [digest]) do
          rows = Argus.Values.held([content])
          _ = Blob.remember(store, key, rows)
          {:ok, rows}
        end
    end
  end

  # Rows of several sources: a stage's rows of a constructor hold those
  # it was given, the facts' among them, and a row two sources hold is
  # one value, so they are counted as one file of each different row
  # (`united/3`, which a program that reads the constructor is handed
  # too). Two stages' rows were held apart already (`stages_apart/2`).
  defp rows_held(store, digests) do
    with {:ok, digest} <- united(store, digests, false), do: rows_held(store, [digest])
  end

  defp facts_values_checked(db, program, plan, types) do
    declared = for {name, _type} <- Extension.declared(db).types, do: Atom.to_string(name)

    Enum.reduce_while(types, :ok, fn type, :ok ->
      with true <- type in declared,
           {same, same} <- {Values.ids(plan), Extension.value_ids(db)},
           :ok <- Runtime.query(db, :values_checked, {program, type}) do
        {:cont, :ok}
      else
        # A type the facts do not declare has no value among them.
        false -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
        {ours, theirs} -> {:halt, {:error, {:value_ids, ours, {:facts, theirs}}}}
      end
    end)
  end

  # Each constructor of `types` with the rows each stage wrote of it,
  # by their digests.
  defp built(db, program, types, stages) do
    Enum.reduce_while(stages, {:ok, %{}}, fn stage, {:ok, acc} ->
      with {:ok, %{plan: theirs, files: files}} <-
             Runtime.query(db, :stage_values, {program, stage}),
           {:ok, rows} <- stage_rows(db, program, stage, theirs, files, types) do
        {:cont, {:ok, Map.merge(acc, rows, fn _constructor, before, more -> before ++ more end)}}
      else
        {:ok, nil} -> {:cont, {:ok, acc}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp stage_rows(db, program, stage, theirs, files, types) do
    relations =
      for type <- types,
          %{constructors: constructors} <- [Map.get(theirs.types, type)],
          %{name: constructor, relation: relation} when relation != nil <- constructors,
          do: {{type, constructor}, Map.fetch!(files, relation)}

    Enum.reduce_while(relations, {:ok, %{}}, fn {constructor, file}, {:ok, acc} ->
      # The rows are read by their digest (`united/3`, `rows_held/2`),
      # so the entry is to be there.
      with {:ok, digest} <- Runtime.query(db, :stage_output, {program, stage, file}),
           :ok <- present(db, program, stage, digest) do
        {:cont, {:ok, Map.put(acc, constructor, [digest])}}
      else
        {:error, reason} -> {:halt, {:error, {stage, reason}}}
      end
    end)
  end

  defp stages_apart(db, built) do
    Enum.reduce_while(built, :ok, fn
      {{type, _constructor}, [_, _ | _] = digests}, :ok ->
        case united(db.blob, digests, true) do
          {:ok, _digest} -> {:cont, :ok}
          {:error, :collided} -> {:halt, {:error, value_collision(db, type)}}
          {:error, _} = error -> {:halt, error}
        end

      {_constructor, _one_stage}, :ok ->
        {:cont, :ok}
    end)
  end

  defp value_collision(db, type), do: {:value_collision, type, Extension.value_ids(db)}

  defp plain_inputs(db, program, reader, inputs) do
    Enum.reduce_while(inputs, {:ok, []}, fn {relation, file}, {:ok, acc} ->
      case input(db, program, reader, relation, file) do
        {:ok, source} -> {:cont, {:ok, [{relation, file, source} | acc]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  # A program that holds values and reads a stage is held to the stage's
  # ids and declarations whether or not it is given a row.
  defp given_inputs(_db, _program, nil, [], _stages), do: {:ok, []}

  # Each given input's rows: the facts' given relation of its
  # constructor, where the facts declare the type, and the rows of that
  # constructor each stage the program reads wrote
  # (`Argus.FlowLog.Values.handed/2`). An id is computed
  # from the value's contents, so the rows of every source are rows of
  # one relation, and a value two of them hold is one row twice.
  defp given_inputs(db, program, plan, given, stages) do
    with {:ok, handed} <- handed(db, program, plan, stages),
         {:ok, facts} <- given_facts(db, program, plan, given) do
      {:ok,
       for {relation, file} <- given do
         sources = List.wrap(Map.get(facts, relation)) ++ Map.get(handed, relation, [])

         source =
           case sources do
             [] -> :empty
             [one] -> one
             several -> {:union, several}
           end

         {relation, file, source}
       end}
    end
  end

  # For each given input, the outputs of the stages that hold its
  # constructor's rows, each by its digest.
  defp handed(db, program, plan, stages) do
    Enum.reduce_while(stages, {:ok, %{}}, fn stage, {:ok, acc} ->
      with {:ok, %{plan: theirs, files: files}} <-
             Runtime.query(db, :stage_values, {program, stage}),
           {:ok, handed} <- hands(theirs, plan, stage),
           {:ok, sources} <- handed_sources(db, program, stage, handed, files) do
        {:cont, {:ok, Map.merge(acc, sources, fn _input, before, more -> before ++ more end)}}
      else
        # A stage whose program holds no value hands none.
        {:ok, nil} -> {:cont, {:ok, acc}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp hands(theirs, plan, stage) do
    case Values.handed(theirs, plan) do
      {:ok, handed} -> {:ok, handed}
      {:error, {:ids, from, to}} -> {:error, {:value_ids, to, {stage, from}}}
      {:error, {:declared, type}} -> {:error, {:value_declared, type, stage}}
    end
  end

  defp handed_sources(db, program, stage, handed, files) do
    Enum.reduce_while(handed, {:ok, %{}}, fn {input, output}, {:ok, acc} ->
      file = Map.fetch!(files, output)

      case Runtime.query(db, :stage_output, {program, stage, file}) do
        {:ok, digest} -> {:cont, {:ok, Map.put(acc, input, [{:stage, stage, digest}])}}
        {:error, reason} -> {:halt, {:error, {stage, reason}}}
      end
    end)
  end

  # The facts' given relation of each given input's constructor that
  # has rows. The facts' ids are written under the session's
  # `value_ids`, and are the program's only when it was lowered alike.
  defp given_facts(db, program, plan, given) do
    Enum.reduce_while(given, {:ok, %{}}, fn {name, _file}, {:ok, acc} ->
      with {:ok, relation} <- Extension.relation(db, name),
           digest when digest != "empty" <- Runtime.query(db, :relation, {program, relation}) do
        case {Values.ids(plan), Extension.value_ids(db)} do
          {same, same} ->
            {:cont, {:ok, Map.put(acc, name, {:relation, relation, digest})}}

          {ours, theirs} ->
            {:halt, {:error, {:value_ids, ours, {:facts, theirs}}}}
        end
      else
        _no_rows -> {:cont, {:ok, acc}}
      end
    end)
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

    given = if io.values, do: io.values.given, else: %{}

    result =
      Solve.run(db.blob, key, fn -> placed(db, program, inputs, given) end, outputs, engine,
        timeout: Map.get(solver, :timeout, Argus.FlowLog.default_timeout()),
        # A stop two values under one id made is the collision, read
        # from what the engine wrote as it stopped.
        stopped: &Values.halted(io.values, &1, Map.new(io.outputs), &2)
      )

    with {:ok, written} <- result,
         :ok <- answered(db, io, written) do
      Runtime.hold(Map.values(written))
      {:ok, written}
    else
      {:error, reason} -> {:error, stopped(io, reason)}
    end
  end

  # An engine names the relation it stopped at, which in a program that
  # holds union values may be one that counts a type's.
  defp stopped(%{values: nil}, reason), do: reason
  defp stopped(%{values: plan}, reason), do: Values.stopped(plan, reason)

  # A solve of a program that holds union values as ids has an answer
  # only when its collision output is empty (`Argus.FlowLog.Values`): two
  # values under one id make every row of it mean nothing, so the solve
  # fails, and so does everything that reads it, before a row is read.
  defp answered(db, io, written) do
    case io.values do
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

  # What an input's content goes by in a solve's key: a stage's output
  # by its entry, a relation of the facts by its digest, and a given
  # input of several sources by theirs.
  defp identity({:stage, _stage, digest}), do: {:cas, digest}
  defp identity({:relation, _relation, digest}), do: {:relation, digest}
  defp identity(:empty), do: :empty
  defp identity({:union, sources}), do: {:union, Enum.map(sources, &identity/1)}

  # Each input as the engine reads it, by relation name with the
  # identity its content goes by: a stage's output by its entry, and
  # every relation of the program's facts assembled (or remembered) in
  # one pass.
  defp placed(db, program, inputs, given) do
    relations =
      for {_name, _file, source} <- inputs,
          {:relation, relation, digest} <- sources(source),
          uniq: true,
          do: {relation, digest}

    with {:ok, files} <- Relations.files(db, program, relations) do
      Enum.reduce_while(Enum.reverse(inputs), {:ok, []}, fn {name, _file, source}, {:ok, acc} ->
        case entry(db, program, source, files) do
          {:ok, digest} ->
            {:cont, {:ok, [{name, {:cas, digest}, identity(source)} | acc]}}

          # Two stages' rows of one constructor, with two values under
          # one id between them: the type's, as a solve answers it.
          {:error, :collided} ->
            {type, _constructor, _columns} = Map.fetch!(given, name)
            {:halt, {:error, value_collision(db, type)}}

          {:error, _} = error ->
            {:halt, error}
        end
      end)
    end
  end

  defp sources({:union, sources}), do: sources
  defp sources(source), do: [source]

  # The store's entry that holds a source's rows.
  defp entry(db, program, {:stage, stage, digest}, _files) do
    case present(db, program, stage, digest) do
      :ok -> {:ok, digest}
      {:error, reason} -> stage_failed(stage, reason)
    end
  end

  defp entry(_db, _program, {:relation, relation, _digest}, files),
    do: {:ok, Map.fetch!(files, relation)}

  defp entry(db, _program, :empty, _files), do: Blob.put(db.blob, "")

  defp entry(db, program, {:union, sources}, files) do
    sources
    |> Enum.reduce_while({:ok, []}, fn source, {:ok, acc} ->
      case entry(db, program, source, files) do
        {:ok, digest} -> {:cont, {:ok, [digest | acc]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, digests} ->
        stages = Enum.count(sources, &match?({:stage, _stage, _digest}, &1))
        united(db.blob, Enum.reverse(digests), stages > 1)

      {:error, _} = error ->
        error
    end
  end

  # One file of the rows of several: each different row once, in order,
  # so that it is one file whatever order its sources came in. Kept by
  # its sources' digests.
  #
  # The rows of the facts and of one stage hold one row for each id
  # already: the facts' were checked (`values_checked`) and the stage
  # held what it built apart from the rows it was given, the facts'
  # among them. Rows of two stages (`check?`) are checked here, since
  # neither stage need have been given the other's: `{:error,
  # :collided}` for two different rows under one id. A file that was
  # kept was checked when it was made.
  defp united(store, digests, check?) do
    key = {__MODULE__, :united, Enum.sort(digests), check?}

    with {:ok, kept} <- Blob.recall(store, key),
         true <- Blob.member?(store, kept) do
      {:ok, kept}
    else
      _ ->
        with {:ok, contents} <- contents(store, digests),
             :ok <- apart(contents, check?),
             {:ok, digest} <- Blob.put(store, lines(contents)) do
          _ = Blob.remember(store, key, digest)
          {:ok, digest}
        end
    end
  end

  defp apart(_contents, false), do: :ok

  defp apart(contents, true),
    do: if(Argus.Values.collided(contents) == nil, do: :ok, else: {:error, :collided})

  defp contents(store, digests) do
    Enum.reduce_while(digests, {:ok, []}, fn digest, {:ok, acc} ->
      case Blob.get(store, digest) do
        {:ok, content} -> {:cont, {:ok, [content | acc]}}
        _missing -> {:halt, {:error, {:missing_entry, digest}}}
      end
    end)
  end

  defp lines(contents) do
    contents
    |> Enum.flat_map(&String.split(&1, "\n", trim: true))
    |> :lists.usort()
    |> Enum.map(&[&1, "\n"])
    |> IO.iodata_to_binary()
  end

  # A stage's output that is about to be read, in the store. The graph
  # may hold the output's digest and the store not its entry: a manifest
  # outlives a store that was removed, or collected past the period it
  # keeps a manifest's roots for, and a stage's digests are then valid
  # without the stage having run. The entry is derived again by reading
  # the stage, whose value is missing too and computed again (solved
  # again, as its solve's outputs are no longer kept), with the same
  # digests.
  #
  # Every read of a stage's output by its digest goes through here: the
  # input a solve links (`entry/4`) and the rows of a constructor a
  # stage wrote (`stage_rows/6`). A read that went past it found the
  # entry gone and failed the solve that asked, and with that solve
  # every analysis of the run.
  #
  # A stage that cannot be solved again answers its own reason, for the
  # reader to say as it says a stage that failed. An entry still gone
  # after the stage answered is an error and never a raise: the solve
  # fails by name, and is not kept.
  defp present(db, program, stage, digest) do
    store = db.blob

    if Blob.member?(store, digest) do
      :ok
    else
      case Runtime.untracked(fn -> Runtime.query(db, :stage, {program, stage}) end) do
        {:ok, _staged} ->
          if Blob.member?(store, digest), do: :ok, else: {:error, {:missing_entry, digest}}

        {:error, _reason} = error ->
          error
      end
    end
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
