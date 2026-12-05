defmodule Argus.Test.Calls do
  @moduledoc """
  The relations the arguments stage derives (the calls argus knows by
  name, `Argus.Rules.Clientlib.ApiCalls` and its siblings), for a test's
  modules: their argument facts extracted and the stage solved over
  them, as a run derives them.
  """

  alias Argus.Analysis
  alias Argus.Pipeline

  @doc """
  The argument extractors: what a test that extracts facts for the
  arguments stage lists beside its own.
  """
  @spec extractors() :: [module()]
  def extractors, do: [Argus.Extractors.Arguments, Argus.Extractors.CallVerdicts]

  @doc """
  Every relation the arguments stage publishes for `modules` (module atoms, beam
  paths or binaries, or loaded modules as disassembled), by name, each
  as rows of strings. Solved once for each list of modules and kept for the test
  run.
  """
  @spec facts(Pipeline.Argus.Pipeline.module_input() | [Pipeline.Argus.Pipeline.module_input()]) ::
          %{atom() => [[String.t()]]}
  def facts(modules), do: modules |> raw() |> decode()

  # The stage's rows by position with every id read back: a function as
  # its ID, and no given relation.
  defp decode(raw) do
    declared = Argus.Values.declared()

    staged =
      for relation <- Argus.Staged.relations(:arguments),
          {:ok, fields} = Argus.Staged.columns(relation),
          into: %{} do
        {String.to_atom(relation),
         Enum.map(fields, fn
           {name, :func_id} -> {name, {:value, :func_id}}
           field -> field
         end)}
      end

    Argus.Values.decode(raw, %{declared | columns: Map.merge(staged, declared.columns)})
  end

  # The stage's relations as its files hold them, with the given rows
  # of the directory: the ids the rows hold stand for those values.
  defp raw(modules) do
    modules = modules |> List.wrap() |> Enum.map(&input/1)
    key = {__MODULE__, :erlang.phash2(modules, 4_294_967_296), :erlang.external_size(modules)}

    case :persistent_term.get(key, nil) do
      nil ->
        facts = derive(modules)
        :persistent_term.put(key, facts)
        facts

      facts ->
        facts
    end
  end

  @doc """
  The facts of `modules` as a question or another reader outside the
  rules takes them (`Argus.Facts.decode/1`): what `extractors` and the
  argument extractors write, and beside them what the arguments stage
  derives.
  """
  @spec typed([Pipeline.Argus.Pipeline.module_input()], [module()]) :: Argus.Facts.t()
  def typed(modules, extractors) do
    {:ok, raw} =
      Pipeline.extract(modules,
        extractors: Enum.uniq(extractors ++ extractors()),
        inline_helpers: true
      )

    # The stage gives functions of its own (an rpc's target): its given
    # rows go with the extraction's.
    raw
    |> Map.merge(raw(modules), fn _relation, mine, staged -> Enum.uniq(mine ++ staged) end)
    |> Argus.Facts.decode()
  end

  # A disassembled module stands for the beam it was read from.
  defp input(%{module: module}), do: module
  defp input(module), do: module

  defp derive(modules) do
    dir =
      Path.join(
        System.tmp_dir!(),
        "argus-calls-#{:os.getpid()}-#{System.unique_integer([:positive])}"
      )

    try do
      {:ok, _} =
        Pipeline.run(modules, dir,
          extractors: extractors(),
          trace_imprecision: true,
          inline_helpers: true
        )

      :ok = Analysis.derive_arguments(dir)

      given = for %{name: name} <- Argus.Values.given(Argus.Schema.types()), do: "#{name}"

      Map.new(Argus.Staged.relations(:arguments) ++ given, fn relation ->
        rows = dir |> Path.join(relation <> ".facts") |> File.read!() |> Argus.Tsv.decode()
        {String.to_atom(relation), rows}
      end)
    after
      File.rm_rf(dir)
    end
  end
end
