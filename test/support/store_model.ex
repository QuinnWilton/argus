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

  One exception is modelled as argus documents it, not as it should
  be. Where the store has lost what the manifest names (the store
  removed, or collected past its roots' period), the first run over a
  program of two modules or more reports nothing and says every
  analysis degraded for a missing entry, and the run after it is
  right. The model takes that one run for what it is and holds the
  next to the invariant, so that a second degraded run, or a degraded
  run for another reason, fails. A run that recovered at once would
  pass too.

  A sequence is a list of `t:command/0`. A command that names a module
  takes its index modulo the modules there are, and does nothing when
  there are none: every sublist of a sequence is a sequence, and a
  failure shrinks without preconditions.
  """

  import StreamData

  alias Argus.Test.Metamorphic
  alias Argus.Test.Mutation
  alias Argus.Test.Scenarios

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
    * `{:analyze, analyses, :manifest | :store}`: ask, with the kept
      manifest or as a caller that keeps none, and compare.
    * `:analyze_twice`: ask twice; the answers are alike, and right.
    * `:analyze_parallel`: two sessions at once over the one store,
      the whole program and the program without its first module.
    * `{:kill, milliseconds}`: a session killed that long into its
      run.
    * `:collect`: a collection with no grace for what no root names;
      `:collect_during`: a collection with the store's own periods
      beside a run; `:collect_all`: a collection after every period
      has run out, the roots' too, which removes what the manifest
      still names. The run after that one may degrade, saying the
      store lost an entry, and the run after it must be right
      (`Argus.FlowLog.describe_error/1`, `:missing_entry`).
    * `:drop_manifest`, and `:drop_store`, after which the manifest
      names entries that are gone, as after `:collect_all`.
    * `{:rules, variant}`: the rule module of an analysis compiled
      again under one name, as written (`:written`) or with its nth
      mutant's change, and solved in the system's store.
  """
  @type command :: tuple() | atom()

  @doc "A sequence of commands: a program asked about, what is done to it, and a last asking."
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

    command =
      frequency([
        {5, tuple({constant(:add), knobs, boolean()})},
        {3, tuple({constant(:edit), index, knobs, boolean()})},
        {3, tuple({constant(:flip), index})},
        {2, tuple({constant(:remove), index})},
        {1, tuple({constant(:touch), index})},
        {5, tuple({constant(:analyze), analyses, member_of([:manifest, :store])})},
        {1, constant(:analyze_twice)},
        {1, constant(:analyze_parallel)},
        {2, tuple({constant(:kill), integer(0..400)})},
        {2, constant(:collect)},
        {1, constant(:collect_all)},
        {1, constant(:collect_during)},
        {1, constant(:drop_manifest)},
        {1, constant(:drop_store)},
        {2, tuple({constant(:rules), one_of([constant(:written), integer(0..2_000)])})}
      ])

    # Every sequence starts with a program that has been asked about,
    # so that something is kept for its commands to go stale, and ends
    # by asking, or it compares nothing.
    start =
      fixed_list([
        tuple({constant(:add), knobs, boolean()}),
        tuple({constant(:add), knobs, boolean()}),
        tuple({constant(:analyze), constant(all), member_of([:manifest, :store])})
      ])

    map({start, list_of(command, min_length: 1, max_length: 10)}, fn {start, commands} ->
      start ++ commands ++ [{:analyze, all, :manifest}]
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
      checks: 0,
      # Whether a collection since the last run removed what the
      # manifest names.
      lost?: false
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

  # After a collection that took what the manifest names, a command
  # that asks in a way of its own first asks plainly: the one run that
  # may degrade is checked as that, and the command sees a system that
  # has recovered.
  defp apply_command(command, %{lost?: true} = state)
       when command in [:analyze_twice, :analyze_parallel, :collect_during] or
              elem(command, 0) in [:kill, :rules] do
    all = Scenarios.analyses()

    with {:ok, state} <- check(state, all, system(state, all, :manifest)) do
      apply_command(command, %{state | lost?: false})
    end
  end

  defp apply_command({:add, knobs, planted?}, state) do
    module = %{index: state.next, knobs: knobs, planted?: planted?}
    write(module, state)
    {:ok, %{state | modules: state.modules ++ [module], next: state.next + 1}}
  end

  defp apply_command({:analyze, analyses, how}, state),
    do: check(state, analyses, system(state, analyses, how))

  defp apply_command(:drop_manifest, state) do
    File.rm_rf!(state.manifest)
    {:ok, state}
  end

  # The store goes and the manifest stays: the graph remembers entries
  # that are gone.
  defp apply_command(:drop_store, state) do
    File.rm_rf!(state.store)
    {:ok, %{state | lost?: true}}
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

    {:ok, %{state | lost?: true}}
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
      do: check(state, all, second),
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

    with {:ok, state} <- check(state, all, whole) do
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

    check(state, all, Task.await(run, :infinity))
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

  defp check(%{modules: []} = state, _analyses, _got), do: {:ok, state}

  defp check(state, analyses, got) do
    expected = fresh(paths(state), state, &run_argus(&1, analyses, store: &2))

    cond do
      got == expected ->
        {:ok, %{state | checks: state.checks + 1, lost?: false}}

      # The one run that may degrade: the first after a collection
      # took what the manifest names, and only by saying so. The next
      # must be right.
      state.lost? and lost_entry?(got) ->
        check(%{state | lost?: false}, analyses, system(state, analyses, :manifest))

      true ->
        {:error, {:differs_from_scratch, diff(got, expected)}}
    end
  end

  defp lost_entry?({:failed, {:ok, %Argus.Findings{degraded: [_ | _] = degraded}}}) do
    Enum.all?(degraded, fn %{reason: reason} ->
      inspect(reason) =~ "Roux.Blob.MissingError" or inspect(reason) =~ "missing_entry"
    end)
  end

  defp lost_entry?(_got), do: false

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
