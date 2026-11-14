defmodule Argus.Graph.Priors do
  @moduledoc """
  The classifier's rows as the graph's `priors` input.

  Argus's layer-3 relations (`Argus.Priors`) are facts no extraction
  produces: a model's answers about names, with a probability. In the
  graph they are the `priors` input, one key per program and relation,
  set before the analyses are demanded — empty when priors are off, so
  every solve reads the file it expects and the findings are those of a
  run without priors.

  With priors on, the questions read the program's relations through
  the graph (`Argus.Graph.Relations.rows/3`, and a stage's output for
  the ones a stage derives), ask the model (or, in
  `:cached_only` mode, only the cache), and the rows go in as text: an
  unchanged answer sets an equal value and advances nothing, and a warm
  run repeats no request. A cassette named in the options is imported
  into the cache first, which is how a CI run without a key gets the
  answers a developer's run did.
  """

  alias Argus.Graph.Relations
  alias Argus.Priors.Cache
  alias Roux.Input

  require Logger

  @typedoc """
  `:off`, or the mode and `Argus.Priors` options (`cassette:` a JSONL
  file imported into the cache first, `cache_dir:`, `model:`, `oracle:`,
  `batch_size:`).
  """
  @type config :: :off | %{mode: :off | :cached_only | :live, opts: keyword()}

  @doc "Sets the `priors` input of every layer-3 relation of `program`."
  @spec sync(Roux.Database.t(), term(), config()) :: :ok
  def sync(db, program, :off), do: sync(db, program, %{mode: :off, opts: []})

  def sync(db, program, %{mode: :off}) do
    Enum.each(relations(), &(:ok = Input.set(db, :priors, {program, &1}, "")))
  end

  def sync(db, program, %{mode: mode, opts: opts}) do
    import_cassette(opts)
    mode = online(mode)

    facts =
      Argus.Priors.relations_read()
      |> Map.new(&{&1, rows(db, program, &1)})
      |> Argus.Facts.decode()

    {rows, stats} =
      Argus.Priors.rows(facts, opts |> Keyword.drop([:cassette]) |> Keyword.put(:mode, mode))

    Enum.each(stats, fn {question, s} ->
      Logger.debug(
        "argus priors #{inspect(question)}: #{s.subjects} subjects, #{s.requests} requests, " <>
          "#{s.cached} cached, #{s.asked} asked, #{s.failed} failed"
      )
    end)

    Enum.each(relations(), fn relation ->
      text = rows |> Map.get(relation, []) |> Argus.Tsv.encode() |> IO.iodata_to_binary()
      :ok = Input.set(db, :priors, {program, relation}, text)
    end)
  end

  # A relation a question reads: the program's facts, or what a stage
  # derives from them (a call the tables of the arguments stage name).
  # A stage that failed has no rows, and the analyses degrade with it.
  defp rows(db, program, relation) do
    case Argus.Staged.stage_of(Atom.to_string(relation)) do
      {:ok, stage} ->
        file = Atom.to_string(relation) <> ".facts"

        with {:ok, %{outputs: outputs}} <- Roux.Runtime.query(db, :stage, {program, stage}),
             {:ok, %{} = read} <- Argus.Graph.Solve.read_outputs(db, outputs, [file]) do
          Map.get(read, Atom.to_string(relation), [])
        else
          _failed -> []
        end

      :error ->
        Relations.rows(db, program, relation)
    end
  end

  # Offline, a live run asks the cache alone. The rows are this run's
  # input, computed again each run, so the next run online asks the
  # questions this one could not.
  defp online(:live) do
    if Argus.Offline.offline?() do
      Logger.info("argus: offline, so priors come from the cache alone (as priors: :cached_only)")
      :cached_only
    else
      :live
    end
  end

  defp online(mode), do: mode

  @doc "The layer-3 relations, as `Argus.Schema` declares them."
  @spec relations() :: [atom()]
  def relations, do: Enum.map(Argus.Schema.layer_3(), & &1.name)

  defp import_cassette(opts) do
    case Keyword.get(opts, :cassette) do
      nil ->
        :ok

      path ->
        dir = Keyword.get(opts, :cache_dir, Cache.root())

        case Cache.import(dir, path) do
          {:ok, _n} ->
            :ok

          {:error, reason} ->
            Logger.warning("argus priors: cassette #{path} not read: #{inspect(reason)}")
        end
    end
  end
end
