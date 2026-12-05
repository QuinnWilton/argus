defmodule Argus.Graph.Sites do
  @moduledoc false

  # Where each instruction of a program is: the tables findings are
  # anchored by (`Argus.Sites`), kept beside the facts and read by no rule
  # program.
  #
  #   * `site_table(beam_key)` — one module's table: each function with
  #     how many instructions it holds, from the module's disassembly,
  #     where its instruction IDs are minted. It holds no line, so an
  #     edit that only moves lines leaves it, and the findings anchored
  #     by it, as they were. Kept in the store's action cache by the
  #     beam's digest: a session that finds a module's facts again reads
  #     its table back and disassembles nothing.
  #   * `site_fences(program)` — each module's fence, by which an ID is
  #     sent to the tables that can hold it.
  #   * `site({program, id})` — the instruction one ID names, found by
  #     the fences in the table that holds it. The fences are the whole
  #     program's, and move with any module added or removed; this
  #     answer moves only when the instruction does, so it is the seam
  #     that keeps what read it from running again.
  #
  # `of_program/2` is the lookup a `findings` query anchors with: it asks
  # `site` for each ID, and so depends on the instructions its rows name
  # and on nothing else of the program.

  use Roux.Query,
    code: [exclude: &Argus.Graph.Reads.schema_module?/1],
    around: {Argus.Graph.Reads, :around}

  alias Argus.Sites
  alias Roux.Runtime

  defquery :site_table,
    key: beam_key,
    store: :blob,
    returns: {:ok, Sites.table()} | {:error, term()} do
    case Runtime.query(db, :module_beam, beam_key) do
      {:ok, beam} ->
        Roux.Blob.cached(db.blob, {__MODULE__, :site_table, table_code(), beam.hash}, fn ->
          # Not an edge: the table is a function of the beam's bytes, which
          # the digest above names, and the disassembly is the session's
          # own when extraction has made it.
          Runtime.untracked(fn -> table(Runtime.query(db, :extraction_disassembly, beam_key)) end)
        end)

      :external ->
        {:error, {:external, beam_key}}
    end
  end

  # The code a table is made by: an edit to it makes tables anew. The
  # disassembly is among it, since how many instructions a function holds
  # is as the disassembly presents it (`Argus.Pipeline.Forwarders`).
  defp table_code do
    for module <- [
          __MODULE__,
          Sites,
          Argus.InstrId,
          Argus.Pipeline.Disassemble,
          Argus.Pipeline.Forwarders
        ],
        do: module.module_info(:md5)
  end

  defp table({:ok, %{module: module, functions: functions}}) do
    sizes =
      for {:function, name, arity, _entry, instructions} <- functions,
          do: {name, arity, length(instructions)}

    {:ok, Sites.table(module, sizes)}
  end

  defp table({:error, _} = error), do: error

  defquery :site_fences, key: program, returns: [{Sites.fence(), term()}] do
    keys = Runtime.input(db, :program, program, default: [])

    # Side by side: a table's bounds are found by minting every ID of
    # its module, which on a large program is a second and a half in
    # one process.
    tables =
      Runtime.parallel(db, Enum.map(keys, &{:site_table, &1}),
        max_concurrency: System.schedulers_online()
      )

    for {key, {:ok, table}} <- Enum.zip(keys, tables),
        fence = Sites.fence(table),
        fence != nil,
        do: {fence, key}
  end

  defquery :site, key: {program, id}, returns: {:ok, Argus.InstrId.t()} | :error do
    db
    |> Runtime.query(:site_fences, program)
    |> Sites.routed(fn key ->
      with {:error, _} <- Runtime.query(db, :site_table, key), do: :error
    end)
    |> Sites.fetch(id)
  end

  @doc """
  The lookup over every module of `program`. Called in a query, the
  query depends on each instruction it asks about (`site`), and not on
  the program's fences: a module added beside the ones its IDs are in
  does not run it again.
  """
  @spec of_program(Roux.Database.t(), term()) :: Sites.t()
  def of_program(db, program) do
    Sites.asked(fn id -> Runtime.query(db, :site, {program, id}) end)
  end
end
