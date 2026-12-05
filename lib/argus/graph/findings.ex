defmodule Argus.Graph.Findings do
  @moduledoc false

  # What an analysis found, line-free, and what extraction could not do.
  #
  #   * `findings({program, analysis})` — the analysis's findings, built by
  #     argus from its solve's output rows (`Argus.Findings.Build`: each
  #     relation's rows deduplicated by its identity rule, evidence rows
  #     as related frames), and the rows a finding builder raised on;
  #     `{:error, reason}` when the solve failed. Anchors are modules,
  #     functions and instructions, never lines: an edit that only moves
  #     lines leaves them as they were, and nothing past them runs. An
  #     instruction is found by its ID in the program's tables
  #     (`Argus.Graph.Sites`), which hold no line either. Findings alike
  #     at one instruction of a helper read at several callers are one
  #     (`Argus.Findings.Inlined`). Kept
  #     by digest (`store: :blob`): a warm run reads none it does not
  #     place. They read the analysis's code as a value
  #     (`Argus.Graph.Code`'s `analysis_code`), whose prose and identity
  #     rules build them: an edit to one analysis rebuilds its findings
  #     alone. An analysis module of a package's own is keyed by its
  #     module, its program and the names it reports under in the run
  #     (`Argus.Analysis.Packaged.key/1`): its rows are that program's
  #     solve, its code the digest the session's extension holds, and
  #     each finding is held to those names. One module is one query,
  #     whatever the number of names: a run takes the names it wants from
  #     the answer (`Argus.Run.Core`).
  #   * `extraction_errors(program)` — each module extraction could not
  #     read at all (`step: "module"`), and each step it recorded as
  #     failing on a module (the `extraction_error` relation: an extractor
  #     that raised, a module that outlived the per-module timeout).

  use Roux.Query,
    code: [exclude: &Argus.Graph.Reads.schema_module?/1],
    around: {Argus.Graph.Reads, :around}

  alias Argus.Findings.{Anchor, Build, Inlined}
  alias Argus.Graph.{Relations, Sites, Solve}
  alias Roux.Runtime

  defquery :findings,
    key: {program, analysis},
    store: :blob,
    transient: &match?({:error, _}, &1),
    returns: {:ok, [Argus.Findings.finding()], [Build.failure()]} | {:error, term()} do
    {code, solved, names} = named(analysis)

    with {:ok, results} <- results(db, program, solved),
         {module, _digest} <- Runtime.query(db, :analysis_code, code) do
      {findings, failures} = Build.build(module, results, Sites.of_program(db, program), names)
      {:ok, Inlined.once(findings, Runtime.query(db, :inlined_written, program)), failures}
    else
      :unknown -> {:error, {:unknown_analysis, code}}
      # An analysis whose solve was refused reports nothing, with the
      # refusal for its reason.
      {:refused, refusal} -> {:error, {:refused, refusal}}
      {:error, _} = error -> error
    end
  end

  # What an analysis's code is asked by, its program, and the names it
  # reports under: a built-in's name for the first two and for the third
  # its module's to say, and for one of a package's own
  # (`t:Argus.Analysis.Packaged.key/0`) its module, the program it was
  # written as and the names the run declared.
  defp named({module, {:dl, _path} = program, names}) when is_atom(module),
    do: {module, program, names}

  defp named(analysis), do: {analysis, analysis, nil}

  @doc """
  An analysis's solved output rows, restricted to the relations it
  declares (`Argus.Analysis.Catalog.filter_to_outputs/2`), by relation name:
  what `Argus.analyze/3` returns. A row holds each column as its type
  is spelled (`Argus.FlowLog.Values`, "How a column is spelled"): a
  number an integer, and a column of a union type the value, not the
  id an engine held it as.
  A solve the program's limits refused is `{:refused, refusal}`
  (`Argus.FlowLog.Refusal`). Depends on the analysis's solve when called
  in a query.
  """
  @spec results(Roux.Database.t(), term(), Argus.Analysis.Catalog.program()) ::
          Argus.FlowLog.Refusal.outcome(Argus.Analysis.result())
  def results(db, program, analysis) do
    with {:ok, outputs} <- Runtime.query(db, :solve, {program, analysis}),
         {:ok, rows} <- Solve.read_outputs(db, outputs, :csv),
         {:ok, rows} <- written(db, analysis, rows) do
      {:ok, Argus.Analysis.Catalog.filter_to_outputs(rows, analysis)}
    end
  end

  # The rows as the program as written answers them
  # (`Argus.FlowLog.Values.decode/2`): each column as its type is
  # spelled, an id read back as its value among them, and the relations
  # the lowering added left out.
  defp written(db, analysis, rows) do
    case Runtime.query(db, :program_io, analysis) do
      {:ok, %{read: plan}} -> Argus.FlowLog.Values.decode(plan, rows)
      {:error, _} = error -> error
    end
  end

  # The instructions of the program that are a helper's, read at a
  # caller (`Argus.Findings.Inlined`). It moves only with a module that
  # holds such a helper, so a finding's build is not run again for any
  # other.
  defquery :inlined_written, key: program, returns: Inlined.written() do
    Inlined.written(Relations.raw_rows(db, program, :inlined))
  end

  defquery :extraction_errors, key: program do
    keys = Runtime.input(db, :program, program, default: [])

    whole =
      for key <- keys,
          {:error, reason} <- [Runtime.query(db, :module_semantic, key)] do
        %{module: nil, source: source(key), step: "module", reason: one_line(reason)}
      end

    steps =
      for [mod, step, reason] <- Relations.rows(db, program, :extraction_error) do
        %{module: Anchor.module_atom(mod), source: mod, step: step, reason: reason}
      end

    whole ++ steps
  end

  defp source({:data, _digest}), do: "(beam data)"
  defp source(path) when is_binary(path), do: path

  defp one_line(reason), do: reason |> inspect(limit: 20) |> String.replace(~r/\s+/, " ")
end
