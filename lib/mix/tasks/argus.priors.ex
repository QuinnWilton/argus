defmodule Mix.Tasks.Argus.Priors do
  @shortdoc "Inspects, clears, exports or imports the priors cache"

  @moduledoc """
  The cache behind `Argus.Priors`: every classifier answer, under
  `ARGUS_PRIORS_DIR` (default `~/.cache/argus/priors`).

      mix argus.priors status                     # generations and entry counts
      mix argus.priors clear [--generation DIR]   # forget answers (all, or one generation)
      mix argus.priors export PATH [--key K ...]  # write a cassette
      mix argus.priors import PATH                # read one back

  A generation is one model, question and prompt version; changing any
  of them makes new keys, so old entries are never wrong, only unused —
  `clear` is housekeeping, not correctness. A cassette is the answers a
  project needs in one file: commit it, and `priors: :cached_only` runs
  the same everywhere without a key.
  """

  use Mix.Task

  alias Argus.Priors.Cache

  @usage "usage: mix argus.priors status | clear [--generation DIR] | " <>
           "export PATH [--key K] | import PATH"

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.config")

    case args do
      ["status"] ->
        status()

      ["clear" | rest] ->
        clear(rest)

      ["export", path | rest] ->
        export(path, rest)

      ["import", path] ->
        import_cassette(path)

      _ ->
        Mix.raise(@usage)
    end
  end

  defp status do
    entries = Cache.entries()
    Mix.shell().info("priors cache: #{Cache.root()}")

    if entries == %{} do
      Mix.shell().info("  (empty)")
    else
      for {generation, list} <- Enum.sort(entries) do
        Mix.shell().info("  #{generation}: #{length(list)} entries")
      end
    end
  end

  # A mistyped option must not widen what is cleared: `clear --generaton
  # G`, read with the option dropped, clears every generation.
  defp clear(args) do
    opts = options!(args, generation: :string)

    case Keyword.fetch(opts, :generation) do
      {:ok, generation} -> generation!(generation)
      :error -> :ok
    end

    {:ok, n} = files(fn -> Cache.clear(Cache.root(), Keyword.take(opts, [:generation])) end)
    Mix.shell().info("removed #{n} entries")
  end

  defp export(path, args) do
    keys = args |> options!(key: :keep) |> Keyword.get_values(:key)

    {:ok, n} =
      files(fn ->
        Cache.export(Cache.root(), path, if(keys == [], do: [], else: [keys: keys]))
      end)

    Mix.shell().info("wrote #{n} entries to #{path}")
  end

  @doc false
  # The options of a command, or the usage where an option is not one
  # of the command's or an argument is left over.
  @spec options!([String.t()], keyword()) :: keyword()
  def options!(args, strict) do
    case OptionParser.parse(args, strict: strict) do
      {opts, [], []} ->
        opts

      {_opts, extra, invalid} ->
        unknown = Enum.map(invalid, &elem(&1, 0)) ++ extra
        Mix.raise("argus.priors: not understood: #{Enum.join(unknown, " ")}\n#{@usage}")
    end
  end

  # A generation is a directory of the cache, named as `status` lists it:
  # a path out of the cache (`..`) would clear another directory's files.
  defp generation!(generation) do
    if generation in Map.keys(Cache.entries()) do
      :ok
    else
      Mix.raise(
        "argus.priors: no generation is named #{generation}; `mix argus.priors status` lists them"
      )
    end
  end

  # The cache's functions raise on a file they cannot remove or write.
  defp files(fun) do
    fun.()
  rescue
    error in File.Error -> Mix.raise("argus.priors: #{Exception.message(error)}")
  end

  defp import_cassette(path) do
    case Cache.import(Cache.root(), path) do
      {:ok, n} -> Mix.shell().info("read #{n} entries from #{path}")
      {:error, reason} -> Mix.raise("could not read #{path}: #{inspect(reason)}")
    end
  end
end
