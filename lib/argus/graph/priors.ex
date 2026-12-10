defmodule Argus.Graph.Priors do
  @moduledoc false

  # The classifier's rows as the graph's `priors` input.
  #
  # Argus's layer-3 relations (`Argus.Priors`) are facts no extraction
  # produces: a model's answers about names, with a probability. In the
  # graph they are the `priors` input, one key per program and relation,
  # set before the analyses are demanded — empty when priors are off, so
  # every solve reads the file it expects and the findings are those of a
  # run without priors.
  #
  # With priors on, the questions read the program's relations through
  # the graph (`Argus.Graph.Relations.rows/3`, and a stage's output for
  # the ones a stage derives), ask the model (or, in
  # `:cached_only` mode, only the cache), and the rows go in as text: an
  # unchanged answer sets an equal value and advances nothing, and a warm
  # run repeats no request. A cassette named in the options is imported
  # into the cache first, which is how a CI run without a key gets the
  # answers a developer's run did.

  alias Argus.Graph.{Extension, Relations, Solve}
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

    declared = Extension.declared(db)
    read = Argus.Priors.relations_read()

    # The rows hold a function, and any other value, as its id: the
    # rows that say what each id stands for are read with them.
    facts =
      read
      |> Map.new(&{&1, rows(db, program, &1)})
      |> Map.merge(given(db, program, read, declared))
      |> Argus.Facts.decode()

    {rows, stats} =
      Argus.Priors.rows(facts, opts |> Keyword.drop([:cassette]) |> Keyword.put(:mode, mode))

    Enum.each(stats, fn {question, s} ->
      Logger.debug(
        "argus priors #{inspect(question)}: #{s.subjects} subjects, #{s.requests} requests, " <>
          "#{s.cached} cached, #{s.asked} asked, #{s.failed} failed"
      )
    end)

    # A question answers a function as its ID and a permille as an
    # integer, and the programs read the id of the function's value and
    # the permille's digits, as they read them in the facts the ID came
    # from.
    rows = Argus.Values.encode(rows, declared)

    Enum.each(relations(), fn relation ->
      text = rows |> Map.get(relation, []) |> Argus.Tsv.encode() |> IO.iodata_to_binary()
      :ok = Input.set(db, :priors, {program, relation}, text)
    end)
  end

  # Each constructor's rows for the values the relations read may hold:
  # the facts' given relation, and what each stage a relation is read
  # from wrote of the values it built.
  defp given(db, program, read, declared) do
    stages =
      for relation <- read,
          {:ok, stage} <- [Argus.Staged.stage_of(Atom.to_string(relation))],
          uniq: true,
          do: stage

    for %{name: name, type: type, constructor: constructor} <-
          Argus.Values.given(declared.types),
        into: %{} do
      built = Enum.flat_map(stages, &stage_given(db, program, &1, type, constructor))
      {name, Enum.uniq(Relations.raw_rows(db, program, name) ++ built)}
    end
  end

  defp stage_given(db, program, stage, type, constructor) do
    with {:ok, %{outputs: outputs, values: %{plan: plan, files: files}}} <-
           Roux.Runtime.query(db, :stage, {program, stage}),
         %{constructors: constructors} <- Map.get(plan.types, Atom.to_string(type)),
         %{relation: relation} when relation != nil <-
           Enum.find(constructors, &(&1.name == Atom.to_string(constructor))),
         file when is_binary(file) <- Map.get(files, relation),
         {:ok, %{} = rows} <- Solve.read_outputs(db, outputs, [file]) do
      Map.get(rows, Path.rootname(file), [])
    else
      _none -> []
    end
  end

  # A relation a question reads: the program's facts, or what a stage
  # derives from them (a call the tables of the arguments stage name).
  # A stage that failed has no rows, and the analyses degrade with it.
  defp rows(db, program, relation) do
    case Argus.Staged.stage_of(Atom.to_string(relation)) do
      {:ok, stage} ->
        file = Atom.to_string(relation) <> ".facts"

        with {:ok, %{outputs: outputs}} <- Roux.Runtime.query(db, :stage, {program, stage}),
             {:ok, %{} = read} <- Solve.read_outputs(db, outputs, [file]) do
          Map.get(read, Atom.to_string(relation), [])
        else
          _failed -> []
        end

      :error ->
        Relations.raw_rows(db, program, relation)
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
