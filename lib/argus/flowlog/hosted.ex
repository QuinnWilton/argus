defmodule Argus.FlowLog.Hosted do
  @moduledoc """
  A Herbrand program solved once on argus's FlowLog: what
  `Argus.FlowLog.solve/3` does, which is the function to call.

  It is apart from `Argus.FlowLog` so that no query of the graph has
  Herbrand in the code it is versioned by. `Argus.FlowLog` is in every
  solve's version, and names this module only at run time.

  The steps are Herbrand's (`Herbrand.FlowLog`): the program lowered and
  written as text, its inputs as the files an engine reads, and the
  engine's files read back as the program's answer. Between them the
  text and the inputs are written to a scratch directory, and the
  program is run once (`Argus.FlowLog.run/3`).
  """

  alias Argus.FlowLog
  alias Herbrand.FlowLog.Prepared

  @doc "See `Argus.FlowLog.solve/3`."
  @spec solve(
          Herbrand.IR.Program.t() | Herbrand.Link.Linked.t() | Prepared.t(),
          Herbrand.Reference.rows() | {:facts, Path.t()},
          keyword()
        ) :: Herbrand.FlowLog.answer()
  def solve(program, inputs, opts \\ []) do
    {prepare, opts} = Keyword.split(opts, [:values])

    with {:ok, prepared} <- prepared(program, prepare) do
      dir = scratch_dir()

      try do
        with {:ok, facts} <- solve_facts(prepared, inputs, dir) do
          path = Path.join(dir, "program.dl")
          out = Path.join(dir, "out")
          File.write!(path, prepared.text)
          File.mkdir_p!(out)

          solved =
            facts
            |> FlowLog.run(path, Keyword.put(opts, :output_dir, out))
            |> solved(prepared, out)

          Herbrand.FlowLog.answer(prepared, solved)
        end
      after
        File.rm_rf(dir)
      end
    end
  end

  defp prepared(%Prepared{} = prepared, _opts), do: {:ok, prepared}
  defp prepared(program, opts), do: Herbrand.FlowLog.prepare(program, opts)

  defp solve_facts(_prepared, {:facts, dir}, _scratch) when is_binary(dir), do: {:ok, dir}

  defp solve_facts(prepared, rows, scratch) when is_map(rows) do
    with {:ok, files} <- Herbrand.FlowLog.inputs(prepared, rows) do
      dir = Path.join(scratch, "facts")
      File.mkdir_p!(dir)
      for {file, rows} <- files, do: File.write!(Path.join(dir, file), Argus.Tsv.encode(rows))
      {:ok, dir}
    end
  end

  # What the engine did, in Herbrand's words (`t:Herbrand.FlowLog.solved/0`).
  # Every output the manifest names is read, a `.facts` one included, from
  # the copies `run/3` leaves: it answers the `.csv` ones only, and sorted
  # as text, which is not the order of typed rows.
  defp solved({:ok, _csv}, prepared, out) do
    Enum.reduce_while(prepared.manifest.outputs, {:ok, %{}}, fn %{name: name, file: file},
                                                                {:ok, files} ->
      path = Path.join(out, file)

      case Argus.RawFile.read(path) do
        {:ok, content} ->
          {:cont, {:ok, Map.put(files, file, Argus.Tsv.decode(content))}}

        {:error, reason} ->
          {:halt,
           {:error, %Argus.MissingRelationError{relation: name, path: path, reason: reason}}}
      end
    end)
  end

  defp solved({:error, {:limitsize, relation, rows, limit}}, _prepared, _out),
    do: {:limit, %{relation: relation, limit: limit, rows: rows}}

  defp solved({:error, _reason} = error, _prepared, _out), do: error

  defp scratch_dir do
    dir =
      Path.join(
        System.tmp_dir!(),
        "argus_flowlog_solve_#{:os.getpid()}_#{System.unique_integer([:positive])}"
      )

    File.rm_rf(dir)
    File.mkdir_p!(dir)
    dir
  end
end
