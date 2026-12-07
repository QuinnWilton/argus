defmodule Argus.Analysis.Catalog do
  @moduledoc false

  # The built-in analyses: which modules implement `Argus.Analysis`, how
  # to find one by name, what it declares, and where its rules live.
  #
  # Discovery reads the `:argus_beam` application's module list, keeping the
  # modules that export the behaviour's required callbacks, sorted by
  # name. Discovery is cached once per VM; the application's module list is
  # fixed when it loads. Relation definitions are read through their accessors.
  #
  # `Argus.Analysis` delegates its lookup functions here
  # (`builtin_analyses/0`, `fetch_module/1`, `output_relations/1`, ...);
  # callers use those.

  alias Argus.Analysis

  @typedoc """
  A program as argus's own code names it: an analysis as a caller names
  it (`t:Argus.Analysis.analysis/0`), or the file a program's text is
  in, `{:dl, path}`. The file is how the query graph keys a program
  argus does not ship (the text a rule module is written as,
  `written/3`, and a stage of a session's own, `Argus.Graph.extend/2`),
  and what a debug bundle holds to be edited (`Argus.Debug`). No caller
  names an analysis by one (`named!/2`).
  """
  @type program :: Analysis.analysis() | {:dl, Path.t()}

  @doc """
  Raises `ArgumentError` for what names no analysis where a caller
  names one: a program's file (`{:dl, path}`, and `{:custom, path}`,
  which named one until 0.25), or any term that is neither a name nor
  `{:rules, module}`. `function` is the call that was given it.
  """
  @spec named!(term(), String.t()) :: :ok
  def named!({:dl, path}, function) do
    raise ArgumentError,
          "#{function} takes an analysis by its name or a rule module (`{:rules, module}`), " <>
            "not a program's text (`{:dl, #{inspect(path)}}`): write the program as a rule " <>
            "module (`Herbrand.Rules`)"
  end

  # What 0.25 called a program of the caller's own: the first call an
  # upgrade makes, answered with what to write instead.
  def named!({:custom, path}, function) do
    raise ArgumentError,
          "#{function} takes an analysis by its name or a rule module (`{:rules, module}`), " <>
            "and `{:custom, #{inspect(path)}}` is gone: argus reads no program from a file. " <>
            "Write the program as a rule module (`use Herbrand.Rules`) that includes " <>
            "argus's own, and pass `{:rules, module}` (the changelog's \"A Datalog program " <>
            "of your own\" shows the change)"
  end

  def named!(analysis, _function) when is_atom(analysis) and not is_nil(analysis), do: :ok
  def named!({:rules, module}, _function) when is_atom(module), do: :ok
  # An analysis module of a package's own, with what its user gives it.
  def named!({module, opts}, _function) when is_atom(module) and is_list(opts), do: :ok

  def named!(other, function) do
    raise ArgumentError,
          "#{function} takes an analysis by its name or a rule module (`{:rules, module}`), " <>
            "not #{inspect(other)}"
  end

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
              function_exported?(mod, :rules, 0) and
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

  @doc """
  Restricts raw engine results to the relations a built-in analysis
  declares as its outputs.

  Intermediate clientlib relations (`call_reachable`, `sync_dependency`, ...) are
  dropped. A program of a caller's own and an unknown name pass through
  unchanged: there is no declaration to filter against.
  """
  @spec filter_to_outputs(Analysis.result(), program()) :: Analysis.result()
  def filter_to_outputs(results, {:dl, _path}), do: results
  def filter_to_outputs(results, {:rules, _module}), do: results

  def filter_to_outputs(results, name) when is_atom(name) do
    case output_relations(name) do
      {:ok, relations} ->
        allowed = Enum.map(relations, &Atom.to_string(&1.name))
        Map.take(results, allowed)

      :error ->
        results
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
  name, a program's file as `{:dl, path}`, and a rule module
  (`{:rules, module}`) as the file it is written as, `{:dl, path}`.

  A rule module is the program linked from it (`Herbrand.Rules`), which
  may include argus's own rule modules. It is lowered whole, as the
  shipped programs are, and written with its sidecar (`Argus.FlowLog.write/3`) under the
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

  The store remembers where it wrote the program, under what the
  program is written from (`Argus.FlowLog.identity/2`, and the rows), so
  a module that has not moved, with the same rows, is found again and
  neither linked nor lowered. Each call says which it did:
  `[:argus, :program, :written]` (`:telemetry`), with the `duration`
  (native units) and `%{module:, lowered?:, store:}`.

  `store:` is the blob store the program is written under (a
  `Roux.Blob`, or the root of one): the store of the run that solves
  it, so that a run over a store of its own writes nothing in another.
  Without one it is the default store (`Argus.Store.root/0`), and
  under `ARGUS_NO_CACHE`, which keeps nothing there, a temporary store
  that lasts as long as the VM's script.
  """
  @spec written(program(), Analysis.inputs() | nil, store: Roux.Blob.t() | Path.t()) ::
          {:ok, atom() | {:dl, Path.t()}} | {:error, term()}
  def written(analysis, inputs \\ nil, opts \\ [])

  def written({:rules, module}, inputs, opts) when is_atom(module) do
    if Code.ensure_loaded?(module) and function_exported?(module, :__herbrand__, 1) do
      write(module, inputs, store(Keyword.get(opts, :store)))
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
  @spec written_each([program()], store: Roux.Blob.t() | Path.t()) ::
          {:ok, [atom() | {:dl, Path.t()}]} | {:error, term()}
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

  # The module's program under `store`: found where a run before wrote
  # it, when nothing it is written from has moved, else written.
  #
  # What it is written from is the rule modules it reaches, the code
  # that links and lowers them, and the rows given it
  # (`Argus.FlowLog.identity/2`). The store remembers the directory
  # under that, so a warm run links and lowers nothing: a package's
  # analyses over one program cost one lookup each, where each cost a
  # link and a lowering of the whole program. A directory since
  # collected is written again.
  defp write(module, inputs, %Roux.Blob{} = store) do
    start = System.monotonic_time()
    name = (module |> Module.split() |> List.last() |> Macro.underscore()) <> ".dl"
    base = rules_dir(store)
    key = written_key(module, inputs, store)

    {result, lowered?} =
      case kept(store, key, base, name) do
        {:ok, path} -> {{:ok, {:dl, path}}, false}
        :miss -> {lower(module, inputs, base, name, store, key), true}
      end

    :telemetry.execute(
      [:argus, :program, :written],
      %{duration: System.monotonic_time() - start},
      %{module: module, lowered?: lowered?, store: store.root}
    )

    result
  end

  defp written_key(module, inputs, store) do
    case Argus.FlowLog.identity(module, store: store) do
      {:ok, identity} -> {:ok, {__MODULE__, :written, module, identity, inputs}}
      :error -> :error
    end
  end

  defp kept(store, {:ok, key}, base, name) do
    with {:ok, digest} when is_binary(digest) <- Roux.Blob.recall(store, key),
         dir = Path.join(base, digest),
         true <- File.regular?(Path.join(dir, name)) do
      # Used: `argus gc` collects the programs no run has used for a week.
      _ = File.touch(dir)
      {:ok, Path.join(dir, name)}
    else
      _miss_or_collected -> :miss
    end
  end

  defp kept(_store, :error, _base, _name), do: :miss

  # Written aside and moved to the directory its content names, so two
  # runs that write one module agree, and a program once there is never
  # written again.
  defp lower(module, inputs, base, name, store, key) do
    aside = Path.join(base, ".#{:os.getpid()}-#{System.unique_integer([:positive])}")

    try do
      with {:ok, path} <-
             Argus.FlowLog.write(module, Path.join(aside, name), inputs: inputs) do
        sidecar = Argus.FlowLog.Values.sidecar(path)

        parts =
          case File.read(sidecar) do
            {:ok, bytes} -> [File.read!(path), bytes]
            {:error, :enoent} -> [File.read!(path)]
          end

        digest =
          :sha256
          |> :crypto.hash(Enum.map(parts, &[<<byte_size(&1)::64>>, &1]))
          |> Base.encode16(case: :lower)

        dir = Path.join(base, digest)

        # Another run's rename may win: the directory is the same. So is
        # it for another module whose program is the same text, and that
        # one's file has that module's name: this one's is put beside it.
        with {:error, _} <- File.rename(aside, dir),
             false <- File.exists?(Path.join(dir, name)) do
          beside!(aside, dir)
        end

        with {:ok, key} <- key, do: Roux.Blob.remember(store, key, digest)
        {:ok, {:dl, Path.join(dir, name)}}
      else
        {:error, reason} -> {:error, {:rules_not_written, module, reason}}
      end
    after
      File.rm_rf(aside)
    end
  end

  # The store a program is written under. A root is opened as a store
  # first, so that it is made, and judged, as one, and so is the
  # default.
  defp store(nil), do: if(Argus.Store.keep?(), do: Argus.Store.open(), else: unkept_store())
  defp store(%Roux.Blob{} = store), do: store
  defp store(root) when is_binary(root), do: Roux.Blob.open!(root)

  # Under `ARGUS_NO_CACHE` nothing is kept in the default store, and a
  # call that names no store is still answered a file to read after it
  # returns: the program is written in a temporary store of the VM's
  # own, one for every such call, removed when the VM's script ends
  # (`System.at_exit/1`: a Mix task, an escript). A call that can remove
  # what it wrote names a store of its own (`Argus.Run`,
  # `Argus.FactsDir.run_rules/3`).
  defp unkept_store do
    key = {__MODULE__, :unkept_store}

    :global.trans(
      {key, self()},
      fn ->
        case :persistent_term.get(key, nil) do
          nil ->
            store = Roux.Blob.temporary()
            System.at_exit(fn _status -> Roux.Blob.destroy(store) end)
            :persistent_term.put(key, store)
            store

          %Roux.Blob{} = store ->
            store
        end
      end,
      [node()]
    )
  end

  defp rules_dir(%Roux.Blob{root: root}), do: Path.join([root, "dl", "rules"])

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
  The FlowLog program an analysis runs: the file of a built-in's rule
  module (`c:Argus.Analysis.rules/0`) in the tree argus ships
  (`Argus.RuleTree.program/1`, under `Argus.RuleTree.root/0`), a written program's
  own path, or the file a rule module is written as (`written/3`, under
  `store:`). Either file must exist.
  """
  @spec rules_path(program(), store: Roux.Blob.t() | Path.t()) ::
          {:ok, Path.t()} | {:error, term()}
  def rules_path(analysis, opts \\ [])

  def rules_path({:rules, module}, opts) do
    with {:ok, {:dl, path}} <- written({:rules, module}, nil, opts), do: {:ok, path}
  end

  def rules_path({:dl, path}, _opts) do
    if File.exists?(path) do
      {:ok, path}
    else
      {:error, {:rules_not_found, path}}
    end
  end

  def rules_path(name, _opts) when is_atom(name) do
    case fetch(name) do
      {:ok, mod} ->
        # Named through the tree, not through `Argus.Rules`: the graph
        # reaches this module, and must not reach the rules' code.
        path = Argus.RuleTree.path(Argus.RuleTree.program(mod.rules()))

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
