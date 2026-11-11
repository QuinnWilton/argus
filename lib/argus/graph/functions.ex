defmodule Argus.Graph.Functions do
  @moduledoc """
  Function and producer queries for incremental extraction.

  Function-local producers read one canonical body and its shared base.
  Producers with module-wide dependencies currently read an assembled base;
  its expensive CFG and reaching-definition work still comes from function queries.
  Content-addressed traces preserve reuse without a session manifest.
  """

  use Roux.Query,
    code: [exclude: &Argus.Graph.Reads.schema_module?/1],
    around: {Argus.Graph.Reads, :around}

  alias Argus.Graph.{ExtractionCache, Frontend, Prepared}
  alias Argus.Pipeline
  alias Argus.Pipeline.Disassemble
  alias Argus.Transcript.Function
  alias Roux.Blob
  alias Roux.Runtime, as: R

  @local [
    Argus.Extractors.ApiCalls,
    Argus.Extractors.CallArgs,
    Argus.Extractors.CallbackTag,
    Argus.Extractors.Dependence,
    Argus.Extractors.Endpoint,
    Argus.Extractors.Handles,
    Argus.Extractors.LiveView,
    Argus.Extractors.OTP,
    Argus.Extractors.TermFlow,
    Argus.Extractors.ProcessRegistry,
    Argus.Extractors.Purity,
    Argus.Extractors.Quoted,
    Argus.Extractors.Reply,
    Argus.Extractors.Router,
    Argus.Extractors.ShutdownReason,
    Argus.Extractors.Sockets,
    Argus.Extractors.Tls
  ]

  # The producers that read chunks of the beam the disassembly does not
  # carry: its debug info, compile info or docs.
  @chunk_readers [
    Argus.Extractors.Docs,
    Argus.Extractors.Generated,
    Argus.Extractors.Specs,
    Argus.Extractors.Tooling
  ]

  @doc """
  Whether the core program writes the relations it publishes
  (`Argus.Core`): the `core_stage` input, false when unset. Read inside
  a query, so what depends on it is found again when it moves.
  """
  @spec core_stage?(Roux.Database.t()) :: boolean()
  def core_stage?(db), do: R.input(db, :core_stage, :all, default: false) == true

  @doc "The producers whose facts depend only on one function's prepared body."
  @spec local_producers() :: [module()]
  def local_producers, do: @local

  defquery :extraction_disassembly, key: module, store: :none do
    case R.query(db, :module_beam, module) do
      {:ok, beam} ->
        with {:ok, data} <- Disassemble.disassemble_path(Frontend.read(beam)) do
          {:ok, Map.delete(data, :beam)}
        end

      :external ->
        {:error, {:external, module}}
    end
  end

  defquery :extraction_functions, key: module, store: :none do
    with {:ok, data} <- R.query(db, :extraction_disassembly, module) do
      {:ok, for({:function, name, arity, _, _} <- data.functions, do: {name, arity})}
    end
  end

  defquery :extraction_index, key: module, store: :none do
    with {:ok, data} <- R.query(db, :extraction_disassembly, module) do
      {:ok,
       %{
         module: data.module,
         functions: Map.new(data.functions, &{function_key(&1), &1}),
         entries: Function.entries(data),
         exports: MapSet.new(data.exports, &export_key/1),
         line_table: data.line_table
       }}
    end
  end

  defquery :extraction_function, key: {module, key}, store: :none do
    with {:ok, data} <- R.query(db, :extraction_index, module) do
      case Map.get(data.functions, key) do
        nil ->
          {:ok, nil}

        function ->
          function = Function.canonical(data.module, function, data.line_table, data.entries)
          exported? = MapSet.member?(data.exports, key)

          # The markers read as their own ranks: where the function stands
          # in its file is not part of what its extraction is keyed by.
          {:ok,
           %{
             module: data.module,
             functions: [Function.to_disassembled(function)],
             exports:
               if(exported?, do: [{function.name, function.arity, function.entry}], else: []),
             attributes: [],
             imports: [],
             line_table: Function.ranks(function)
           }}
      end
    end
  end

  defquery :extraction_code, key: producer, store: :none do
    db |> R.query(:producer_code, :all) |> Map.fetch!(producer)
  end

  defquery :extraction_producers, key: :all, store: :none do
    db
    |> R.query(:producer_code, :all)
    |> Map.keys()
    |> Enum.reject(&(&1 == :base))
    |> Enum.sort()
  end

  defquery :extraction_base, key: key, store: :none do
    with {:ok, data} when data != nil <- R.query(db, :extraction_function, key) do
      code = R.query(db, :extraction_code, :base)

      {result, captured} =
        Prepared.capture(fn on_prepared ->
          ExtractionCache.fetch(db, elem(key, 0), :base, {code, data}, fn ->
            # The relations no program of argus's reads are not written
            # here: `extraction_base_rows` writes them for one that does.
            Pipeline.extract_data(data,
              producers: [:base],
              keep_base: true,
              trace_imprecision: true,
              in_process: false,
              core: false,
              on_prepared: on_prepared
            )
          end)
        end)

      with {:ok, base} <- result do
        # Every producer shares this identity without serializing the kept base again.
        base = Map.put(base, :fingerprint, base_fingerprint(base, data))
        Prepared.remember(db, elem(key, 0), elem(key, 1), base, captured)
        {:ok, base}
      end
    end
  end

  defquery :extraction_base_rows, key: {module, kind}, store: :none do
    in_process = Argus.Schema.in_process_only()
    # With the core stage on, its relations are its to write
    # (`extraction_core`).
    core = if core_stage?(db), do: Argus.Core.published(), else: []

    with {:ok, keys} <- R.query(db, :extraction_functions, module) do
      parts =
        for key <- keys do
          case kind do
            :extracted ->
              {:ok, base} = R.query(db, :extraction_base, {module, key})
              base.facts.base |> Map.delete(:line_info) |> Map.drop(in_process) |> Map.drop(core)

            # Written from the function's instructions when a program of
            # the caller's own reads one, and kept with its pack.
            :in_process ->
              {:ok, data} = R.query(db, :extraction_function, {module, key})
              if data, do: Map.take(Pipeline.in_process_rows(data), in_process), else: %{}
          end
        end

      {:ok, merge_rows(parts)}
    end
  end

  # One function's primitive facts, the relations the core program
  # reads, as the lines an engine reads. A function's rows name nothing
  # outside it, so an edit to one function writes one function's again.
  defquery :extraction_primitive, key: key, store: :none do
    with {:ok, data} when data != nil <- R.query(db, :extraction_function, key) do
      [function] = data.functions

      {:ok,
       data.module
       |> Function.from_disassembled(function)
       |> Argus.Edb.rows(only: Argus.Core.inputs())
       |> Argus.Edb.encode()}
    else
      {:ok, nil} -> {:ok, %{}}
      error -> error
    end
  end

  # What the core program derives of a module (`Argus.Rules.Core`),
  # solved over the module's primitive facts and kept as a producer's
  # rows are, by the program and those facts. A
  # module the program was not solved for (`Argus.Core`, "Budget") keeps
  # the emitter's rows of the same relations, and says so in a row of
  # `extraction_error`.
  defquery :extraction_core, key: module, store: :none do
    with {:ok, keys} <- R.query(db, :extraction_functions, module) do
      inputs =
        keys
        |> Enum.map(fn key ->
          {:ok, rows} = R.query(db, :extraction_primitive, {module, key})
          rows
        end)
        |> Enum.reduce(%{}, fn rows, acc ->
          Map.merge(acc, rows, fn _relation, earlier, later -> [earlier | later] end)
        end)
        |> Map.new(fn {relation, rows} -> {relation, IO.iodata_to_binary(rows)} end)

      # The engine's code is no part of this query's (`Argus.Core`
      # reaches it by name): its version is, as a solve's is.
      engine = Map.get(R.input(db, :solver, :all, default: %{}), :version)
      identity = {Argus.Core.digest(), engine, Blob.term_digest(inputs)}

      {:ok, solved} =
        ExtractionCache.fetch(db, module, :core, identity, fn ->
          # In an engine shared with the modules other workers ask for
          # meanwhile: a module's rows are the same whatever it is
          # solved beside.
          name = inspect(R.untracked(fn -> R.query(db, :module_name, module) end))

          case Argus.Core.solve_shared({name, inputs}) do
            {:ok, rows} ->
              rows = for {relation, bytes} <- rows, bytes != "", into: %{}, do: {relation, bytes}
              {:ok, %{rows: merge_rows([rows]), reads: %{}, installed: []}}

            {:error, {:limitsize, _relation, _rows, _limit} = reason} ->
              {:ok, %{refused: reason, reads: %{}, installed: []}}

            {:error, reason} ->
              raise "the core program could not be solved for #{name}: " <>
                      Argus.Core.describe(reason)
          end
        end)

      case solved do
        %{rows: rows} ->
          {:ok, rows}

        %{refused: reason} ->
          published = Argus.Core.published()

          emitted =
            for key <- keys do
              {:ok, base} = R.query(db, :extraction_base, {module, key})
              Map.take(base.facts.base, published)
            end

          refusal = Argus.Core.refusal_rows(R.query(db, :module_name, module), reason)
          {:ok, merge_rows([refusal | emitted])}
      end
    end
  end

  defquery :extraction_locations, key: module, store: :none do
    with {:ok, data} <- R.query(db, :extraction_disassembly, module) do
      rows = Argus.Pipeline.Emit.locations(data.module, data.functions, data.line_table)
      {:ok, Argus.Pipeline.Writer.encode(rows, MapSet.new([:line_info]))}
    end
  end

  defquery :extraction_local, key: {key, producer}, store: :none do
    with {:ok, base} when base != nil <- R.query(db, :extraction_base, key) do
      code = R.query(db, :extraction_code, producer)
      context = context(db, key, producer)
      fingerprint = base_identity(db, key, base)

      ExtractionCache.fetch(db, elem(key, 0), producer, {code, fingerprint, context}, fn ->
        case base_input(db, key, base) do
          {:unprepared, data} ->
            Pipeline.extract_data(Map.merge(data, context), options(db, producer))

          kept ->
            {module, function} = key
            prepared = %{base: kept, fingerprint: fingerprint}
            data = Prepared.function(db, module, function, prepared)
            Pipeline.extract_prepared(Map.merge(data, context), options(db, producer))
        end
      end)
      |> producer_rows(producer)
    else
      {:ok, nil} -> {:ok, %{}}
      error -> error
    end
  end

  defquery :extraction_metadata, key: module, store: :none do
    with {:ok, data} <- R.query(db, :extraction_disassembly, module) do
      {:ok,
       %{
         module: data.module,
         attributes: Keyword.delete(data.attributes, :vsn),
         exports:
           Enum.map(data.exports, fn entry ->
             {name, arity} = export_key(entry)
             {name, arity, 0}
           end),
         imports: data.imports
       }}
    end
  end

  defquery :extraction_module_base, key: module, store: :none do
    with {:ok, keys} <- R.query(db, :extraction_functions, module),
         {:ok, metadata} <- R.query(db, :extraction_metadata, module) do
      parts =
        for key <- keys do
          {:ok, base} = R.query(db, :extraction_base, {module, key})
          {is_binary(base.base), base_identity(db, {module, key}, base)}
        end

      code = Roux.Database.code_version(db, :extraction_module_base)
      identity = Blob.term_digest({code, metadata, Enum.map(parts, &elem(&1, 1))})

      {:ok,
       %{
         metadata: metadata,
         keys: keys,
         digest: identity,
         prepared?: Enum.all?(parts, &elem(&1, 0))
       }}
    end
  end

  defquery :extraction_module_producer, key: {module, producer}, store: :none do
    with {:ok, base} <- R.query(db, :extraction_module_base, module) do
      code = R.query(db, :extraction_code, producer)
      metadata = with_chunks(db, module, producer, base.metadata)

      identity =
        case Map.fetch(metadata, :beam) do
          {:ok, beam} -> {base.digest, Blob.digest(beam)}
          :error -> base.digest
        end

      ExtractionCache.fetch(db, module, producer, {code, identity}, fn ->
        if base.prepared? do
          data =
            Prepared.fetch(db, module, :module, identity, fn ->
              parts =
                for key <- base.keys do
                  {:ok, part} = R.query(db, :extraction_base, {module, key})
                  part = Map.put(part, :fingerprint, base_identity(db, {module, key}, part))
                  Prepared.function(db, module, key, part)
                end

              Prepared.assemble(metadata, parts)
            end)

          Pipeline.extract_prepared(data, options(db, producer))
        else
          {:ok, data} = R.query(db, :extraction_disassembly, module)
          Pipeline.extract_data(with_chunks(db, module, producer, data), options(db, producer))
        end
      end)
      |> producer_rows(producer)
    end
  end

  defquery :extraction_producer, key: {module, producer}, store: :none do
    cond do
      producer in @chunk_readers ->
        R.query(db, :extraction_metadata_rows, {module, producer})

      producer in @local ->
        # Selector changes matter even when no function currently qualifies.
        R.query(db, :extraction_code, producer)

        with {:ok, keys} <- candidate_keys(db, module, producer) do
          parts =
            for key <- keys do
              {:ok, rows} = R.query(db, :extraction_local, {{module, key}, producer})
              rows
            end

          extra =
            if producer == Argus.Extractors.OTP do
              {:ok, rows} = R.query(db, :extraction_attribute_rows, {module, producer})
              [rows]
            else
              []
            end

          {:ok, merge_rows(extra ++ parts)}
        end

      true ->
        R.query(db, :extraction_module_producer, {module, producer})
    end
  end

  defquery :extraction_candidates, key: {module, producer}, store: :none do
    R.query(db, :extraction_code, producer)

    with {:ok, data} <- R.query(db, :extraction_index, module) do
      keys = data.functions |> Map.keys() |> Enum.sort() |> candidates(producer)

      {:ok,
       Enum.filter(keys, fn key ->
         {:function, _, _, _, instructions} = Map.fetch!(data.functions, key)
         producer.candidate_instructions?(instructions)
       end)}
    end
  end

  defp candidate_keys(db, module, producer) do
    Code.ensure_loaded!(producer)

    if function_exported?(producer, :candidate_instructions?, 1) do
      R.query(db, :extraction_candidates, {module, producer})
    else
      with {:ok, keys} <- R.query(db, :extraction_functions, module),
           do: {:ok, candidates(keys, producer)}
    end
  end

  defp candidates(keys, producer) do
    Code.ensure_loaded!(producer)

    if function_exported?(producer, :candidate?, 1),
      do: Enum.filter(keys, &producer.candidate?/1),
      else: keys
  end

  defquery :extraction_attributes, key: {module, names}, store: :none do
    with {:ok, metadata} <- R.query(db, :extraction_metadata, module) do
      {:ok, Keyword.take(metadata.attributes, names)}
    end
  end

  defquery :extraction_attribute_rows, key: {module, producer}, store: :none do
    {:ok, attributes} = R.query(db, :extraction_attributes, {module, [:behaviour, :behavior]})
    code = R.query(db, :extraction_code, producer)
    data = empty_data(R.query(db, :module_name, module)) |> Map.put(:attributes, attributes)

    ExtractionCache.fetch(db, module, producer, {code, data}, fn ->
      Pipeline.extract_prepared(data, options(db, producer))
    end)
    |> producer_rows(producer)
  end

  # These producers read metadata or calls, never CFGs or reaching definitions.
  defquery :extraction_metadata_rows, key: {module, producer}, store: :none do
    with {:ok, disassembly} <- R.query(db, :extraction_disassembly, module) do
      data = Map.merge(empty_data(disassembly.module), disassembly)
      data = with_chunks(db, module, producer, data)
      code = R.query(db, :extraction_code, producer)

      ExtractionCache.fetch(db, module, producer, {code, data}, fn ->
        Pipeline.extract_prepared(data, options(db, producer))
      end)
      |> producer_rows(producer)
    end
  end

  defp empty_data(module) do
    %{
      module: module,
      attributes: [],
      functions: [],
      exports: [],
      imports: [],
      line_table: %{},
      typed: %{},
      cfg: %{},
      reaching: MapSet.new()
    }
  end

  defp function_key({:function, name, arity, _, _}), do: {name, arity}

  # Keeping a base is optional in the pipeline. If serialization failed,
  # retain the body as its identity and recompute through the guarded passes.
  defp base_input(db, key, %{base: nil}) do
    {:ok, data} = R.query(db, :extraction_function, key)
    {:unprepared, data}
  end

  defp base_input(_db, _key, %{base: kept}), do: kept

  defp base_fingerprint(%{base: nil}, data), do: {:unprepared, Blob.term_digest(data)}
  defp base_fingerprint(%{base: kept}, _data), do: {:prepared, Blob.digest(kept)}

  defp base_identity(_db, _key, %{base: nil, fingerprint: {:unprepared, _} = fingerprint}),
    do: fingerprint

  defp base_identity(_db, _key, %{base: kept, fingerprint: {:prepared, _} = fingerprint})
       when is_binary(kept),
       do: fingerprint

  # Old values normally invalidate with this query's code. Keep injected or
  # partially restored values safe too, including a base that became unkeepable.
  defp base_identity(db, key, base) do
    case base_input(db, key, base) do
      {:unprepared, data} -> base_fingerprint(base, data)
      kept -> base_fingerprint(%{base: kept}, nil)
    end
  end

  defp context(db, key, Argus.Extractors.ApiCalls),
    do: %{capture_origins: R.query(db, :extraction_capture_context, key)}

  defp context(db, key, Argus.Extractors.Dependence),
    do: %{counted_closures: R.query(db, :extraction_counted_context, key)}

  defp context(db, key, Argus.Extractors.ProcessRegistry),
    do: %{returns_to: R.query(db, :extraction_returns_context, key)}

  defp context(db, key, Argus.Extractors.Handles),
    do: %{never_returns: R.query(db, :extraction_never_returns_context, key)}

  defp context(_, _, _), do: %{}

  defp export_key({name, arity, _}), do: {name, arity}
  defp export_key({:atom, name, arity, _}), do: {name, arity}

  # Debug-info, compile-info and docs consumers still need the original BEAM. They
  # have their own producer query, so this does not invalidate other producers.
  defp with_chunks(db, module, producer, data) when producer in @chunk_readers do
    {:ok, beam} = R.query(db, :module_beam, module)
    Map.put(data, :beam, Frontend.read(beam))
  end

  defp with_chunks(_, _, _, data), do: data

  defp options(db, producer) do
    [producers: [producer], trace_imprecision: true, specs_source: Prepared.source(db)]
  end

  defp producer_rows({:ok, extraction}, producer),
    do: {:ok, Map.fetch!(extraction.facts, producer)}

  @doc false
  @spec merge_rows([%{atom() => binary()}]) :: %{atom() => binary()}
  def merge_rows(parts) do
    parts
    |> Enum.reduce(%{}, fn part, rows ->
      Enum.reduce(part, rows, fn {relation, bytes}, rows ->
        Map.update(rows, relation, [bytes], &[bytes | &1])
      end)
    end)
    |> Map.new(fn {relation, chunks} ->
      # Writer escapes embedded newlines, so each complete line is a row.
      # Keep the encoded bytes instead of decoding and escaping every field.
      bytes =
        chunks
        |> Enum.flat_map(&encoded_lines/1)
        |> :lists.usort()
        |> Enum.map(&[&1, "\n"])
        |> IO.iodata_to_binary()

      {relation, bytes}
    end)
  end

  defp encoded_lines(""), do: []

  defp encoded_lines(bytes) do
    size = byte_size(bytes) - 1
    <<content::binary-size(^size), "\n">> = bytes
    :binary.split(content, "\n", [:global])
  end
end
