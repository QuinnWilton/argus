defmodule Argus.Test.Calls do
  @moduledoc """
  The relations stage 0 derives for the calls argus knows by name
  (`Argus.Rules.Clientlib.ApiCalls`, `Argus.Rules.Clientlib.SocketCalls`),
  for a test's modules: their argument facts extracted and stage 0
  solved over them, as a run derives them.
  """

  alias Argus.Analysis
  alias Argus.Pipeline

  @doc """
  The argument extractors: what a test that extracts facts for stage 0
  lists beside its own.
  """
  @spec extractors() :: [module()]
  def extractors, do: [Argus.Extractors.Arguments, Argus.Extractors.CallVerdicts]

  @doc """
  Every relation stage 0 publishes for `modules` (module atoms, beam
  paths or binaries, or loaded modules as disassembled), by name, each
  as rows of strings. Solved once for each list of modules and kept for the test
  run.
  """
  @spec facts(Pipeline.Disassemble.module_input() | [Pipeline.Disassemble.module_input()]) ::
          %{atom() => [[String.t()]]}
  def facts(modules) do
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
  argument extractors write, and beside them what stage 0 derives.
  """
  @spec typed([Pipeline.Disassemble.module_input()], [module()]) :: Argus.Facts.t()
  def typed(modules, extractors) do
    {:ok, raw} = Pipeline.extract(modules, extractors: Enum.uniq(extractors ++ extractors()))
    raw |> Map.merge(facts(modules)) |> Argus.Facts.decode()
  end

  # A disassembled module stands for the beam it was read from.
  defp input(%{module: module}), do: module
  defp input(module), do: module

  defp derive(modules) do
    dir = Path.join(System.tmp_dir!(), "argus-calls-#{System.unique_integer([:positive])}")

    try do
      {:ok, _} = Pipeline.run(modules, dir, extractors: extractors(), trace_imprecision: true)
      :ok = Analysis.derive_stage0(dir)

      Map.new(Argus.Staged.relations(:stage0), fn relation ->
        rows = dir |> Path.join(relation <> ".facts") |> File.read!() |> Argus.Tsv.decode()
        {String.to_atom(relation), rows}
      end)
    after
      File.rm_rf(dir)
    end
  end
end
