defmodule Argus.Debug do
  @moduledoc """
  Reproducible, editable analysis bundles for contributor investigations.

  `capture!/4` writes all bytecode and domain facts, the shared stages, a copy
  of the rules, and raw outputs to a new directory. `solve!/2` reruns that copy
  without extracting again. Add `probes: ["traps_elsewhere",
  "enters_loop_of__reaches"]` to output intermediate relations in a private
  wrapper, leaving the production rules untouched. An instance's relation is
  named as the shipped text names it, with two underscores where a rule writes
  a dot (`enters_loop_of.reaches`). A relation its rule module keeps private
  is named there with its module too, and is named here as the rules name it
  (`traps_elsewhere`), or in full where two modules each keep one of the name.

  This opt-in path uses the existing pipeline and shared stages. It deliberately
  retains the instruction-level relations normal graph solves omit. It does not
  read or modify the normal query graph's manifests or cache layout.

  Rows and rule locations are inspection evidence, not a complete derivation
  proof or an explanation of why a tuple is missing. A changed shared-stage
  program needs `solve!(bundle, restage: true)`; a changed BEAM needs a new capture.
  """

  alias Argus.Analysis
  alias Argus.Debug.Program
  alias Argus.FlowLog.Values
  alias Argus.{Lines, Relation, Schema, Tsv}
  alias Argus.Pipeline.Disassemble

  @doc """
  Capture `modules` (BEAM paths, module atoms, or BEAM binaries) for `analysis`.

  The analysis is one of argus's by name, a rule module (`{:rules,
  module}`), or `{:dl, path}`, the file of a program's FlowLog text: a
  bundle holds its programs as text to be edited, and takes one back.
  Text declares no union type, so it reads no relation that holds union
  values; a program of your own is a rule module.

  The destination must not exist. `:extractors` adds custom producers to the
  built-ins; their empty outputs are retained too. `:probes` names intermediate
  relations. `:timeout`, `:workers` and `:concurrency` are forwarded to the
  existing implementations. Each run compiles its program's FlowLog engine
  unless one was built for the same rules before (`Argus.FlowLog.Program`):
  an edited rule costs a build. Captures contain no optional classifier
  priors; `prior_*` inputs are empty and this is recorded in the manifest.

  Returns the absolute bundle path. Failure leaves the newly created bundle
  for inspection, never removes a caller's existing directory, and does not
  publish a successful run.
  """
  @spec capture!(
          [Argus.Pipeline.module_input()],
          Analysis.analysis() | {:dl, Path.t()},
          Path.t(),
          keyword()
        ) :: Path.t()
  def capture!(modules, analysis, destination, opts \\ []) do
    _ = toolchain!()
    entry = entry_module(analysis)
    # A rule module is captured as the program's file it is written as.
    analysis = unwrap!(Analysis.Catalog.written(analysis), "write the rule module")
    {:ok, rules} = analysis_path!(analysis)
    beams = unwrap!(Disassemble.resolve_paths(modules), "resolve BEAM inputs")
    root = Path.expand(destination)
    File.mkdir_p!(Path.dirname(root))

    case File.mkdir(root) do
      :ok -> :ok
      {:error, :eexist} -> raise ArgumentError, "bundle #{root} already exists; choose a new path"
      {:error, reason} -> raise File.Error, reason: reason, action: "create bundle", path: root
    end

    program = Program.copy!(rules, root)

    extractors =
      Enum.uniq(Argus.Graph.Extraction.extractors() ++ Keyword.get(opts, :extractors, []))

    facts = Path.join(root, "facts")

    pipeline_opts =
      Keyword.take(opts, [:concurrency]) ++
        [extractors: extractors, trace_imprecision: true, inline_helpers: true]

    unwrap!(Argus.Pipeline.run(beams, facts, pipeline_opts), "extract facts")

    manifest = %{
      "version" => 1,
      "analysis" => if(is_atom(analysis), do: Atom.to_string(analysis), else: nil),
      "program" => program,
      "priors" => "none; prior_* relations are empty",
      "solver" => "FlowLog " <> Argus.FlowLog.Native.flowlog_revision(),
      "sources" => sources(beams),
      "schema" => Map.new(Schema.all(), &{Atom.to_string(&1.name), definition(&1)}),
      "outputs" => output_definitions(analysis),
      "values" => valued(entry),
      "producers" => producers(extractors)
    }

    write_json!(Path.join(root, "bundle.json"), manifest)
    solve!(root, Keyword.put(opts, :restage, true))
    root
  end

  @doc """
  Rerun the bundle's editable rules. Publish the latest run only on success.

  `:probes` replaces the last run's probe list; omit it to retain that list.
  `:restage` recomputes stage 0, the arguments stage and points-to over the retained extracted facts
  using the bundle's own rules. Old run directories remain available for
  comparison, including after a failed compile or solve.
  """
  @spec solve!(Path.t(), keyword()) :: Path.t()
  def solve!(root, opts \\ []) do
    root = Path.expand(root)
    manifest = manifest!(root)
    _ = toolchain!()
    previous = latest(root)
    probes = Keyword.get(opts, :probes, Map.get(previous, "probes", []))
    relative = new_run!(root)
    run = Path.join(root, relative)
    path = Program.wrapper!(root, manifest["program"], run, probes)
    columns = Program.columns!(path, run)
    facts = Path.join(run, "facts")
    Argus.RawFile.cp_r!(facts_path(root, previous), facts)
    solver_opts = Keyword.take(opts, [:timeout, :workers])

    stage_columns =
      if Keyword.get(opts, :restage, false) do
        stage0 = Path.join(run, "rules/stage0.dl")

        unwrap!(
          Argus.FactsDir.derive_stage0(facts, [rules_path: stage0] ++ solver_opts),
          "derive stage 0"
        )

        arguments = Path.join(run, "rules/arguments.dl")

        unwrap!(
          Argus.FactsDir.derive_arguments(facts, [rules_path: arguments] ++ solver_opts),
          "derive the arguments stage"
        )

        stages =
          Map.merge(
            Program.columns!(stage0, run, "stage0.relations.json"),
            Program.columns!(arguments, run, "arguments.relations.json")
          )

        stages =
          if Argus.FactsDir.reads_points_to?({:dl, path}, solver_opts) do
            restage_points_to!(run, facts, solver_opts)
            points_to = Path.join(run, "rules/points_to.dl")
            Map.merge(stages, Program.columns!(points_to, run, "points_to.relations.json"))
          else
            stages
          end

        if Argus.FactsDir.reads_values?({:dl, path}, solver_opts) do
          values = Path.join(run, "rules/values.dl")

          unwrap!(
            Argus.FactsDir.derive_values(
              facts,
              [
                rules_path: values,
                unknown_rules_path: Path.join(run, "rules/values_unknown.dl")
              ] ++ solver_opts
            ),
            "derive values"
          )

          Map.merge(stages, Program.columns!(values, run, "values.relations.json"))
        else
          stages
        end
      else
        Map.get(previous, "stage_columns", %{})
      end

    # The run's program is a wrapper with no sidecar, so the bundle's
    # program answers for its values here: the facts' given values
    # counted before the solve, and a list past its bound refused after
    # it.
    plan = plan(root, manifest)
    if plan, do: unwrap!(Values.check_dir(plan, facts), "solve rules")

    outputs =
      unwrap!(Argus.FlowLog.run(facts, path, [output_dir: run] ++ solver_opts), "solve rules")

    if plan, do: unwrap!(Values.refused(plan, outputs), "solve rules")

    snapshot = %{
      "directory" => relative,
      "probes" => probes,
      "columns" => Map.merge(stage_columns, columns),
      "stage_columns" => stage_columns,
      "outputs" => Enum.sort(Map.keys(outputs))
    }

    write_json!(Path.join(run, "run.json"), snapshot)
    write_json!(Path.join(root, "latest.json"), snapshot)

    run
  end

  defp restage_points_to!(root, facts, opts) do
    # Reuse the existing selective fallback with explicit paths instead of mutating
    # the application's dl_root (which would affect concurrent graph sessions).
    unwrap!(
      Argus.FactsDir.derive_points_to(
        facts,
        [
          rules_path: Path.join(root, "rules/points_to.dl"),
          selective_rules_path: Path.join(root, "rules/points_to_selective.dl"),
          field_insensitive_rules_path: Path.join(root, "rules/points_to_field_insensitive.dl")
        ] ++ opts
      ),
      "derive points-to"
    )
  end

  @doc "The manifest of a captured bundle; missing or unsupported bundles raise."
  @spec manifest!(Path.t()) :: map()
  def manifest!(root) do
    manifest = root |> Path.join("bundle.json") |> File.read!() |> JSON.decode!()
    unless manifest["version"] == 1, do: raise(ArgumentError, "unsupported debug bundle version")
    manifest
  end

  @doc "Names of captured fact relations and the latest run's output relations."
  @spec relations!(Path.t(), keyword()) :: [String.t()]
  def relations!(root, opts \\ []) do
    manifest!(root)
    latest = snapshot!(root, opts)

    facts =
      root
      |> facts_path(latest)
      |> Path.join("*.facts")
      |> Path.wildcard()
      |> Enum.map(&Path.basename(&1, ".facts"))

    Enum.sort(Enum.uniq(facts ++ Map.get(latest, "outputs", [])))
  end

  @doc "Column definitions, schema/report prose, producers and matching rule locations."
  @spec describe!(Path.t(), String.t(), keyword()) :: map()
  def describe!(root, name, opts \\ []) do
    manifest = manifest!(root)
    latest = snapshot!(root, opts)
    describe(root, named(latest, name), manifest, latest, Keyword.get(opts, :run))
  end

  # A relation a rule module keeps private, as a contributor names it:
  # the run's programs name it with its module (`Program.named!/2`).
  defp named(latest, name),
    do: Program.named!(Map.keys(latest["columns"] || %{}), name)

  defp describe(root, name, manifest, latest, run) do
    definition = manifest["schema"][name] || manifest["outputs"][name] || %{}
    captured = Map.get(definition, "fields")
    compiled = Map.get(latest["columns"] || %{}, name)

    # Keep the captured semantic types and prose when the column contract still
    # matches. A declaration edited in the bundle must show its actual columns.
    columns =
      if captured && compiled &&
           Enum.map(captured, & &1["name"]) != Enum.map(compiled, & &1["name"]),
         do: compiled,
         else: captured || compiled

    if columns == nil do
      raise ArgumentError,
            "unknown relation #{name}; solve with --probe #{name} to expose an intermediate relation"
    end

    columns = typed(columns, Map.get(manifest["values"] || %{}, name))

    %{
      name: name,
      fields: columns,
      doc: Map.get(definition, "doc"),
      producers: Map.get(manifest["producers"], name, []),
      sources: rule_sources(root, manifest, latest, name, run)
    }
  end

  @doc """
  Inspect rows with `:where` named-column equality filters, `:limit` (default 20),
  and `:offset` (default 0, after filtering). Pagination streams the file; it
  does not load the whole relation. `:run` selects a retained run directory;
  omit it to inspect the latest successful solve.

  `:from` is `:auto` (prefer the latest output), `:facts`, or `:outputs`.
  Returns fields, bounded rows and whether another matching row exists.
  Missing relation files raise; a zero-byte relation is an empty result.

  A row is the file's, but for a column that holds a union value: the
  file holds its id, and the row the value it stands for, spelled as
  its constructor's term (`param(0)`, `self()`, `Argus.Values.spell/1`),
  which is also what a `:where` filter on the column compares with. The
  value is read from the given relations among the run's facts and from
  the constructors' rows the run's own solve wrote; an id neither holds
  is shown as it is.
  """
  @spec rows!(Path.t(), String.t(), keyword()) ::
          %{fields: [String.t()], rows: [[String.t()]], more?: boolean(), path: Path.t()}
  def rows!(root, name, opts \\ []) do
    latest = snapshot!(root, opts)
    name = named(latest, name)
    description = describe(root, name, manifest!(root), latest, Keyword.get(opts, :run))
    fields = Enum.map(description.fields, & &1["name"])
    limit = Keyword.get(opts, :limit, 20)
    unless is_integer(limit) and limit > 0, do: raise(ArgumentError, "limit must be positive")
    offset = Keyword.get(opts, :offset, 0)

    unless is_integer(offset) and offset >= 0,
      do: raise(ArgumentError, "offset must be non-negative")

    output = Path.join([root, Map.get(latest, "directory", "runs/missing"), "#{name}.csv"])
    fact = Path.join(facts_path(root, latest), "#{name}.facts")

    path =
      case Keyword.get(opts, :from, :auto) do
        :auto -> if(name in Map.get(latest, "outputs", []), do: output, else: fact)
        :facts -> fact
        :outputs -> output
        other -> raise ArgumentError, "unknown row source #{inspect(other)}"
      end

    unless File.regular?(path) do
      raise ArgumentError,
            "missing relation file #{path}; solve with --probe #{name} for intermediate rows"
    end

    spell = spelling(root, latest, Enum.map(description.fields, & &1["value"]))

    rows =
      path
      |> File.stream!()
      |> Stream.flat_map(&Tsv.decode/1)
      |> Stream.map(fn row -> if fields == [] and row == [""], do: [], else: spell.(row) end)
      |> Relation.stream(fields, where: Keyword.get(opts, :where, []))
      |> Stream.drop(offset)
      |> Enum.take(limit + 1)

    %{fields: fields, rows: Enum.take(rows, limit), more?: length(rows) > limit, path: path}
  end

  @doc """
  Metadata for a successful solve. `:run` accepts `runs/<name>` from `runs!/1`.
  Older bundles retain metadata only for their latest run; selecting an older
  run without metadata raises instead of interpreting it with newer columns.
  """
  @spec snapshot!(Path.t(), keyword()) :: map()
  def snapshot!(root, opts \\ []) do
    case Keyword.get(opts, :run) do
      nil ->
        latest(root)

      directory ->
        unless is_binary(directory) and Path.dirname(directory) == "runs" and
                 Path.basename(directory) not in [".", ".."],
               do: raise(ArgumentError, "expected a run directory of the form runs/<name>")

        path = Path.join([root, directory, "run.json"])

        case File.read(path) do
          {:ok, json} ->
            snapshot = JSON.decode!(json)
            Map.put(snapshot, "directory", directory)

          {:error, :enoent} ->
            snapshot = latest(root)

            if snapshot["directory"] == directory,
              do: snapshot,
              else: raise(ArgumentError, "#{directory} has no successful run metadata")

          {:error, reason} ->
            raise File.Error, reason: reason, action: "read run", path: path
        end
    end
  end

  @doc "Retained run directories, including incomplete and older unindexed runs."
  @spec runs!(Path.t()) ::
          [%{directory: Path.t(), latest?: boolean(), indexed?: boolean()}]
  def runs!(root) do
    current = latest(root)["directory"]

    root
    |> Path.join("runs/*")
    |> Path.wildcard()
    |> Enum.filter(&File.dir?/1)
    |> Enum.sort_by(&File.stat!(&1).mtime, :desc)
    |> Enum.map(fn path ->
      directory = Path.relative_to(path, root)

      %{
        directory: directory,
        latest?: directory == current,
        indexed?: File.regular?(Path.join(path, "run.json")) or directory == current
      }
    end)
  end

  defp rule_sources(root, manifest, snapshot, name, run) do
    if run do
      directory = snapshot["directory"]
      base = Path.join(root, directory)

      for source <- Program.sources(base, manifest["program"], name),
          do: %{source | path: Path.join(directory, source.path)}
    else
      Program.sources(root, manifest["program"], name)
    end
  end

  @doc "Resolve an instruction or function ID using the bundle's retained line facts."
  @spec locate!(Path.t(), String.t()) :: map()
  def locate!(root, id) do
    parsed =
      case Argus.InstrId.parse(id) do
        {:ok, instr} -> {:ok, Map.from_struct(instr)}
        :error -> Argus.InstrId.parse_func(id)
      end

    case parsed do
      {:ok, %{module: module} = parts} ->
        source = manifest!(root)["sources"][module]
        line = root |> Path.join("facts") |> Lines.from_facts_dir() |> Lines.resolve(id)
        Map.merge(parts, %{id: id, file: source, line: line})

      :error ->
        raise ArgumentError, "#{inspect(id)} is not a function or instruction ID"
    end
  end

  defp latest(root) do
    case File.read(Path.join(root, "latest.json")) do
      {:ok, json} -> JSON.decode!(json)
      {:error, :enoent} -> %{}
      {:error, reason} -> raise File.Error, reason: reason, action: "read latest run", path: root
    end
  end

  defp new_run!(root) do
    File.mkdir_p!(Path.join(root, "runs"))
    relative = "runs/#{:os.getpid()}-#{System.unique_integer([:positive, :monotonic])}"

    case File.mkdir(Path.join(root, relative)) do
      :ok -> relative
      {:error, :eexist} -> new_run!(root)
      {:error, reason} -> raise File.Error, reason: reason, action: "create run", path: root
    end
  end

  defp definition(relation) do
    %{
      "doc" => relation.doc,
      "fields" =>
        Enum.map(relation.fields, fn
          {name, {:value, type}, doc} ->
            type = Atom.to_string(type)
            %{"name" => Atom.to_string(name), "type" => type, "value" => type, "doc" => doc}

          # A function's column holds a value's id too, shown as the function's ID.
          {name, :func_id, doc} ->
            %{
              "name" => Atom.to_string(name),
              "type" => "func_id",
              "value" => "func_id",
              "doc" => doc
            }

          # A closed type's column holds the word itself.
          {name, {:one_of, type}, doc} ->
            %{"name" => Atom.to_string(name), "type" => Atom.to_string(type), "doc" => doc}

          {name, type, doc} ->
            %{"name" => Atom.to_string(name), "type" => Atom.to_string(type), "doc" => doc}
        end)
    }
  end

  # ── Union values ────────────────────────────────────────────────────

  # The rule module a captured analysis's program is linked from: a
  # built-in's entry, or a caller's own. A program given as a file is
  # text, and holds no value.
  defp entry_module({:rules, module}), do: module
  defp entry_module({:dl, _path}), do: nil

  defp entry_module(analysis) when is_atom(analysis) do
    case Analysis.Catalog.fetch(analysis) do
      {:ok, mod} -> mod.rules()
      :error -> nil
    end
  end

  # Every relation of the program that holds a value, with the type of
  # each column that does: an intermediate relation a probe exposes is
  # read back by it as an output is.
  defp valued(nil), do: %{}
  defp valued(entry), do: Argus.FlowLog.Hosted.valued(entry)

  # A relation's columns with the type of each that holds a value: as
  # the bundle recorded the program's relations, or as the fields say
  # themselves (a fact relation's, from the schema).
  defp typed(columns, nil), do: columns

  defp typed(columns, kinds) when length(columns) == length(kinds) do
    Enum.map(Enum.zip(columns, kinds), fn
      {column, nil} -> column
      {column, type} -> column |> Map.put("type", type) |> Map.put("value", type)
    end)
  end

  # A relation edited in the bundle to other columns is shown as it is.
  defp typed(columns, _other_columns), do: columns

  # The plan of the bundle's program: what reads its values back.
  defp plan(root, manifest) do
    case Values.read(Path.join(root, manifest["program"])) do
      {:ok, plan} -> plan
      _none_or_unreadable -> nil
    end
  end

  # A function from a row of a relation to the row shown: each column
  # that holds a value (`kinds`) spelled, the others as they are.
  defp spelling(root, latest, kinds) do
    if Enum.any?(kinds) do
      tables = tables(root, latest)

      fn row when length(row) == length(kinds) ->
        Enum.map(Enum.zip(row, kinds), fn
          {cell, nil} -> cell
          {id, type} -> spelled(id, type, tables)
        end)
      end
    else
      & &1
    end
  end

  defp spelled(id, type, tables) do
    case Argus.Values.value(id, String.to_existing_atom(type), tables) do
      # A function is shown as its ID.
      text when is_binary(text) -> text
      value -> Argus.Values.spell(value)
    end
  rescue
    # An id no row here stands for, or a type this argus does not declare.
    ArgumentError -> id
  end

  # Each declared type's values by id, for a run: the given relations
  # among its facts, and the rows of each constructor the run's solve
  # wrote, which hold the values it built. Kept for the process, by
  # the run: an explorer pages through one run's rows.
  defp tables(root, latest) do
    key = {__MODULE__, :tables, root, Map.get(latest, "directory")}

    with nil <- Process.get(key) do
      declared = Argus.Values.declared()
      facts = facts_path(root, latest)
      run = Path.join(root, Map.get(latest, "directory", "runs/missing"))
      written = written(plan(root, manifest!(root)))

      raw =
        for %{name: given} <- Argus.Values.given(declared.types), into: %{} do
          files =
            [Path.join(facts, "#{given}.facts")] ++
              for(relation <- Map.get(written, given, []), do: Path.join(run, relation <> ".csv"))

          {given, files |> Enum.flat_map(&read_rows/1) |> Enum.uniq()}
        end

      tables = Argus.Values.tables(raw, declared)
      Process.put(key, tables)
      tables
    end
  end

  # The relation of each constructor a plan's program wrote, by the
  # name of the constructor's given relation.
  defp written(nil), do: %{}

  defp written(%{types: types}) do
    for {type, %{constructors: constructors}} <- types,
        %{name: constructor, relation: relation} when relation != nil <- constructors,
        into: %{} do
      {Argus.Values.given_name(String.to_atom(type), String.to_atom(constructor)), [relation]}
    end
  end

  defp read_rows(path) do
    case File.read(path) do
      {:ok, content} -> Tsv.decode(content)
      {:error, _} -> []
    end
  end

  defp facts_path(root, %{"directory" => directory}), do: Path.join([root, directory, "facts"])
  defp facts_path(root, _no_run), do: Path.join(root, "facts")

  defp output_definitions(name) when is_atom(name) do
    {:ok, outputs} = Analysis.output_relations(name)
    Map.new(outputs, &{Atom.to_string(&1.name), definition(&1)})
  end

  defp output_definitions({:dl, _}), do: %{}

  defp sources(beams) do
    Map.new(beams, fn beam ->
      {:ok, data} = Disassemble.disassemble_path(beam)

      path =
        case BeamSpy.BeamFile.read_compile_info(beam) do
          {:ok, info} -> info |> Keyword.get(:source) |> source_string()
          _ -> nil
        end

      {inspect(data.module), path}
    end)
  end

  defp source_string(nil), do: nil
  defp source_string(path), do: to_string(path)

  defp producers(extractors) do
    extracted = for extractor <- extractors, name <- extractor.relations(), do: {name, extractor}
    named = MapSet.new(extracted, &elem(&1, 0))

    base_names =
      Enum.map(Schema.layer_1(), & &1.name) ++
        [:def_use, :conditional_call, :site_block, :block_flow, :extraction_error, :imprecision]

    base = for name <- base_names, not MapSet.member?(named, name), do: {name, Argus.Pipeline}

    (base ++ extracted)
    |> Enum.group_by(fn {name, _} -> Atom.to_string(name) end, fn {_, module} ->
      %{
        "module" => inspect(module),
        "file" => source_string(module.module_info(:compile)[:source])
      }
    end)
  end

  defp toolchain! do
    case Argus.FlowLog.toolchain() do
      {:ok, toolchain} -> toolchain
      {:error, reason} -> raise ArgumentError, Argus.FlowLog.describe_error(reason)
    end
  end

  defp analysis_path!(analysis) do
    case Analysis.Catalog.rules_path(analysis) do
      {:ok, path} -> {:ok, path}
      {:error, reason} -> raise ArgumentError, "cannot select analysis: #{inspect(reason)}"
    end
  end

  defp unwrap!({:ok, value}, _action), do: value
  defp unwrap!(:ok, _action), do: :ok

  defp unwrap!({unsolved, reason}, action) when unsolved in [:error, :refused],
    do: raise(ArgumentError, "could not #{action}: #{inspect(reason, limit: :infinity)}")

  defp write_json!(path, value) do
    scratch = "#{path}.#{:os.getpid()}.#{System.unique_integer([:positive])}"
    File.write!(scratch, JSON.encode!(value))
    File.rename!(scratch, path)
  end
end
