defmodule Argus.Graph.FunctionPack do
  @moduledoc "The function extraction graph behind the existing relation and solve interface."

  use Roux.Query,
    code: [exclude: &Argus.Graph.Reads.schema_module?/1],
    around: {Argus.Graph.Reads, :around}

  alias Argus.Graph.{Functions, ModuleTrace, Pack}
  alias Roux.Runtime, as: R

  defquery :module_facts,
    key: module,
    store: :blob,
    revalidate: :execute,
    timeout: &__MODULE__.timeout/0,
    around_demand: {__MODULE__, :packed},
    on_timeout: &__MODULE__.timed_out/2,
    transient: &match?({:ok, %{lost: true}}, &1) do
    with {:ok, pack, held} <- cached(db, module, :extracted) do
      R.hold(held)
      {:ok, pack}
    end
  end

  defquery :module_in_process,
    key: module,
    store: :blob,
    revalidate: :execute,
    timeout: &__MODULE__.timeout/0,
    around_demand: {__MODULE__, :packed},
    on_timeout: &__MODULE__.timed_out/2,
    transient: &match?({:ok, %{lost: true}}, &1) do
    with {:ok, pack, held} <- cached(db, module, :in_process) do
      R.hold(held)
      {:ok, pack}
    end
  end

  @doc false
  @spec timeout() :: timeout()
  def timeout, do: Application.get_env(:argus_beam, :extraction_timeout, 120_000)

  @doc false
  @spec packed(Roux.Database.t(), atom(), term(), (-> result)) :: result when result: var
  def packed(db, _query, module, run) do
    name = R.untracked(fn -> R.query(db, :module_name, module) end)
    Roux.Blob.Trace.Pack.with_group(db.blob, {:argus_extraction, name}, run, lookup: :snapshot)
  end

  defp cached(db, module, kind) do
    # Validate the module input before walking the previous function graph.
    # An edit or revert can then go straight to its content trace.
    token = Roux.Dependencies.snapshot(db)

    with {:ok, beam} <- R.query(db, :module_beam, module) do
      name = R.query(db, :module_name, module)
      producers = R.query(db, :producer_code, :all)

      # A module's facts with the core stage on are another value than
      # with it off, whoever wrote which relation.
      identity =
        if Functions.core_stage?(db),
          do: {beam.hash, name, kind, R.code_version(), producers, :core_stage},
          else: {beam.hash, name, kind, R.code_version(), producers}

      ModuleTrace.fetch(db, module, kind, identity, token, fn -> rebuild(db, module, kind) end)
    else
      :external -> {:error, {:external, module}}
      error -> error
    end
  end

  @doc false
  @spec timed_out(Roux.Database.t(), term()) :: {:ok, Pack.t()}
  def timed_out(db, module) do
    R.query(db, :module_beam, module)
    name = R.query(db, :module_name, module)
    reason = "extraction did not finish within #{timeout()} ms"
    rows = %{extraction_error: [[inspect(name), "pipeline", reason]]}
    encoded = Argus.Pipeline.Writer.encode(rows, MapSet.new([:extraction_error]))
    {pack, held} = Pack.from_segments(db.blob, name, [{:base, encoded}])
    R.hold(held)
    {:ok, %{pack | lost: true}}
  end

  defquery :module_semantic, key: module do
    with {:ok, %{relations: relations}} <- R.query(db, :module_facts, module) do
      {:ok, Map.delete(relations, :line_info)}
    end
  end

  defquery :extraction_pack, key: {module, kind}, store: :none do
    packed(db, :extraction_pack, module, fn ->
      with {:ok, _pack, held} = result <- materialize(db, module, kind) do
        R.hold(held)
        result
      end
    end)
  end

  @doc false
  @spec rebuild(Roux.Database.t(), term(), Pack.kind()) ::
          {:ok, Pack.t(), [Roux.Blob.digest()]} | {:error, term()}
  def rebuild(db, module, kind) do
    with {:ok, _pack, held} = result <- R.query(db, :extraction_pack, {module, kind}) do
      if Enum.all?(held, &Roux.Blob.member?(db.blob, &1)),
        do: result,
        else: repair(db, module, kind)
    end
  end

  @doc false
  @spec repair(Roux.Database.t(), term(), Pack.kind()) ::
          {:ok, Pack.t(), [Roux.Blob.digest()]} | {:error, term()}
  def repair(db, module, kind) do
    # A valid descriptor can outlive its blobs. Rebuild from the row queries,
    # not from the cached descriptor that names the missing files.
    packed(db, :extraction_pack, module, fn -> materialize(db, module, kind) end)
  end

  defp materialize(db, module, kind) do
    with {:ok, segments} <- segments(db, module, kind) do
      name = R.query(db, :module_name, module)
      {pack, held} = Pack.from_segments(db.blob, name, segments)

      :telemetry.execute([:argus, :graph, :pack], %{segments: length(segments)}, %{
        database: Roux.Database.id(db),
        module: name,
        kind: kind
      })

      {:ok, pack, held}
    end
  end

  defp segments(db, module, kind) do
    with {:ok, base} <- R.query(db, :extraction_base_rows, {module, kind}) do
      in_process = Argus.Schema.in_process_only()

      segments =
        case kind do
          :in_process ->
            [{:base, base}]

          :extracted ->
            {:ok, locations} = R.query(db, :extraction_locations, module)
            base = Map.merge(base, locations)

            producers =
              for producer <- R.query(db, :extraction_producers, :all) do
                {:ok, rows} = R.query(db, :extraction_producer, {module, producer})
                {producer, Map.drop(rows, in_process)}
              end

            # What the core program derives stands where the base's rows
            # of the same relations stood.
            core =
              if Functions.core_stage?(db) do
                {:ok, rows} = R.query(db, :extraction_core, module)
                [{:core, rows}]
              else
                []
              end

            [{:base, base} | core ++ producers]
        end

      {:ok, segments}
    end
  end
end
