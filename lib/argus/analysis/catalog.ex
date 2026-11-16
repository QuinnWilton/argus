defmodule Argus.Analysis.Catalog do
  @moduledoc """
  The built-in analyses: which modules implement `Argus.Analysis`, how
  to find one by name, what it declares, and where its rules live.

  Discovery reads the `:argus_beam` application's module list, keeping the
  modules that export the behaviour's required callbacks, sorted by
  name. Discovery is cached once per VM; the application's module list is
  fixed when it loads. Relation definitions are read through their accessors.

  `Argus.Analysis` delegates its lookup functions here
  (`builtin_analyses/0`, `fetch_module/1`, `output_relations/1`, ...);
  callers use those.
  """

  alias Argus.Analysis

  @doc "The names of the built-in analyses, sorted."
  @spec names() :: [atom()]
  def names, do: Enum.map(modules(), & &1.name())

  @doc """
  The built-in analysis modules, sorted by name. Found once per VM among
  the application's modules named `Argus.Analyses.<Name>`, and kept: the
  application's module list is fixed when it loads. Only those are
  loaded to be asked: loading every module the application holds (all
  of argus, and in the test build its thousands of fixtures) was most of
  what a fresh VM spent before its first query.
  """
  @spec modules() :: [module()]
  def modules do
    case :persistent_term.get({__MODULE__, :modules}, nil) do
      nil ->
        modules =
          argus_modules()
          |> Enum.filter(fn mod ->
            analysis_name?(mod) and Code.ensure_loaded?(mod) and
              function_exported?(mod, :name, 0) and
              function_exported?(mod, :rules_file, 0) and
              function_exported?(mod, :output_relations, 0)
          end)
          |> Enum.sort_by(& &1.name())

        :persistent_term.put({__MODULE__, :modules}, modules)
        modules

      modules ->
        modules
    end
  end

  @doc "The built-in analysis module named `name`: `{:ok, module}` or `:error`."
  @spec fetch(atom()) :: {:ok, module()} | :error
  def fetch(name) when is_atom(name) do
    case Enum.find(modules(), &(&1.name() == name)) do
      nil -> :error
      mod -> {:ok, mod}
    end
  end

  @doc "The output relations a built-in analysis declares: `{:ok, relations}` or `:error`."
  @spec output_relations(atom()) :: {:ok, [Analysis.output_relation()]} | :error
  def output_relations(name) when is_atom(name) do
    case fetch(name) do
      {:ok, mod} -> {:ok, mod.output_relations()}
      :error -> :error
    end
  end

  @doc """
  The output relations of an analysis whose rows are findings: every
  output relation but the evidence ones and the one that re-tiers them
  (`retier: :tooling`).
  """
  @spec finding_relations(atom()) :: {:ok, [Analysis.output_relation()]} | :error
  def finding_relations(name) do
    with {:ok, relations} <- output_relations(name) do
      {:ok, Enum.reject(relations, &(Map.has_key?(&1, :evidence) or Map.has_key?(&1, :retier)))}
    end
  end

  @doc """
  An analysis as the query graph names its program: a built-in by its
  name, a program's file as `{:custom, path}`, and a rule module
  (`{:rules, module}`) as the file it is written as, `{:custom, path}`.

  A rule module is the program linked from it (`Herbrand.Rules`), which
  may include argus's own rule modules. It is lowered whole, as the
  shipped programs are and to take its given values as checked as they
  do, and written with its sidecar (`Argus.FlowLog.write/3`) under the
  blob store, in a directory named by what was written: the same
  module compiled the same is written once, and an edit to it, or to a
  module it includes, is another directory. So the graph keys it as it
  keys any program's file, and gives it its rows from the facts and
  from the stages it reads (`Argus.Graph.Solve`).

  `inputs` is rows for inputs of the module's own, by relation: the
  options a package hands its rules (`Herbrand.Program.given/2`). They
  are written into the program as facts, so the program with other rows
  is another file in another directory, and the graph keys its solve
  by them as it does by the rules. Only a rule module takes them.

  `{:error, {:rules_not_written, module, reason}}` for a module that is
  no rule module, or that the lowering refuses. One that does not link
  raises `Herbrand.Link.Error`, as it does where it is compiled, and
  rows that are no rows of an input of the program raise
  `ArgumentError`.

  `store:` is the blob store the program is written under (a
  `Roux.Blob`, or the root of one): the store of the run that solves
  it, so that a run over a store of its own writes nothing in another.
  Without one it is the default store (`Argus.Graph.store_root/0`).
  """
  @spec written(Analysis.analysis(), Analysis.inputs() | nil, store: Roux.Blob.t() | Path.t()) ::
          {:ok, atom() | {:custom, Path.t()}} | {:error, term()}
  def written(analysis, inputs \\ nil, opts \\ [])

  def written({:rules, module}, inputs, opts) when is_atom(module) do
    if Code.ensure_loaded?(module) and function_exported?(module, :__herbrand__, 1) do
      write(module, inputs, rules_dir(Keyword.get(opts, :store)))
    else
      {:error, {:rules_not_written, module, :not_a_rule_module}}
    end
  end

  def written(analysis, nil, _opts), do: {:ok, analysis}

  def written(analysis, _inputs, _opts) do
    raise ArgumentError,
          "`inputs:` gives rows to the inputs of a rule module's own (`{:rules, module}`), " <>
            "not to #{inspect(analysis)}: a program's file reads its inputs from files"
  end

  @doc "`written/3` for each of `analyses` (with no inputs), or the first one's error."
  @spec written_each([Analysis.analysis()], store: Roux.Blob.t() | Path.t()) ::
          {:ok, [atom() | {:custom, Path.t()}]} | {:error, term()}
  def written_each(analyses, opts \\ []) when is_list(analyses) do
    Enum.reduce_while(analyses, {:ok, []}, fn analysis, {:ok, acc} ->
      case written(analysis, nil, opts) do
        {:ok, written} -> {:cont, {:ok, [written | acc]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, written} -> {:ok, Enum.reverse(written)}
      error -> error
    end
  end

  # Written aside and moved to the directory its content names, so two
  # runs that write one module agree, and a program once there is never
  # written again.
  defp write(module, inputs, base) do
    name = (module |> Module.split() |> List.last() |> Macro.underscore()) <> ".dl"
    aside = Path.join(base, ".#{:os.getpid()}-#{System.unique_integer([:positive])}")

    try do
      with {:ok, path} <-
             Argus.FlowLog.write(module, Path.join(aside, name),
               values: [given: :checked],
               given: inputs
             ) do
        sidecar = Argus.FlowLog.Values.sidecar(path)

        parts =
          case File.read(sidecar) do
            {:ok, bytes} -> [File.read!(path), bytes]
            {:error, :enoent} -> [File.read!(path)]
          end

        digest = :sha256 |> :crypto.hash(Enum.map(parts, &[<<byte_size(&1)::64>>, &1]))
        dir = Path.join(base, Base.encode16(digest, case: :lower))

        # Another run's rename may win: the directory is the same. So is
        # it for another module whose program is the same text, and that
        # one's file has that module's name: this one's is put beside it.
        with {:error, _} <- File.rename(aside, dir),
             false <- File.exists?(Path.join(dir, name)) do
          beside!(aside, dir)
        end

        {:ok, {:custom, Path.join(dir, name)}}
      else
        {:error, reason} -> {:error, {:rules_not_written, module, reason}}
      end
    after
      File.rm_rf(aside)
    end
  end

  # Where a store keeps the rule modules written under it. A root is
  # opened as a store first, so that it is made, and judged, as one
  # (`Argus.Dirs.open_store/0` does the same for the default).
  defp rules_dir(nil), do: rules_dir(Argus.Dirs.open_store())
  defp rules_dir(%Roux.Blob{root: root}), do: Path.join([root, "dl", "rules"])
  defp rules_dir(root) when is_binary(root), do: rules_dir(Roux.Blob.open!(root))

  # Each file of `aside` moved into `dir` under its own name, the
  # program's sidecar before the program, so a reader that finds the
  # program finds its sidecar too.
  defp beside!(aside, dir) do
    for file <- aside |> File.ls!() |> Enum.sort_by(&String.ends_with?(&1, ".dl")) do
      File.rename!(Path.join(aside, file), Path.join(dir, file))
    end

    :ok
  end

  @doc """
  The FlowLog program an analysis runs: a built-in's `rules_file/0`
  under `Argus.Dl.root/0`, a custom program's own path, or the file a
  rule module is written as (`written/3`, under `store:`). Either file
  must exist.
  """
  @spec rules_path(Analysis.analysis(), store: Roux.Blob.t() | Path.t()) ::
          {:ok, Path.t()} | {:error, term()}
  def rules_path(analysis, opts \\ [])

  def rules_path({:rules, module}, opts) do
    with {:ok, {:custom, path}} <- written({:rules, module}, nil, opts), do: {:ok, path}
  end

  def rules_path({:custom, path}, _opts) do
    if File.exists?(path) do
      {:ok, path}
    else
      {:error, {:rules_not_found, path}}
    end
  end

  def rules_path(name, _opts) when is_atom(name) do
    case fetch(name) do
      {:ok, mod} ->
        path = Argus.Dl.path(mod.rules_file())

        if File.exists?(path, [:raw]) do
          {:ok, path}
        else
          {:error, {:rules_not_found, path}}
        end

      :error ->
        {:error, {:unknown_analysis, name}}
    end
  end

  defp analysis_name?(mod) do
    case Atom.to_string(mod) do
      "Elixir.Argus.Analyses." <> name -> not String.contains?(name, ".")
      _ -> false
    end
  end

  # The :modules key only exists once the application is *loaded* — which
  # plain code-path embedding (escripts, sandbox VMs that only call
  # :code.add_paths/1) never does. Loading is cheap, idempotent, and does
  # not start anything, so do it on demand rather than crash.
  defp argus_modules do
    case :application.get_key(:argus_beam, :modules) do
      {:ok, modules} ->
        modules

      :undefined ->
        case :application.load(:argus_beam) do
          ok when ok in [:ok, {:error, {:already_loaded, :argus_beam}}] ->
            :ok

          {:error, reason} ->
            raise "could not load the :argus_beam application: #{inspect(reason)}"
        end

        {:ok, modules} = :application.get_key(:argus_beam, :modules)
        modules
    end
  end
end
