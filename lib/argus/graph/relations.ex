defmodule Argus.Graph.Relations do
  @moduledoc false

  # A program's relations: named by digests, made into files only when a
  # solve needs one.
  #
  #   * `program_relations(program)` — each relation any of the program's
  #     modules has rows for, and a Merkle digest of it: of its modules'
  #     chunk digests (`module_semantic`, without `line_info`), in the
  #     program's order. The modules' facts are brought up to date as one
  #     fan-out (`Roux.Runtime.parallel/3`), extracted side by side on a
  #     cold run and validated side by side on a warm one.
  #   * `program_in_process(program)` — the same for the relations only
  #     the in-process passes read (`Argus.Schema.in_process_only/0`),
  #     over each module's `module_in_process`: demanded only by a
  #     program that reads one of them, a caller's own.
  #   * `relation({program, relation})` — one relation's digest, the grain
  #     a solve's inputs are named at: a relation an edit did not touch
  #     comes out equal here, and nothing that reads it runs. A layer-3
  #     relation (a prior, `Argus.Priors`) is the `priors` input's text,
  #     a layer-4 one (`Argus.Schema.Project`) the `project` input's; one
  #     no module has rows for is the empty relation. Only a relation the
  #     schema declares, or the session's extension
  #     (`Argus.Graph.Extension`), has a digest: any other name is an `ArgumentError`,
  #     never an empty relation, since nothing would ever write its rows
  #     (`Argus.Graph.Solve` answers a program that reads one with an
  #     `Argus.MissingRelationError`).
  #
  # A relation's file is the concatenation of its modules' chunks, in the
  # program's order, and never exists until a solve that is not kept
  # needs it (`files/3`): then it is assembled in one pass over the
  # segments of the program's modules that hold it, put into the blob
  # store once, and remembered under its digest, so every later solve
  # that needs the same relation links it.

  use Roux.Query,
    code: [exclude: &Argus.Graph.Reads.schema_module?/1],
    around: {Argus.Graph.Reads, :around}

  alias Argus.Graph.{Extension, Pack}
  alias Roux.Blob
  alias Roux.Runtime

  @empty "empty"

  defquery :program_relations, key: program, returns: %{optional(atom()) => String.t()} do
    merkles(db, program, :module_semantic)
  end

  defquery :program_in_process, key: program, returns: %{optional(atom()) => String.t()} do
    db
    |> merkles(program, :module_in_process)
    |> Map.new(fn {relation, digest} -> {relation, "in-process:" <> digest} end)
  end

  # Each relation's Merkle digest over the modules' own, as `query` gives
  # them, in the program's order: one fan-out over its modules.
  defp merkles(db, program, query) do
    keys = Runtime.input(db, :program, program, default: [])

    db
    |> Runtime.parallel(Enum.map(keys, &{query, &1}), max_concurrency: System.schedulers_online())
    |> Enum.reduce(%{}, fn
      {:ok, found}, acc ->
        found
        |> module_digests(query)
        |> Enum.reduce(acc, fn {relation, digest}, acc ->
          Map.update(acc, relation, [digest], &[digest | &1])
        end)

      {:error, _}, acc ->
        acc
    end)
    |> Map.new(fn {relation, digests} -> {relation, merkle(Enum.reverse(digests))} end)
  end

  defp module_digests(relations, :module_semantic), do: relations
  defp module_digests(%{relations: relations}, :module_in_process), do: relations

  defquery :relation, key: {program, relation}, returns: String.t() do
    case layer(db, relation) do
      {:input, input} ->
        text = Runtime.input(db, input, {program, relation}, default: "")
        if text == "", do: @empty, else: "#{input}:" <> sha(text)

      :facts ->
        if in_process?(relation),
          do: db |> Runtime.query(:program_in_process, program) |> Map.get(relation, @empty),
          else: db |> Runtime.query(:program_relations, program) |> Map.get(relation, @empty)
    end
  end

  defp in_process?(relation), do: relation in Argus.Schema.in_process_only()

  # The input a relation's rows are set in (a prior's, a project
  # fact's), or `:facts` for one the modules' extraction makes; reading
  # that relation's entry alone: the whole of a layer moves with any of
  # its relations' prose.
  defp layer(db, relation) do
    case Argus.Schema.fetch(relation) do
      {:ok, %{layer: 3}} ->
        {:input, :priors}

      {:ok, %{layer: 4}} ->
        {:input, :project}

      {:ok, %{layer: layer}} when layer in [1, 2] ->
        :facts

      :error ->
        # A relation a producer of the session's own declares, or the
        # given relation of a declared type's constructor
        # (`Argus.Graph.Extension`): the modules' extraction makes its
        # rows too.
        case Extension.relation(db, relation) do
          {:ok, ^relation} ->
            :facts

          _other ->
            raise ArgumentError,
                  "#{inspect(relation)} is not a relation of Argus.Schema: it has no rows to " <>
                    "read, and is not an empty relation either"
        end
    end
  end

  defp merkle(digests) do
    digests
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
    |> then(&("modules:#{length(digests)}:" <> &1))
  end

  defp sha(text), do: :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower)

  @doc """
  The relations of the schema no solve on the graph is handed:
  `line_info`, which `module_semantic` leaves out of every module's
  digests so that an edit that only moves lines moves nothing a solve
  reads. `relation/2` would answer the empty relation for one, so a
  program that reads one is refused by name
  (`Argus.MissingRelationError`, `:left_out`) and never solved over no
  rows. Every other relation of the facts has its rows on the graph: an
  in-process one is extracted for the program that reads it, and the
  imprecision trace is always written.
  """
  @spec left_out() :: [atom()]
  def left_out, do: [:line_info]

  @doc """
  The digest of the program's `line_info`, which no relation digest
  covers (`module_semantic` leaves it out: a line that moves moves
  nothing a solve reads): a Merkle of its modules' chunk digests, as
  `relation/2`'s, for a facts directory made whole
  (`Argus.Run.extract_facts/3`). Reads the graph without edges.
  """
  @spec line_info(Roux.Database.t(), term()) :: String.t()
  def line_info(db, program) do
    keys = Runtime.untracked(fn -> Runtime.input(db, :program, program, default: []) end)

    digests =
      for key <- keys,
          {:ok, %{relations: %{line_info: digest}}} <-
            [Runtime.untracked(fn -> Runtime.query(db, :module_facts, key) end)],
          do: digest

    if digests == [], do: @empty, else: merkle(digests)
  end

  @doc """
  The blob store entries holding `relations`' files for `program`: each
  relation (with the digest `relation/2` gave it) to the digest of its
  file's content. Remembered by the relation's digest; the ones not
  remembered are assembled together, in one pass over the program's
  modules. Reads the graph without edges: called by a solve that
  already depends on each relation's digest.

  `producers` narrows every file to those producers' rows (`:all`, the
  default, for every producer's): a facts directory for some analyses
  (`Argus.Run.extract_facts/3`).
  """
  @spec files(Roux.Database.t(), term(), [{atom(), String.t()}], :all | [atom()]) ::
          {:ok, %{atom() => Blob.digest()}} | {:error, term()}
  def files(db, program, relations, producers \\ :all) do
    store = db.blob

    {known, missing} =
      Enum.reduce(relations, {%{}, []}, fn {relation, digest}, {known, missing} ->
        case remembered(store, digest, producers) do
          {:ok, file} -> {Map.put(known, relation, file), missing}
          :miss -> {known, [{relation, digest} | missing]}
        end
      end)

    with {:ok, made} <- assemble(db, program, Enum.reverse(missing), producers) do
      {:ok, Map.merge(known, made)}
    end
  end

  defp remembered(store, @empty, _producers) do
    {:ok, digest} = Blob.put(store, "")
    {:ok, digest}
  end

  defp remembered(store, digest, producers) do
    with {:ok, file} <- Blob.recall(store, remember_key(digest, producers)),
         true <- Blob.member?(store, file) do
      {:ok, file}
    else
      _ -> :miss
    end
  end

  defp remember_key(digest, :all), do: {__MODULE__, digest}
  defp remember_key(digest, producers), do: {__MODULE__, digest, Enum.sort(producers)}

  defp assemble(_db, _program, [], _producers), do: {:ok, %{}}

  defp assemble(db, program, missing, producers) do
    store = db.blob
    {inputs, facts} = Enum.split_with(missing, fn {_r, digest} -> input_digest?(digest) end)

    {in_process, facts} =
      Enum.split_with(facts, fn {_r, digest} -> in_process_digest?(digest) end)

    with {:ok, from_inputs} <- input_files(db, program, inputs),
         {:ok, from_facts} <- facts_files(db, program, facts, producers, :module_facts),
         {:ok, from_in_process} <-
           facts_files(db, program, in_process, producers, :module_in_process) do
      made = from_inputs |> Map.merge(from_facts) |> Map.merge(from_in_process)

      for {relation, digest} <- missing,
          do:
            _ =
              Blob.remember(store, remember_key(digest, producers), Map.fetch!(made, relation))

      {:ok, made}
    end
  end

  defp input_digest?("priors:" <> _), do: true
  defp input_digest?("project:" <> _), do: true
  defp input_digest?(_digest), do: false

  defp in_process_digest?("in-process:" <> _), do: true
  defp in_process_digest?(_digest), do: false

  # The relations set as an input's text (`relation/2`'s `{:input, _}`).
  defp input_files(db, program, relations) do
    Enum.reduce_while(relations, {:ok, %{}}, fn {relation, _digest}, {:ok, acc} ->
      {:input, input} = layer(db, relation)

      text =
        Runtime.untracked(fn -> Runtime.input(db, input, {program, relation}, default: "") end)

      case Blob.put(db.blob, text) do
        {:ok, file} -> {:cont, {:ok, Map.put(acc, relation, file)}}
        {:error, reason} -> {:halt, {:error, {:relation_write_failed, relation, reason}}}
      end
    end)
  end

  defp facts_files(_db, _program, [], _producers, _query), do: {:ok, %{}}

  # One pass over the program's modules: each module's segments that hold
  # a missing relation are read once (`Argus.Graph.Pack.read_chunks/6`,
  # which extracts a module again whose segment the store lost), and its
  # chunk of every missing relation appended to that relation's file,
  # written in a scratch directory on the store's file system and moved
  # into it.
  defp facts_files(db, program, facts, producers, query) do
    store = db.blob
    relations = Enum.map(facts, &elem(&1, 0))
    wanted = MapSet.new(relations)

    keys = Runtime.untracked(fn -> Runtime.input(db, :program, program, default: []) end)

    Blob.scratch(store, fn dir ->
      devices =
        Map.new(relations, fn relation ->
          path = Path.join(dir, Atom.to_string(relation))

          {:ok, device} =
            File.open(path, [:write, :raw, :binary, {:delayed_write, 1_048_576, 2_000}])

          {relation, {path, device}}
        end)

      written =
        try do
          Enum.reduce_while(keys, :ok, fn key, :ok ->
            case Runtime.untracked(fn -> Runtime.query(db, query, key) end) do
              {:ok, %{pack: pack, relations: chunks}} ->
                if Enum.any?(Map.keys(chunks), &MapSet.member?(wanted, &1)),
                  do: append(db, {query, key}, pack, {relations, producers}, devices),
                  else: {:cont, :ok}

              {:error, _} ->
                {:cont, :ok}
            end
          end)
        after
          Enum.each(devices, fn {_relation, {_path, device}} -> File.close(device) end)
        end

      with :ok <- written do
        Enum.reduce_while(devices, {:ok, %{}}, fn {relation, {path, _device}}, {:ok, acc} ->
          case Blob.adopt(store, path) do
            {:ok, file} -> {:cont, {:ok, Map.put(acc, relation, file)}}
            {:error, reason} -> {:halt, {:error, {:relation_write_failed, relation, reason}}}
          end
        end)
      end
    end)
  end

  # One module's chunk of each relation, appended to the relation's file.
  defp append(db, {query, key}, pack, {relations, producers}, devices) do
    case Pack.read_chunks(db, query, key, pack, relations, producers) do
      {:ok, chunks} ->
        for relation <- relations, bytes = Map.get(chunks, relation, ""), bytes != "" do
          {_path, device} = Map.fetch!(devices, relation)
          :ok = IO.binwrite(device, bytes)
        end

        {:cont, :ok}

      {:error, _} = error ->
        {:halt, error}
    end
  end

  @doc """
  One relation of `program` as rows, through the graph: what a caller
  outside it reads a relation as (a frontend, a test). A row is its
  columns in order, each spelled as an analysis's rows spell it
  (`Argus.Graph.Findings.results/3`, "What a row holds" in
  `Argus.Analysis`): text the text the facts hold, a number an integer,
  and a column of a union type the value (`t:Argus.Values.value/0`: a
  function is its ID, `"Mod:name/arity"`). No row holds an id.

  The values are read from the given relations of the types the
  relation's columns hold (`Argus.Facts.given/2`), through the graph
  too. Called in a query, the query depends on the relation's digest
  and on theirs.

  Raises `ArgumentError` for an id no given row holds, and for a number
  column that holds no number.
  """
  @spec rows(Roux.Database.t(), term(), atom()) :: [
          [String.t() | integer() | Argus.Values.value()]
        ]
  def rows(db, program, relation) do
    raw = raw_rows(db, program, relation)
    declared = Extension.declared(db)

    with [_ | _] <- raw,
         {:ok, fields} <- fields(declared, relation) do
      tables =
        case Argus.Facts.given(declared, fields) do
          [] -> %{}
          given -> Argus.Values.tables(Map.new(given, &{&1, raw_rows(db, program, &1)}), declared)
        end

      Enum.map(raw, &read_row(relation, &1, fields, tables))
    else
      # No row to read.
      _none -> raw
    end
  end

  # A relation's columns: those of one that holds a value or that an
  # extractor declares, with a function's column as the type it is
  # (`Argus.Values.columns/2`), else the schema's or a stage's.
  defp fields(declared, relation) do
    with :error <- Argus.Values.columns(declared, relation),
         :error <- Argus.Schema.columns(relation),
         do: Argus.Staged.columns(relation)
  end

  # A row of another width is no row of the relation as it is declared:
  # read column by column it would read one column as another's.
  defp read_row(relation, row, fields, tables) when length(row) == length(fields) do
    Enum.zip_with(row, fields, fn
      column, {_name, {:value, type}} ->
        Argus.Values.value(column, type, tables)

      column, {name, kind} when kind in [:number, :int64, :label] ->
        number!(relation, name, column)

      column, _text ->
        column
    end)
  end

  defp read_row(relation, row, fields, _tables) do
    raise ArgumentError,
          "relation #{relation} expects #{length(fields)} fields, got row #{inspect(row)}"
  end

  defp number!(relation, name, text) do
    case Integer.parse(text) do
      {integer, ""} ->
        integer

      _other ->
        raise ArgumentError,
              "the column #{name} of the relation #{relation} holds a number, got #{inspect(text)}"
    end
  end

  @doc """
  One relation of `program` as the facts hold it (`Argus.Tsv.decode/1`),
  through the graph: every column text, and a column of a union type
  the value's id, which means something only beside the type's given
  relations. For what hands the rows on as they are (the priors'
  questions, a facts directory) and for a test of the ids; anything
  that reads a row reads `rows/3`. Depends on the relation's digest
  when called in a query.
  """
  @spec raw_rows(Roux.Database.t(), term(), atom()) :: [[String.t()]]
  def raw_rows(db, program, relation) do
    digest = relation(db, {program, relation})
    {:ok, %{^relation => file}} = files(db, program, [{relation, digest}])
    {:ok, content} = Blob.get(db.blob, file)
    Argus.Tsv.decode(content)
  end
end
