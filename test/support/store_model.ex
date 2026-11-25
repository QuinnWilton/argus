defmodule Argus.Test.StoreModel do
  @moduledoc """
  A model of what argus keeps between runs: one blob store and one
  manifest, driven as a frontend drives them (`Argus.run_analyses/2`,
  `Argus.analyze/3`) over a directory of beams that the commands add
  to, rewrite in place and delete from.

  The model is the beam files as they now stand. Its answer to "what
  are the findings" is argus over copies of those files, in a store of
  its own with no manifest: it shares the analyses' code with the
  system and none of the state under test. The copies are at paths of
  their own because a digest the VM keeps by a file's path is state
  under test too, and a model that read the same paths would be stale
  with it.

  So the one invariant is that whatever was done before, the system
  answers as argus from scratch does: nothing kept is served for
  inputs that have changed (a module rewritten, a rule module compiled
  again with other rules), and nothing needed is lost (a store
  collected, a session killed in the middle of a solve).

  There is no exception to it. A store that has lost what the manifest
  names (the store removed, or collected past its roots' period) is
  answered from scratch in the run that finds it so: a run that
  degrades differs from the model, as any other does.

  A second invariant is about work, where the first is about answers
  (`:bystander`): a module added beside the program, or taken away,
  runs again nothing past a solve that answers the rows it answered.
  Each solve's value holds what its rows say and nothing of the rest
  of the program, so the graph cuts off there.

  ## What a sequence is made of

  Something kept goes stale only where it was kept, and is seen only
  by an asking that reads it before something else puts it right. A
  digest kept by a file's path is kept by an asking without the
  manifest and read by the next such asking; the manifest's own stamps
  by an asking with it; and either is as good as new once the store is
  removed, or the module flipped back. So an asking goes both ways
  unless it says otherwise (`:both`: the manifest's answer and the
  store's alone, each held to the one answer from scratch), and every
  sequence opens the same way: two modules, an asking, one of the
  modules flipped (which moves a finding), an asking. Then come the
  commands drawn freely, and a last asking. A fault that serves a
  rewritten module's old facts, either way, is met by every sequence,
  where commands drawn freely met it in a run out of a few.

  A sequence is a list of `t:command/0`. A command that names a module
  takes its index modulo the modules there are, and does nothing when
  there are none: every sublist of a sequence is a sequence, and a
  failure shrinks without preconditions.
  """

  import StreamData

  alias Argus.Graph.Solve
  alias Argus.Test.Graph
  alias Argus.Test.Metamorphic
  alias Argus.Test.Mutation
  alias Argus.Test.Scenarios
  alias Roux.Runtime

  # The analysis whose rule module the `:rules` command compiles
  # again, as written and with one rule changed.
  @rules_analysis :shutdown

  @typedoc """
  A command.

    * `{:add, knobs, planted?}`: a new module, a scenario with its
      flaw or with its repair.
    * `{:edit, index, knobs, planted?}`: another scenario under a
      module's name, written over its file.
    * `{:flip, index}`: the same scenario, repaired where it was
      planted and the reverse.
    * `{:remove, index}`, and `{:touch, index}`: the same bytes
      written again.
    * `{:analyze, analyses, :manifest | :store | :both}`: ask, with
      the kept manifest, as a caller that keeps none, or the one way
      and then the other, and compare.
    * `:analyze_twice`: ask twice; the answers are alike, and right.
    * `:analyze_parallel`: two sessions at once over the one store,
      the whole program and the program without its first module.
    * `{:kill, milliseconds}`: a session killed that long into its
      run.
    * `:collect`: a collection with no grace for what no root names;
      `:collect_during`: a collection with the store's own periods
      beside a run; `:collect_all`: a collection after every period
      has run out, the roots' too, which removes what the manifest
      still names.
    * `:drop_manifest`, and `:drop_store`, after which the manifest
      names entries that are gone, as after `:collect_all`.
    * `:bystander`: a module that calls nothing and nothing calls,
      added to the program and taken away again, in a session of its
      own over the system's store. Each time, an analysis that
      answers the rows it answered has the solve it had, and its
      findings are not built again.
    * `{:rules, variant}`: the rule module of an analysis compiled
      again under one name, as written (`:written`) or with its nth
      mutant's change, and solved in the system's store.
  """
  @type command :: tuple() | atom()

  @doc """
  A sequence of commands: a program asked about, a module of it
  flipped and the program asked about again, what else is done to it,
  and a last asking.
  """
  @spec commands() :: StreamData.t([command()])
  def commands do
    index = integer(0..20)
    knobs = Scenarios.knobs()
    all = Scenarios.analyses()

    analyses =
      map(
        list_of(member_of(all), min_length: 1, max_length: 3),
        &(&1 |> Enum.uniq() |> Enum.sort())
      )

    how = member_of([:manifest, :store, :both])

    command =
      frequency([
        {5, tuple({constant(:add), knobs, boolean()})},
        {3, tuple({constant(:edit), index, knobs, boolean()})},
        {3, tuple({constant(:flip), index})},
        {2, tuple({constant(:remove), index})},
        {1, tuple({constant(:touch), index})},
        {5, tuple({constant(:analyze), analyses, how})},
        {1, constant(:analyze_twice)},
        {1, constant(:analyze_parallel)},
        {2, tuple({constant(:kill), integer(0..400)})},
        {2, constant(:collect)},
        {1, constant(:collect_all)},
        {1, constant(:collect_during)},
        {1, constant(:drop_manifest)},
        {1, constant(:drop_store)},
        {1, constant(:bystander)},
        {2, tuple({constant(:rules), one_of([constant(:written), integer(0..2_000)])})}
      ])

    # Every sequence starts with a program that has been asked about
    # both ways, so that something is kept each way to go stale; then
    # flips a module of it, so that something does, and asks again
    # before anything else can put it right (the store removed, the
    # module flipped back or deleted); then meets a bystander, while
    # every solve is kept; and ends by asking.
    #
    # A flip, since it always moves a finding: another scenario written
    # over a repaired module may report as little as it did.
    start =
      fixed_list([
        tuple({constant(:add), knobs, boolean()}),
        tuple({constant(:add), knobs, boolean()}),
        constant({:analyze, all, :both}),
        tuple({constant(:flip), index}),
        constant({:analyze, all, :both}),
        constant(:bystander)
      ])

    map({start, list_of(command, min_length: 1, max_length: 8)}, fn {start, commands} ->
      start ++ commands ++ [{:analyze, all, :both}]
    end)
  end

  @typedoc "What a run of a sequence did: its comparisons with the model."
  @type stats :: %{checks: non_neg_integer()}

  @doc """
  Runs `commands` against a system of its own under `root`, a
  directory that is made and removed. `{:error, step, command,
  detail}` at the first command after which the system and the model
  differ.
  """
  @spec run([command()], Path.t()) ::
          {:ok, stats()} | {:error, non_neg_integer(), command(), term()}
  def run(commands, root) do
    File.rm_rf!(root)
    File.mkdir_p!(Path.join(root, "beams"))

    state = %{
      root: root,
      label: "Model#{System.unique_integer([:positive])}",
      store: Path.join(root, "store"),
      manifest: Path.join(root, "manifest"),
      modules: [],
      next: 0,
      checks: 0
    }

    result =
      commands
      |> Enum.with_index()
      |> Enum.reduce_while({:ok, state}, fn {command, step}, {:ok, state} ->
        case apply_command(command, state) do
          {:ok, state} -> {:cont, {:ok, state}}
          {:error, detail} -> {:halt, {:error, step, command, detail}}
        end
      end)

    File.rm_rf!(root)

    case result do
      {:ok, state} -> {:ok, %{checks: state.checks}}
      error -> error
    end
  end

  # ── Commands ───────────────────────────────────────────────────────

  defp apply_command({:add, knobs, planted?}, state) do
    module = %{index: state.next, knobs: knobs, planted?: planted?}
    write(module, state)
    {:ok, %{state | modules: state.modules ++ [module], next: state.next + 1}}
  end

  # One answer from scratch holds both ways of asking.
  defp apply_command({:analyze, analyses, :both}, state) do
    expected = model(state, analyses)

    with {:ok, state} <- check(state, system(state, analyses, :manifest), expected),
         do: check(state, system(state, analyses, :store), expected)
  end

  defp apply_command({:analyze, analyses, how}, state),
    do: check(state, system(state, analyses, how), model(state, analyses))

  defp apply_command(:drop_manifest, state) do
    File.rm_rf!(state.manifest)
    {:ok, state}
  end

  # The store goes and the manifest stays: the graph remembers entries
  # that are gone.
  defp apply_command(:drop_store, state) do
    File.rm_rf!(state.store)
    {:ok, state}
  end

  # No grace and nothing kept for its use: whatever no live root names
  # goes at once.
  defp apply_command(:collect, state) do
    if File.dir?(state.store) do
      store = Roux.Blob.open!(state.store, refresh: 0)
      _stats = Roux.Blob.gc(store, grace: 0, keep: 0)
    end

    {:ok, state}
  end

  # Every period run out, the roots' too: a store's times are in
  # seconds, so the collection waits one out.
  defp apply_command(:collect_all, state) do
    if File.dir?(state.store) do
      Process.sleep(1_100)
      store = Roux.Blob.open!(state.store, refresh: 0)
      _stats = Roux.Blob.gc(store, grace: 0, keep: 0, roots: 0)
    end

    {:ok, state}
  end

  defp apply_command({:rules, variant}, state), do: rules(variant, state)

  defp apply_command(_command, %{modules: []} = state), do: {:ok, state}

  defp apply_command({:edit, index, knobs, planted?}, state) do
    at = rem(index, length(state.modules))
    module = %{Enum.at(state.modules, at) | knobs: knobs, planted?: planted?}
    write(module, state)
    {:ok, %{state | modules: List.replace_at(state.modules, at, module)}}
  end

  defp apply_command({:flip, index}, state) do
    at = rem(index, length(state.modules))
    module = Map.update!(Enum.at(state.modules, at), :planted?, &(not &1))
    write(module, state)
    {:ok, %{state | modules: List.replace_at(state.modules, at, module)}}
  end

  defp apply_command({:remove, index}, state) do
    at = rem(index, length(state.modules))
    state.modules |> Enum.at(at) |> beams(state) |> Enum.each(&File.rm!/1)
    {:ok, %{state | modules: List.delete_at(state.modules, at)}}
  end

  defp apply_command({:touch, index}, state) do
    module = Enum.at(state.modules, rem(index, length(state.modules)))
    for path <- beams(module, state), do: File.write!(path, File.read!(path))
    {:ok, state}
  end

  defp apply_command(:analyze_twice, state) do
    all = Scenarios.analyses()
    first = system(state, all, :manifest)
    second = system(state, all, :manifest)

    if first == second,
      do: check(state, second, model(state, all)),
      else: {:error, {:asked_twice_differs, diff(first, second)}}
  end

  defp apply_command(:analyze_parallel, state) do
    all = Scenarios.analyses()
    [_first | rest] = paths(state)

    whole = Task.async(fn -> system(state, all, :manifest) end)

    part =
      Task.async(fn ->
        run_argus(rest, all, store: state.store, manifest: state.manifest <> ".part")
      end)

    whole = Task.await(whole, :infinity)
    part = Task.await(part, :infinity)
    File.rm_rf!(state.manifest <> ".part")

    with {:ok, state} <- check(state, whole, model(state, all)) do
      expected = fresh(rest, state, &run_argus(&1, all, store: &2))

      if rest == [] or part == expected,
        do: {:ok, state},
        else: {:error, {:parallel_part_differs, diff(part, expected)}}
    end
  end

  # A session killed in the middle: what it left in the store and the
  # manifest is what the next command finds.
  defp apply_command({:kill, milliseconds}, state) do
    {pid, ref} = spawn_monitor(fn -> system(state, Scenarios.analyses(), :manifest) end)

    receive do
      {:DOWN, ^ref, :process, ^pid, _reason} -> :ok
    after
      milliseconds ->
        Process.exit(pid, :kill)

        receive do
          {:DOWN, ^ref, :process, ^pid, _reason} -> :ok
        end
    end

    {:ok, state}
  end

  # A collection with the store's own periods beside a run: it may
  # remove nothing the run needs.
  defp apply_command(:collect_during, state) do
    all = Scenarios.analyses()
    run = Task.async(fn -> system(state, all, :manifest) end)

    if File.dir?(state.store), do: Roux.Blob.gc(Roux.Blob.open!(state.store))

    check(state, Task.await(run, :infinity), model(state, all))
  end

  # ── A bystander ────────────────────────────────────────────────────

  # A module beside the program moves every relation that holds a row
  # for each function, so every solve that reads one runs again. What
  # is held is where that stops: a solve that answers the rows it
  # answered has the value it had, so nothing that reads it runs. A
  # solve's value that held anything of the whole program (a row for
  # each function, an id counted over the modules) would move here.
  defp apply_command(:bystander, state) do
    analyses = Scenarios.analyses()
    beams = paths(state)

    bystander =
      Metamorphic.build(
        [
          {"bystander",
           "defmodule Argus.Test.Fixtures.Kinds.Bystander do\n  @moduledoc false\n  def note, do: :noted\nend\n"}
        ],
        "#{state.label}Bystander#{System.unique_integer([:positive])}",
        Path.join(state.root, "bystander")
      ).beams

    db = Graph.new_db(Map.new(beams, &{&1, &1}), store: Roux.Blob.open!(state.store))
    log = Roux.QueryLog.start(db)

    try do
      alone = answers(db, analyses)
      Roux.QueryLog.reset(log)
      Graph.sync!(db, Map.new(beams ++ bystander, &{&1, &1}))
      beside = answers(db, analyses)
      added = moved(alone, beside, log)
      Roux.QueryLog.reset(log)
      remove(db, beams)
      removed = moved(beside, answers(db, analyses), log)

      case {added, removed} do
        {[], []} -> {:ok, %{state | checks: state.checks + 1}}
        moved -> {:error, {:bystander_moved_solves, moved}}
      end
    after
      Roux.QueryLog.stop(log)
      Roux.Database.shutdown(db)
    end
  end

  # The program as `beams`, and every other beam's input deleted.
  #
  # By `Roux.Input.delete/3` and not as a session's sync removes a file
  # that is gone (`Roux.GC.mark_input_removed/3`, as `Graph.sync!/3`
  # does): in roux 0.3.6 that one advances the revision outside the
  # reverse dependencies, after which every query of the database runs
  # again and none is cut off, whatever argus keeps. What is held here
  # is argus's part, which the tracked removal shows.
  defp remove(db, beams) do
    keys = Argus.Graph.set_program(db, :test, beams)

    for key <- Roux.Input.keys(db, :beam), key not in keys do
      :ok = Roux.Input.delete(db, :beam, key)
    end

    :ok
  end

  # What each analysis's solve is kept as, the rows it answers, as the
  # program as written answers them, and its findings asked for.
  defp answers(db, analyses) do
    for analysis <- analyses, into: %{} do
      key = {:test, analysis}

      with {:ok, value} <- Runtime.query(db, :solve, key),
           {:ok, io} <- Runtime.query(db, :program_io, analysis),
           {:ok, rows} <- Solve.read_outputs(db, value, Map.keys(value)),
           {:ok, rows} <- written(io.values, rows) do
        _findings = Argus.Graph.Findings.findings(db, key)
        {analysis, {:ok, value, rows}}
      else
        {:error, reason} -> {analysis, {:error, reason}}
      end
    end
  end

  defp written(nil, rows), do: {:ok, rows}
  defp written(plan, rows), do: Argus.FlowLog.Values.decode(plan, rows)

  # The analyses that answer the rows they answered, and whose solve
  # has another value or whose findings were built again.
  defp moved(before, later, log) do
    built = Roux.QueryLog.executions(log, :findings)

    for {analysis, {:ok, value, rows}} <- before,
        {:ok, value_later, rows_later} <- [Map.fetch!(later, analysis)],
        rows == rows_later,
        value != value_later or {:test, analysis} in built do
      files = for {file, digest} <- value_later, value[file] != digest, do: file
      {analysis, %{files: files, findings_built: {:test, analysis} in built}}
    end
  end

  # ── A rule module compiled again ───────────────────────────────────

  # The analysis's rule module under one name whatever its rules:
  # compiled as written or with a mutant's change, solved in the
  # system's store, and compared with the same module solved in a
  # store nothing was kept in.
  defp rules(_variant, %{modules: []} = state), do: {:ok, state}

  defp rules(variant, state) do
    root = Mutation.root(@rules_analysis)

    mutant =
      case variant do
        :written ->
          :none

        index ->
          mutants = root |> Mutation.own() |> Enum.flat_map(&Mutation.mutants/1)
          Enum.at(mutants, rem(index, length(mutants)))
      end

    case Mutation.compile(mutant, root, "StoreModel") do
      {:stillborn, _message} ->
        {:ok, state}

      {:ok, copy, made} ->
        solve = fn paths, store ->
          case Mutation.findings(@rules_analysis, copy, paths, store: store, priors: :off) do
            {:ok, findings} -> {:rules, findings |> Enum.map(&placeless/1) |> Enum.sort()}
            {:error, reason} -> {:rules_failed, reason}
          end
        end

        got = solve.(paths(state), state.store)
        expected = fresh(paths(state), state, solve)
        Mutation.purge(made)

        cond do
          got == expected -> {:ok, %{state | checks: state.checks + 1}}
          # A mutant the engine refuses is refused alike by both.
          match?({:rules_failed, _}, got) and match?({:rules_failed, _}, expected) -> {:ok, state}
          true -> {:error, {:rule_module_differs_from_scratch, variant, diff(got, expected)}}
        end
    end
  end

  # ── The system and the model ───────────────────────────────────────

  defp system(state, analyses, :manifest),
    do: run_argus(paths(state), analyses, store: state.store, manifest: state.manifest)

  defp system(state, analyses, :store), do: run_argus(paths(state), analyses, store: state.store)

  # What argus from scratch answers of the program as it stands.
  defp model(state, analyses), do: fresh(paths(state), state, &run_argus(&1, analyses, store: &2))

  defp check(%{modules: []} = state, _got, _expected), do: {:ok, state}

  defp check(state, got, expected) do
    if got == expected,
      do: {:ok, %{state | checks: state.checks + 1}},
      else: {:error, {:differs_from_scratch, diff(got, expected)}}
  end

  # `solve` over copies of `paths` and a store nothing was kept in.
  defp fresh(paths, state, solve) do
    scratch = Path.join(state.root, "fresh-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(scratch, "beams"))

    copies =
      for path <- paths do
        copy = Path.join([scratch, "beams", Path.basename(path)])
        File.cp!(path, copy)
        copy
      end

    result = solve.(copies, Path.join(scratch, "store"))
    File.rm_rf!(scratch)
    result
  end

  defp run_argus([], _analyses, _opts), do: {[], []}

  defp run_argus(paths, analyses, opts) do
    case Argus.run_analyses(paths, [analyses: analyses, priors: :off] ++ opts) do
      {:ok, %Argus.Findings{degraded: [], findings: findings, extraction_errors: errors}} ->
        {findings |> Enum.map(&placeless/1) |> Enum.sort(), errors}

      other ->
        {:failed, other}
    end
  end

  # A generated module has no source file, so a finding names its
  # beam's path: the directory is the system's or the model's, and
  # only the file's name is compared.
  defp placeless(%{} = map) when not is_struct(map),
    do: Map.new(map, fn {key, value} -> {key, placeless(value)} end)

  defp placeless(list) when is_list(list), do: Enum.map(list, &placeless/1)

  defp placeless(tuple) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> placeless() |> List.to_tuple()

  defp placeless(text) when is_binary(text),
    do: if(String.ends_with?(text, ".beam"), do: Path.basename(text), else: text)

  defp placeless(other), do: other

  defp diff({:failed, system}, _model), do: {:system_failed, system}
  defp diff(_system, {:failed, model}), do: {:model_failed, model}
  defp diff({:rules_failed, system}, _model), do: {:system_failed, system}
  defp diff(_system, {:rules_failed, model}), do: {:model_failed, model}

  defp diff(system, model) do
    key = &{&1.analysis, &1.kind, &1.mfa}
    {system, model} = {findings_of(system), findings_of(model)}
    %{only_system: Enum.map(system -- model, key), only_model: Enum.map(model -- system, key)}
  end

  defp findings_of({:rules, findings}), do: findings
  defp findings_of({findings, _errors}), do: findings

  # ── Modules ────────────────────────────────────────────────────────

  defp paths(state), do: state.modules |> Enum.flat_map(&beams(&1, state)) |> Enum.sort()

  defp beams(module, state) do
    [state.root, "beams", state.label, "*.Mod#{module.index}{,.*}.beam"]
    |> Path.join()
    |> Path.wildcard()
  end

  # Compiles the module's scenario and writes its beams over those at
  # its name; a module the scenario no longer nests goes.
  defp write(module, state) do
    module |> beams(state) |> Enum.each(&File.rm!/1)
    name = "Argus.Test.Fixtures.Kinds.Mod#{module.index}"
    variant = if module.planted?, do: :planted, else: :repaired
    source = Scenarios.render(module.knobs, name, variant, "model_#{module.index}")

    Metamorphic.build(
      [{"mod#{module.index}", source}],
      state.label,
      Path.join(state.root, "beams")
    )

    :ok
  end
end
